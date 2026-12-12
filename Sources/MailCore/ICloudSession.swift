import Foundation

struct ICloudSession {
    private struct Response {
        let text: String
        let literal: Data?

        var tokens: [Substring] { text.split { " ()[]".contains($0) } }

        func number(after key: String) -> UInt32? {
            let fields = tokens
            guard let index = fields.firstIndex(of: Substring(key)), index + 1 < fields.count else { return nil }
            return UInt32(fields[index + 1])
        }
    }

    private struct Entry {
        let uid: UInt32
        let unread: Bool
        let size: Int
    }

    private let channel: any ICloudChannel
    private var sequence = 0
    private var buffer = Data()
    private var remainingBytes = 18_000_000
    private static let lineBreak = Data([13, 10])

    private let cachedBodies: [String: Data]
    private(set) var fetchedBodies: [String: Data] = [:]

    init(channel: some ICloudChannel, cachedBodies: [String: Data] = [:]) {
        self.channel = channel
        self.cachedBodies = cachedBodies
    }

    mutating func inbox(address: String, password: String, limit: Int) async throws -> [RemoteMessage] {
        guard try await line().hasPrefix("* OK") else { throw ProviderError.offline }
        let username = String(address.prefix { $0 != "@" })
        do {
            try await login(username, password: password)
        } catch ProviderError.authentication {
            try await login(address, password: password)
        }
        let mailbox = try await command("EXAMINE INBOX")
        let count = mailbox.compactMap { row -> Int? in
            let fields = row.tokens
            guard fields.count == 3, fields[2] == "EXISTS" else { return nil }
            return UInt32(fields[1]).map(Int.init)
        }.last
        guard let count, let validity = mailbox.compactMap({ $0.number(after: "UIDVALIDITY") }).first, validity > 0
        else { throw ProviderError.malformed }
        guard count > 0, limit > 0 else { return [] }
        let start = max(1, count - limit + 1)
        let rows = try await command("FETCH \(start):\(count) (UID FLAGS RFC822.SIZE)")
        let items = rows.compactMap(Self.entry).sorted { $0.uid > $1.uid }
        guard items.count == min(count, limit), Set(items.map(\.uid)).count == items.count else {
            throw ProviderError.malformed
        }
        return try await messages(items, validity: validity)
    }

    private static func entry(_ row: Response) -> Entry? {
        guard row.text.contains(" FETCH ("), let uid = row.number(after: "UID"), uid > 0,
            let size = row.number(after: "RFC822.SIZE"), row.tokens.contains("FLAGS")
        else { return nil }
        return Entry(uid: uid, unread: !row.tokens.contains("\\SEEN"), size: Int(size))
    }

    private mutating func login(_ username: String, password: String) async throws {
        func quoted(_ value: String) throws -> String {
            guard value.utf8.allSatisfy({ (32...126).contains($0) }) else { throw ProviderError.authentication }
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
                of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        _ = try await command("LOGIN \(quoted(username)) \(quoted(password))", login: true)
    }

    private mutating func messages(_ items: [Entry], validity: UInt32) async throws -> [RemoteMessage] {
        var full: [UInt32] = []
        var partial: [UInt32] = []
        var budget = 12_000_000
        for item in items {
            if item.size <= min(budget, 2_000_000) {
                full.append(item.uid)
                budget -= item.size
            } else {
                partial.append(item.uid)
            }
        }
        let missing = full.filter { cachedBodies["\(validity):\($0)"] == nil }
        let bodies = try await fetch(missing, headersOnly: false)
        let headers = try await fetch(partial, headersOnly: true)
        return try items.map { item in
            let key = "\(validity):\(item.uid)"
            if let preview = headers[item.uid] {
                return RemoteMessage(id: key, raw: preview, unread: item.unread)
            }
            guard let raw = bodies[item.uid] ?? cachedBodies[key] else { throw ProviderError.malformed }
            fetchedBodies[key] = raw
            return RemoteMessage(id: key, raw: raw, unread: item.unread)
        }
    }

    private mutating func fetch(_ identifiers: [UInt32], headersOnly: Bool) async throws -> [UInt32: Data] {
        guard !identifiers.isEmpty else { return [:] }
        let names = "DATE SUBJECT FROM TO CC DELIVERED-TO REPLY-TO MESSAGE-ID IN-REPLY-TO REFERENCES"
        let section = headersOnly ? "[HEADER.FIELDS (\(names))]<0.65536>" : "[]"
        let uids = identifiers.map(String.init).joined(separator: ",")
        let rows = try await command(
            "UID FETCH \(uids) (UID BODY.PEEK\(section))", literalLimit: headersOnly ? 65_536 : 2_000_000)
        var values: [UInt32: Data] = [:]
        for row in rows {
            guard let bytes = row.literal else { continue }
            guard let uid = row.number(after: "UID"), identifiers.contains(uid), values[uid] == nil
            else { throw ProviderError.malformed }
            if headersOnly {
                let end = bytes.range(of: Data("\r\n\r\n".utf8))
                var preview = end.map { Data(bytes[..<$0.lowerBound]) } ?? Data("Subject: Large message".utf8)
                preview.append(Data("\r\n\r\nOpen this message in iCloud Mail to read the full content.".utf8))
                values[uid] = preview
            } else {
                values[uid] = bytes
            }
        }
        return values
    }

    private mutating func command(_ text: String, login: Bool = false, literalLimit: Int = 0) async throws -> [Response]
    {
        try Task.checkCancellation()
        sequence += 1
        let tag = "A\(sequence)"
        try await channel.send(Data("\(tag) \(text)\r\n".utf8))
        var rows: [Response] = []
        while rows.count < 512 {
            let header = try await line()
            if header.hasPrefix(tag + " ") {
                let status = header.split(separator: " ").dropFirst().first
                guard status == "OK" else { throw login ? ProviderError.authentication : ProviderError.refused }
                return rows
            }
            if header.hasPrefix("* BYE") { throw ProviderError.offline }
            guard header.hasPrefix("* ") else { throw ProviderError.malformed }
            if header.hasSuffix("}"), let mark = header.lastIndex(of: "{") {
                guard literalLimit > 0, header.contains(" FETCH ("), header.contains("BODY["),
                    let length = Int(header[header.index(after: mark)...].dropLast()),
                    (0...literalLimit).contains(length)
                else { throw ProviderError.malformed }
                while buffer.count < length { try await fill() }
                let literal = Data(buffer.prefix(length))
                buffer.removeFirst(length)
                let tail = try await line()
                guard tail.hasSuffix(")") else { throw ProviderError.malformed }
                rows.append(Response(text: header + " " + tail, literal: literal))
            } else {
                rows.append(Response(text: header, literal: nil))
            }
        }
        throw ProviderError.malformed
    }

    private mutating func line() async throws -> String {
        while true {
            if let separator = buffer.range(of: Self.lineBreak) {
                let prefix = buffer[..<separator.lowerBound]
                guard prefix.count <= 32_768 else { throw ProviderError.malformed }
                guard let result = String(data: prefix, encoding: .utf8)?.uppercased() else {
                    throw ProviderError.malformed
                }
                buffer.removeSubrange(..<separator.upperBound)
                return result
            }
            guard buffer.count <= 32_768 else { throw ProviderError.malformed }
            try await fill()
        }
    }

    private mutating func fill() async throws {
        try Task.checkCancellation()
        let data = try await channel.receive()
        guard !data.isEmpty else { throw ProviderError.offline }
        guard data.count <= remainingBytes else { throw ProviderError.malformed }
        remainingBytes -= data.count
        buffer.append(data)
    }
}
