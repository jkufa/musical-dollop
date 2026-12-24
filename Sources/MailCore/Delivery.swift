import Foundation

public struct Delivery: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case queued, failed, uncertain
    }
    public let id: UUID
    public let subject: String
    public let recipient: String?
    public internal(set) var sourceThread: Int?
    public internal(set) var settledThread: Int?
    var previousLocation: Placement?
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
        try messages(in: space, category: "receipt")
    }

    @discardableResult
    public func enqueue(
        _ draft: Draft, due: Date, settle: Bool = false, immediate: Bool = false, conversation: MailThread? = nil
    ) throws -> Delivery {
        guard draft.ready, conversation == nil || conversation?.id == draft.threadID
        else { throw MailStoreError.invalidChange }
        return try transaction {
            let key = draft.id.uuidString
            guard try !contains(in: draft.space, category: "receipt", key: key),
                try !contains(in: draft.space, category: "outbox", key: key)
            else { throw MailStoreError.conflict }
            let settled = settle ? draft.threadID : nil
            let location = try settled.map { thread in
                try placement(thread, in: draft.space) ?? Placement(thread: thread, destination: .inbox, owner: nil)
            }
            let item = Delivery(
                id: draft.id, subject: draft.subject, recipient: draft.recipient,
                sourceThread: draft.threadID, settledThread: settled, previousLocation: location,
                immediate: immediate, due: due,
                state: .queued)
            try remove(in: draft.space, category: "recovered", key: key)
            try storeFiles(for: draft)
            try put(DraftRecord(draft), in: draft.space, category: "payload", key: key)
            try put(item, in: draft.space, category: "outbox", key: key)
            if let settled {
                try file(
                    settled, in: draft.space, destination: .settled, owner: draft.id, conversation: conversation)
            }
            return item
        }
    }

    public func reschedule(_ item: Delivery, in space: MailSpace, to date: Date) throws {
        try transaction {
            guard item.state == .queued else { throw MailStoreError.invalidChange }
            let (item, message) = try payload(item, in: space)
            guard try filesPresent(for: message) else { throw MailStoreError.malformed }
            var updated = item
            updated.due = date
            updated.immediate = false
            try restoreLocation(item, in: space)
            updated.settledThread = nil
            updated.previousLocation = nil
            try put(updated, in: space, category: "outbox", key: item.id.uuidString)
        }
    }

    public func recall(_ item: Delivery, in space: MailSpace) throws -> Draft {
        try transaction {
            let (item, message) = try payload(item, in: space)
            guard item.state != .uncertain else { throw MailStoreError.conflict }
            try restoreLocation(item, in: space)
            try put(message, in: space, category: "recovered", key: item.id.uuidString)
            try clear(item, in: space)
            return try materialize(message)
        }
    }

    public func recovered(in space: MailSpace) throws -> [Draft] {
        try messages(in: space, category: "recovered")
    }

    public func acknowledge(_ draft: Draft) throws {
        try transaction {
            let key = draft.id.uuidString
            guard try contains(in: draft.space, category: "recovered", key: key) else { return }
            try remove(in: draft.space, category: "recovered", key: key)
            try removeFiles(for: draft)
        }
    }

    public func claim(_ item: Delivery, in space: MailSpace) throws -> Draft {
        try transaction {
            guard item.state == .queued || item.state == .failed else { throw MailStoreError.conflict }
            let (item, message) = try payload(item, in: space)
            let draft = try materialize(message)
            guard try !hasReceipt(for: draft) else { throw MailStoreError.conflict }
            var claimed = item
            claimed.state = .uncertain
            try put(claimed, in: space, category: "outbox", key: item.id.uuidString)
            return draft
        }
    }

    public func finishSubmission(_ item: Delivery, in space: MailSpace, accepted: Bool) throws {
        try transaction {
            var expected = item
            expected.state = .uncertain
            let (claimed, message) = try payload(expected, in: space)
            guard try !hasReceipt(for: message.draft) else { throw MailStoreError.conflict }
            if accepted {
                try put(message, in: space, category: "receipt", key: item.id.uuidString)
                try clear(claimed, in: space)
            } else {
                try restoreLocation(claimed, in: space)
                var failed = claimed
                failed.state = .failed
                try put(failed, in: space, category: "outbox", key: item.id.uuidString)
            }
        }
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
            let (item, message) = try payload(item, in: space)
            let key = item.id.uuidString
            if try contains(in: space, category: "receipt", key: key) {
                try clear(item, in: space)
                return
            }
            guard item.state != .uncertain else { throw MailStoreError.conflict }
            var updated = item
            let intact = try filesPresent(for: message)
            guard intact || item.state == .queued else { throw MailStoreError.malformed }
            if outcome == .offline || !intact {
                updated.state = .failed
                try restoreLocation(item, in: space)
            } else {
                try put(message, in: space, category: "receipt", key: key)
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
        let message = try payload(item, in: space).message
        return MessagePreview(message.draft, attachmentNames: message.files?.map(\.name))
    }

    private func materialize(_ message: DraftRecord) throws -> Draft {
        try message.restored { try readFile($0, for: message.draft) }
    }

    private func messages(in space: MailSpace, category: String) throws -> [Draft] {
        try records(DraftRecord.self, in: space, category: category).map { message in
            guard message.draft.space == space else { throw MailStoreError.malformed }
            return try materialize(message)
        }
    }

    func payload(_ item: Delivery, in space: MailSpace) throws -> (delivery: Delivery, message: DraftRecord) {
        let key = item.id.uuidString
        guard let stored = try records(Delivery.self, in: space, category: "outbox", key: key).first,
            let message = try records(DraftRecord.self, in: space, category: "payload", key: key).first,
            message.draft.space == space, message.draft.id == item.id,
            item.previousLocation == nil || item.previousLocation?.thread == stored.settledThread,
            stored.sourceThread == nil || stored.sourceThread == message.draft.threadID,
            stored.settledThread == nil || stored.settledThread == message.draft.threadID
        else { throw MailStoreError.conflict }
        if let previous = stored.previousLocation {
            guard previous.thread == stored.sourceThread, previous.thread == stored.settledThread,
                previous.owner != item.id, space.destinations.contains(previous.destination)
            else { throw MailStoreError.conflict }
        }
        var expected = item
        expected.previousLocation = stored.previousLocation
        guard expected == stored else { throw MailStoreError.conflict }
        return (stored, message)
    }

    private func filesPresent(for message: DraftRecord) throws -> Bool {
        try (message.files ?? []).allSatisfy { try fileSize($0.id, for: message.draft) == $0.size }
    }

    private func clear(_ item: Delivery, in space: MailSpace) throws {
        try remove(in: space, category: "outbox", key: item.id.uuidString)
        try remove(in: space, category: "preview", key: item.id.uuidString)
        try remove(in: space, category: "payload", key: item.id.uuidString)
    }
}
