import Foundation

public struct FocusRow: Sendable, Equatable {
    public let message: MailMessage
    public let preview: String
    public let newerCount: Int
    public let inFocus: Bool
    public let category: String?
}

struct MailFocus: Codable, Sendable {
    enum Category: Codable, Sendable, Equatable {
        case manual(String?, existing: Set<Int>?)
        case predicted(String)

        var name: String? {
            switch self {
            case .manual(let name, _): name
            case .predicted(let name): name
            }
        }
    }

    enum CodingKeys: CodingKey {
        case thread, category, messages
    }

    let thread: Int
    var savedCategory: Category?
    var savedMessages: [Int: Bool] = [:]
    var category: Category?
    var messages: [Int: Bool] = [:]

    static func categoryName(_ input: String) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64,
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        return name.lowercased() == "receipts" ? "Shopping" : name
    }
}

struct MailFocusUndo: Sendable {
    enum Change: Sendable {
        case category(MailFocus.Category?)
        case message(Int, Bool?)
    }

    let thread: Int
    let selection: AccountMail.Selection
    let change: Change
}

extension Array where Element == MailThread {
    func newestFirst(by order: (MailThread) -> MailOrder?) -> Self {
        guard contains(where: { $0.latest.order != nil }) else { return self }
        let unknown = MailOrder(date: nil, position: .max)
        return sorted { (order($0) ?? unknown) > (order($1) ?? unknown) }
    }
}

extension AccountMail {
    func category(for id: Int) -> String? {
        if let category = focus[id]?.category { return category.name }
        return placements[id]?.category ?? automatic[id]?.category?.name
    }

    public func canChangeFocus(thread id: Int, message: MailMessage) -> Bool {
        !snoozed.contains(id) && !rules.contains { $0.address == message.address.lowercased() }
    }

    private func includes(_ message: MailMessage, in thread: MailThread) -> Bool {
        isInFocus(message, in: thread, following: automatic[thread.id])
    }

    func isInFocus(_ message: MailMessage, in thread: MailThread, following rules: RuleDecision?) -> Bool {
        guard canChangeFocus(thread: thread.id, message: message), location(thread.id) == .inbox,
            placements[thread.id]?.finished?.contains(message.id) != true
        else { return false }
        if let decision = focus[thread.id]?.messages[message.id] { return decision }
        if let decision = rules?.messages[message.id] { return decision.include }
        if let outgoing = message.outgoing { return !outgoing }
        if message.id == thread.latest.id { return true }
        return message.remoteID != nil || message.deliveredTo != nil || message.address.lowercased() != space.address
    }

    public func isInFocus(thread id: Int, message: Int) -> Bool {
        guard let thread = thread(id), let target = thread.messages.first(where: { $0.id == message })
        else { return false }
        return includes(target, in: thread)
    }

    func focusIndex(in thread: MailThread) -> Int? {
        thread.messages.lastIndex { includes($0, in: thread) }
    }

    public func focusRow(for thread: MailThread) -> FocusRow {
        let last = thread.messages.count - 1
        let index = mailbox.folder == .inbox ? focusIndex(in: thread) ?? last : last
        let message = thread.messages[index]
        return FocusRow(
            message: message, preview: index == last ? thread.preview : message.preview,
            newerCount: last - index, inFocus: includes(message, in: thread), category: category(for: thread.id))
    }

    public mutating func categorize(thread id: Int, as name: String?) {
        let normalized = name.flatMap(MailFocus.categoryName)
        guard let thread = thread(id), name == nil || normalized != nil else { return }
        let category = MailFocus.Category.manual(normalized, existing: Set(thread.messages.map(\.id)))
        let old = focus[id]?.category
        guard old != category else { return }
        previousPlacement = nil
        focusUndo = MailFocusUndo(thread: id, selection: selection, change: .category(old))
        focus[id, default: MailFocus(thread: id)].category = category
        reloadAfterEdit()
    }

    public mutating func applyFocusPrediction(_ prediction: FocusPrediction, thread id: Int, message: Int) {
        guard let thread = thread(id), let target = thread.messages.first(where: { $0.id == message }) else { return }
        var record = focus[id] ?? MailFocus(thread: id)
        if record.category == nil, category(for: id) == nil,
            let name = prediction.category.flatMap(MailFocus.categoryName)
        {
            record.category = .predicted(name)
            focus[id] = record
        }
        if case .manual(_, let existing) = record.category, existing?.contains(message) == true { return }
        guard includes(target, in: thread), record.messages[message] == nil, automatic[id]?.messages[message] == nil
        else {
            reloadAfterEdit()
            return
        }
        let input = FocusMessage(
            id: String(message), threadID: String(id), sender: target.sender, address: target.address,
            subject: thread.subject, text: target.readableText)
        var item = FocusItem(message: input)
        item.resolve(.success(prediction), elapsedMS: 0, categories: [])
        record.messages[message] = item.inFocus || !input.hasContent || input.address.isEmpty || reminded.contains(id)
        focus[id] = record
        reloadAfterEdit()
    }

    public mutating func correctFocus(thread id: Int, message: Int, include: Bool) {
        guard let thread = thread(id), let target = thread.messages.first(where: { $0.id == message }) else { return }
        let old = focus[id]?.messages[message]
        guard old != include || includes(target, in: thread) != include else { return }
        focusUndo = MailFocusUndo(thread: id, selection: selection, change: .message(message, old))
        previousPlacement = nil
        if include, let placement = placements[id],
            placement.destination != .inbox || placement.finished?.contains(message) == true
        {
            previousPlacement = placement
            let filed = placement.destination == .inbox ? [] : Set(thread.messages.map(\.id))
            var reopened = placement.moved(to: .inbox, finished: filed)
            if var boundary = placement.snapshot {
                boundary.restored = (boundary.restored ?? []).union([message])
                reopened.snapshot = boundary
            }
            reopened.finished?.remove(message)
            placements[id] = reopened
        }
        focus[id, default: MailFocus(thread: id)].messages[message] = include
        reloadAfterEdit()
    }

    public var canUndoFocus: Bool {
        if ruleUndo != nil { return true }
        guard let action = focusUndo, let thread = thread(action.thread) else { return false }
        if case .message(let message, _) = action.change { return thread.messages.contains { $0.id == message } }
        return true
    }

    public mutating func discardFocusUndo() {
        focusUndo = nil
        previousPlacement = nil
    }

    public mutating func undoFocus() -> Int? {
        guard canUndoFocus, let action = focusUndo else { return nil }
        let id = action.thread
        switch action.change {
        case .category(let category): focus[id]?.category = category
        case .message(let message, let previous):
            focus[id]?.messages[message] = previous
            if let prior = previousPlacement, let current = placements[id], let thread = thread(id) {
                previousPlacement = current
                if prior.snapshot != nil {
                    placements[id] = prior.reconciled(with: thread)
                } else {
                    var known = current.finished ?? []
                    known.insert(message)
                    let arrived = thread.messages.contains { !known.contains($0.id) && $0.outgoing != true }
                    placements[id] =
                        prior.destination != .inbox && arrived
                        ? prior.moved(to: .inbox, owner: prior.owner, finished: known) : prior
                }
            }
        }
        focusUndo = nil
        restore(action.selection)
        return id
    }

}
