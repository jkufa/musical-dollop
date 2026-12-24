import Foundation

public actor GmailClient: MailProviderClient {
    private let credentials: GmailCredentials
    private let transport: any GmailTransport
    private var access: (token: String, expires: Date)?
    private var cache: [String: GmailConversation] = [:]

    public init(credentials: GmailCredentials) {
        self.init(credentials: credentials, transport: GmailHTTP.shared)
    }

    init(credentials: GmailCredentials, transport: any GmailTransport) {
        self.credentials = credentials
        self.transport = transport
    }

    private func api() async throws -> GmailAPI {
        if let access, access.expires.timeIntervalSinceNow > 60 {
            return GmailAPI(token: access.token, transport: transport)
        }
        let token = try await credentials.client.requestToken(
            ["grant_type": "refresh_token", "refresh_token": credentials.refreshToken], transport: transport)
        access = (token.accessToken, Date().addingTimeInterval(TimeInterval(token.expiresIn)))
        return GmailAPI(token: token.accessToken, transport: transport)
    }

    public func inbox(limit: Int) async throws -> [RemoteMessage] {
        guard limit > 0 else { return [] }
        do {
            return try await readInbox(limit: limit)
        } catch GmailError.unauthorized {
            access = nil
            return try await readInbox(limit: limit)
        }
    }

    private func readInbox(limit: Int) async throws -> [RemoteMessage] {
        let api = try await api()
        let conversations = try await api.inbox(limit: min(limit, 100), cache: cache)
        cache = Dictionary(conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return conversations.flatMap(\.messages)
    }

    public func submit(_ mail: OutgoingMail) async throws {
        guard credentials.address.caseInsensitiveCompare(mail.from) == .orderedSame,
            !mail.recipients.isEmpty, !mail.raw.isEmpty
        else { throw ProviderError.invalidAddress }
        do {
            try await api().submit(mail)
        } catch GmailError.unauthorized {
            access = nil
            throw GmailError.unauthorized
        }
    }
}

private struct GmailConversation: Sendable {
    let id: String
    let revision: String?
    let messages: [RemoteMessage]

    var size: Int { messages.reduce(0) { $0 + $1.raw.count } }
}

private struct GmailReference: Decodable, Sendable {
    let id: String
    let historyId: String?
}

private struct GmailMetadata: Decodable {
    struct Header: Decodable {
        let name: String
        let value: String
    }

    struct Payload: Decodable {
        let headers: [Header]?
    }

    let id: String
    let internalDate: String?
    let sizeEstimate: Int?
    let labelIds: [String]?
    let payload: Payload?

    var labels: [String] { labelIds ?? [] }
    var date: Date? { internalDate.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) } }

    func placeholder() -> Data {
        let allowed = ["from", "to", "cc", "subject", "date", "message-id", "references", "in-reply-to", "reply-to"]
        let headers = (payload?.headers ?? []).compactMap { header -> String? in
            guard allowed.contains(header.name.lowercased()) else { return nil }
            let value = header.value.components(separatedBy: .newlines).joined(separator: " ")
            return header.name + ": " + value + "\r\n"
        }
        return Data((headers.joined() + "\r\nThis message is large. Open Gmail to read it in full.").utf8)
    }
}

extension GmailAPI {
    fileprivate func inbox(limit: Int, cache: [String: GmailConversation]) async throws -> [GmailConversation] {
        struct Listing: Decodable { let threads: [GmailReference]? }
        let listing: Listing = try await get(
            "threads",
            query: [
                URLQueryItem(name: "labelIds", value: "INBOX"),
                URLQueryItem(name: "maxResults", value: String(limit)),
                URLQueryItem(name: "fields", value: "threads(id,historyId)"),
            ])
        var seen = Set<String>()
        let page = (listing.threads ?? []).prefix(limit).filter { seen.insert($0.id).inserted }
        var remaining = 32_000_000
        var results: [GmailConversation] = []
        for start in stride(from: 0, to: page.count, by: 4) {
            try Task.checkCancellation()
            let batch = page[start..<min(start + 4, page.count)]
            let reserveForLaterThreads = (page.count - batch.endIndex) * 64_000
            let budget = min(8_000_000, (remaining - reserveForLaterThreads) / batch.count)
            let loaded = try await withThrowingTaskGroup(of: GmailConversation?.self) { group in
                for thread in batch {
                    group.addTask {
                        if let hit = cache[thread.id], let revision = thread.historyId,
                            revision == hit.revision, hit.size <= budget
                        {
                            return hit
                        }
                        do {
                            return try await conversation(thread, budget: budget)
                        } catch ProviderError.refused {
                            return nil
                        }
                    }
                }
                var byID: [String: GmailConversation] = [:]
                for try await result in group {
                    if let result { byID[result.id] = result }
                }
                return batch.compactMap { byID[$0.id] }
            }
            for conversation in loaded where conversation.size <= remaining {
                results.append(conversation)
                remaining -= conversation.size
            }
            if remaining == 0 { break }
        }
        return results
    }

    private func conversation(_ thread: GmailReference, budget: Int) async throws -> GmailConversation? {
        struct Thread: Decodable { let messages: [GmailMetadata] }
        guard thread.id.allSatisfy(\.isHexDigit), !thread.id.isEmpty else { throw ProviderError.malformed }
        let detail: Thread = try await get(
            "threads/" + thread.id,
            query: [
                URLQueryItem(name: "format", value: "metadata"),
                URLQueryItem(name: "fields", value: "messages(id,labelIds,internalDate,sizeEstimate,payload/headers)"),
            ])
        let visible = detail.messages.filter { message in
            message.labels.allSatisfy { !["TRASH", "SPAM", "DRAFT"].contains($0) }
        }
        guard visible.contains(where: { $0.labels.contains("INBOX") }) else { return nil }
        var remaining = budget
        var messages: [RemoteMessage] = []
        for entry in visible.suffix(6).reversed() {
            guard !entry.id.isEmpty, entry.id.allSatisfy(\.isHexDigit) else { throw ProviderError.malformed }
            let raw = try await body(for: entry, budget: remaining)
            guard raw.count <= remaining else { break }
            remaining -= raw.count
            messages.append(
                RemoteMessage(
                    id: entry.id, threadID: thread.id, raw: raw,
                    unread: entry.labels.contains("UNREAD"), date: entry.date,
                    sent: entry.labelIds?.contains("SENT"), inInbox: entry.labels.contains("INBOX")))
        }
        guard !messages.isEmpty else { return nil }
        return GmailConversation(id: thread.id, revision: thread.historyId, messages: messages.reversed())
    }

    private func body(for entry: GmailMetadata, budget: Int) async throws -> Data {
        struct Message: Decodable { let raw: String }
        guard budget > 0, (entry.sizeEstimate ?? 0) <= budget else { return entry.placeholder() }
        let message: Message = try await get(
            "messages/" + entry.id,
            query: [
                URLQueryItem(name: "format", value: "raw"),
                URLQueryItem(name: "fields", value: "raw"),
            ])
        guard message.raw.utf8.count <= 4 * ((budget + 2) / 3) else { return entry.placeholder() }
        var base64 = message.raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { throw ProviderError.malformed }
        return data.count <= budget ? data : entry.placeholder()
    }
}
