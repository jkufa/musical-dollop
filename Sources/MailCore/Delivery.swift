import Foundation

public struct Delivery: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case queued, failed, uncertain
    }
    public let id: UUID
    public let subject: String
    public let recipient: String?
    public internal(set) var settledThread: Int?
    public var immediate: Bool?
    public var due: Date
    public var state: State
}

public enum TransportOutcome: Sendable {
    case accepted, offline, lostConfirmation
}

extension MailDatabase {
    public func pending(in space: MailSpace) throws -> [Delivery] {
        try records(Delivery.self, in: space, category: "outbox").sorted { $0.due < $1.due }
    }

    public func hasReceipt(for draft: Draft) throws -> Bool {
        try contains(in: draft.space, category: "receipt", key: draft.id.uuidString)
    }

    public func received(in space: MailSpace) throws -> [Draft] {
        try records(Draft.self, in: space, category: "receipt")
    }

    @discardableResult
    public func enqueue(_ draft: Draft, due: Date, settle: Bool = false, immediate: Bool = false) throws -> Delivery {
        guard draft.ready else { throw MailStoreError.invalidChange }
        return try transaction {
            let key = draft.id.uuidString
            guard try !contains(in: draft.space, category: "receipt", key: key),
                try !contains(in: draft.space, category: "outbox", key: key)
            else { throw MailStoreError.conflict }
            let item = Delivery(
                id: draft.id, subject: draft.subject, recipient: draft.recipient,
                settledThread: settle ? draft.threadID : nil,
                immediate: immediate, due: due,
                state: .queued)
            try remove(in: draft.space, category: "recovered", key: key)
            if draft.attachments?.isEmpty == false {
                try put(MessagePreview(draft), in: draft.space, category: "preview", key: key)
            }
            try put(draft, in: draft.space, category: "payload", key: key)
            try put(item, in: draft.space, category: "outbox", key: key)
            if let thread = item.settledThread {
                try file(thread, in: draft.space, destination: .settled, owner: draft.id)
            }
            return item
        }
    }

    public func reschedule(_ item: Delivery, in space: MailSpace, to date: Date) throws {
        try transaction {
            guard item.state == .queued else { throw MailStoreError.invalidChange }
            _ = try payload(item, in: space)
            var updated = item
            updated.due = date
            updated.immediate = false
            try restoreLocation(item, in: space)
            updated.settledThread = nil
            try put(updated, in: space, category: "outbox", key: item.id.uuidString)
        }
    }

    public func recall(_ item: Delivery, in space: MailSpace) throws -> Draft {
        try transaction {
            let draft = try payload(item, in: space)
            guard item.state != .uncertain else { throw MailStoreError.conflict }
            try restoreLocation(item, in: space)
            try put(draft, in: space, category: "recovered", key: item.id.uuidString)
            try clear(item, in: space)
            return draft
        }
    }

    public func recovered(in space: MailSpace) throws -> [Draft] {
        try records(Draft.self, in: space, category: "recovered")
    }

    public func acknowledge(_ draft: Draft) throws {
        try remove(in: draft.space, category: "recovered", key: draft.id.uuidString)
    }

    public func runDue(in space: MailSpace, now: Date, outcome: TransportOutcome = .accepted) throws {
        for item in try pending(in: space) where item.state == .queued && item.due <= now {
            try attempt(item, in: space, outcome: outcome)
        }
    }

    public func retry(_ item: Delivery, in space: MailSpace) throws {
        guard item.state != .queued else { throw MailStoreError.invalidChange }
        try attempt(item, in: space, outcome: .accepted)
    }

    private func attempt(_ item: Delivery, in space: MailSpace, outcome: TransportOutcome) throws {
        try transaction {
            let draft = try payload(item, in: space)
            let key = item.id.uuidString
            if try contains(in: space, category: "receipt", key: key) {
                try clear(item, in: space)
                return
            }
            guard item.state != .uncertain else { throw MailStoreError.conflict }
            var updated = item
            if outcome == .offline {
                updated.state = .failed
                try restoreLocation(item, in: space)
            } else {
                try put(draft, in: space, category: "receipt", key: key)
                if outcome == .accepted {
                    try clear(item, in: space)
                    return
                }
                updated.state = .uncertain
            }
            try put(updated, in: space, category: "outbox", key: key)
        }
    }

    public func preview(_ item: Delivery, in space: MailSpace) throws -> MessagePreview {
        if let preview = try records(MessagePreview.self, in: space, category: "preview", key: item.id.uuidString).first
        {
            return preview
        }
        return try MessagePreview(payload(item, in: space))
    }

    private func payload(_ item: Delivery, in space: MailSpace) throws -> Draft {
        let key = item.id.uuidString
        guard try records(Delivery.self, in: space, category: "outbox", key: key).first == item,
            let draft = try records(Draft.self, in: space, category: "payload", key: key).first,
            draft.space == space, draft.id == item.id
        else { throw MailStoreError.conflict }
        return draft
    }

    private func clear(_ item: Delivery, in space: MailSpace) throws {
        try remove(in: space, category: "outbox", key: item.id.uuidString)
        try remove(in: space, category: "preview", key: item.id.uuidString)
        try remove(in: space, category: "payload", key: item.id.uuidString)
    }
}
