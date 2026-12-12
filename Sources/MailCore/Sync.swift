import Foundation

public struct MailRecord: Codable, Sendable {
    public let threadID: Int
    public let subject: String
    public let preview: String
    public let unread: Bool
    public let message: MailMessage
    public let labels: Set<String>
}

public struct MailChange: Sendable {
    public let revision: Int
    public let messageID: Int
    public let record: MailRecord?
}

public protocol MailSource {
    func changes(in space: MailSpace, after cursor: Int, limit: Int) throws -> [MailChange]
}

public struct SampleSource: MailSource {
    private let work: [MailThread]
    public init(work: [MailThread] = SampleMail.work()) { self.work = work }

    public func changes(in space: MailSpace, after cursor: Int, limit: Int) -> [MailChange] {
        let threads = space == .work ? work : SampleMail.inbox(count: 1)
        let messages = threads.flatMap { thread in
            thread.messages.map { message in
                MailRecord(
                    threadID: thread.id, subject: thread.subject, preview: thread.preview,
                    unread: thread.unread, message: message, labels: ["Inbox", "All Mail"])
            }
        }
        return messages.enumerated().dropFirst(cursor).prefix(limit).map { offset, record in
            MailChange(revision: offset + 1, messageID: record.message.id, record: record)
        }
    }
}

extension MailDatabase {
    public func cursor(in space: MailSpace) throws -> Int {
        try records(Int.self, in: space, category: "sync", key: "cursor").first ?? 0
    }

    @discardableResult
    public func sync(_ source: some MailSource, in space: MailSpace, limit: Int = 100) throws -> Int {
        guard (1...500).contains(limit) else { throw MailStoreError.invalidChange }
        let start = try cursor(in: space)
        let changes = try source.changes(in: space, after: start, limit: limit)
        guard changes.count <= limit else { throw MailStoreError.invalidChange }
        guard !changes.isEmpty else { return 0 }
        return try transaction {
            guard try cursor(in: space) == start else { throw MailStoreError.conflict }
            var revision = start
            for change in changes {
                guard change.revision > revision else { throw MailStoreError.invalidChange }
                let key = String(change.messageID)
                if let record = change.record {
                    guard record.message.id == change.messageID else { throw MailStoreError.invalidChange }
                    try put(record, in: space, category: "messages", key: key)
                } else {
                    try remove(in: space, category: "messages", key: key)
                }
                revision = change.revision
            }
            try put(revision, in: space, category: "sync", key: "cursor")
            return changes.count
        }
    }

    public func threads(in space: MailSpace, matching query: String = "") throws -> [MailThread] {
        let messages = try records(MailRecord.self, in: space, category: "messages")
        return Dictionary(grouping: messages, by: \.threadID).values.compactMap { group -> MailThread? in
            let ordered = group.sorted { $0.message.id < $1.message.id }
            guard let latest = ordered.last else { return nil }
            return MailThread(
                id: latest.threadID, subject: latest.subject, preview: latest.preview,
                unread: ordered.contains(where: \.unread), earlier: ordered.dropLast().map(\.message),
                latest: latest.message)
        }
        .filter { $0.matches(query, in: space) }
        .sorted { $0.id < $1.id }
    }
}

extension MailThread {
    func matches(_ query: String, in space: MailSpace) -> Bool {
        guard !query.isEmpty else { return true }
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { part in
            let word = String(part)
            if word.lowercased().hasPrefix("to:") {
                let alias = word.dropFirst(3).lowercased()
                return messages.contains { ($0.deliveredTo ?? space.address).lowercased() == alias }
            }
            if subject.localizedStandardContains(word) || preview.localizedStandardContains(word) { return true }
            return messages.contains { message in
                if message.sender.localizedStandardContains(word) || message.address.localizedStandardContains(word) {
                    return true
                }
                switch message.body {
                case .plain(let text): return text.localizedStandardContains(word)
                case .html(let markup): return markup.localizedStandardContains(word)
                }
            }
        }
    }
}
