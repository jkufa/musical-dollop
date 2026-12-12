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
    private let work: [MailRecord]
    private let personal: [MailRecord]

    public init(work: [MailThread] = SampleMail.work()) {
        self.work = Self.records(work)
        personal = Self.records(SampleMail.inbox(count: 1))
    }

    private static func records(_ threads: [MailThread]) -> [MailRecord] {
        let messages = threads.flatMap { thread in
            thread.messages.map { message in
                MailRecord(
                    threadID: thread.id, subject: thread.subject, preview: thread.preview,
                    unread: thread.unread, message: message, labels: ["Inbox", "All Mail"])
            }
        }
        let backfill = messages.filter { $0.message.id < 11 }
        let original = messages.filter { $0.message.id >= 11 && $0.threadID <= 12 }
        return original + backfill + messages.filter { $0.threadID > 12 }
    }

    public func changes(in space: MailSpace, after cursor: Int, limit: Int) -> [MailChange] {
        let revisions = space == .work ? work : personal
        guard cursor >= 0, cursor < revisions.count, limit > 0 else { return [] }
        return revisions.indices.dropFirst(cursor).prefix(limit).map { offset in
            let record = revisions[offset]
            return MailChange(revision: offset + 1, messageID: record.message.id, record: record)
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
        let filter = MailQuery(query, in: space)
        let messages = try records(MailRecord.self, in: space, category: "messages")
        return Dictionary(grouping: messages, by: \.threadID).values.compactMap { group -> MailThread? in
            let ordered = group.count == 1 ? group : group.sorted { $0.message.id < $1.message.id }
            guard let latest = ordered.last else { return nil }
            return MailThread(
                id: latest.threadID, subject: latest.subject, preview: latest.preview,
                unread: ordered.contains(where: \.unread), earlier: ordered.dropLast().map(\.message),
                latest: latest.message)
        }
        .filter { query.isEmpty || filter.matches($0) }
        .sorted { $0.id < $1.id }
    }
}
