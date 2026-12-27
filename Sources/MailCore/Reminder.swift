import Foundation

public struct Reminder: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case snooze, followUp
    }

    public var id: String { kind.rawValue + "-" + String(thread) }
    public let thread: Int
    public let subject: String
    public let kind: Kind
    public private(set) var due: Date
    public var ready = false

    public init(_ source: MailThread, kind: Kind, due: Date) {
        thread = source.id
        subject = source.subject
        self.kind = kind
        self.due = due
    }

    public func rescheduled(to date: Date) -> Reminder {
        var updated = self
        updated.due = date
        updated.ready = false
        return updated
    }
}

extension MailDatabase {
    public func reminders(in space: MailSpace) throws -> [Reminder] {
        try records(Reminder.self, in: space, category: "reminder").sorted { $0.due < $1.due }
    }

    public func save(_ reminder: Reminder, in space: MailSpace) throws {
        try put(reminder, in: space, category: "reminder", key: reminder.id)
    }

    public func cancel(_ reminder: Reminder, in space: MailSpace) throws {
        try remove(in: space, category: "reminder", key: reminder.id)
    }

    public func awakenedThreads(in space: MailSpace) throws -> Set<Int> {
        Set(try recordKeys(in: space, category: "awakened").compactMap(Int.init))
    }

    public func wake(in space: MailSpace, now: Date) throws -> [Reminder] {
        try transaction {
            let items = try reminders(in: space)
            for var item in items where !item.ready && item.due <= now {
                item.ready = true
                try save(item, in: space)
                try bringBack(item.thread, in: space)
                try put(item.thread, in: space, category: "awakened", key: String(item.thread))
            }
            return try reminders(in: space)
        }
    }
}
