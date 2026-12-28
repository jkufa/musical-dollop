struct ViewedThread: Codable, Equatable, Sendable {
    let thread: Int
    fileprivate private(set) var seen: Set<Int> = []
    private var newest: FilingSnapshot?

    init(_ thread: MailThread, adding previous: ViewedThread? = nil) {
        self.thread = thread.id
        seen = (previous?.seen ?? []).union(thread.messages.flatMap(\.viewedMarks))
        newest = FilingSnapshot(thread)
    }

    func covers(_ message: MailMessage) -> Bool {
        seen.contains(message.id) || newest?.follows(message) == true
            || message.viewedMarks.contains(where: seen.contains)
    }
}

struct ViewedMail: Sendable {
    private var records: [Int: ViewedThread] = [:]
    private var owners: [Int: Int] = [:]

    init(_ saved: [ViewedThread] = []) {
        for record in saved { insert(record) }
    }

    subscript(thread: Int) -> ViewedThread? { records[thread] }

    func record(for thread: MailThread) -> ViewedThread? {
        if let record = records[thread.id] { return record }
        guard !owners.isEmpty else { return nil }
        return thread.messages.lazy.flatMap(\.viewedMarks).compactMap { owners[$0] }.first.flatMap { records[$0] }
    }

    mutating func insert(_ record: ViewedThread) {
        records[record.thread] = record
        for mark in record.seen { owners[mark] = record.thread }
    }
}

extension AccountMail {
    public var hasUnsavedViews: Bool { !unsavedViews.isEmpty }

    public func isUnread(_ thread: MailThread) -> Bool {
        guard thread.unread else { return false }
        guard let record = viewed.record(for: thread) else { return true }
        return thread.messages.contains { message in
            !message.fromSelf && thread.unreadMessages?.contains(message.id) != false && !record.covers(message)
        }
    }

    public mutating func markViewed() {
        guard let thread = inbox.selected, isUnread(thread) else { return }
        viewed.insert(ViewedThread(thread, adding: viewed.record(for: thread)))
        unsavedViews.insert(thread.id)
        if mailbox == .unread { keptInUnread.insert(thread.id) }
    }

    public mutating func dropOpenedFromUnread() {
        guard !keptInUnread.isEmpty else { return }
        keptInUnread = []
        reloadAfterEdit()
    }

    public mutating func saveViewed(to database: MailDatabase) throws {
        for id in unsavedViews {
            if let record = viewed[id] { try database.put(record, in: space, category: "viewed", key: String(id)) }
            unsavedViews.remove(id)
        }
    }

    public mutating func restoreViewed(from database: MailDatabase) throws {
        viewed = ViewedMail(try database.records(ViewedThread.self, in: space, category: "viewed"))
    }
}

extension MailMessage {
    fileprivate var fromSelf: Bool { outgoing == true || authored == true }

    fileprivate var viewedMarks: [Int] { internetMessageID == nil ? [id] : [id, fingerprint] }
}
