import Foundation

public struct FocusInbox: Codable, Equatable, Sendable {
    public private(set) var categories: [String] = []
    public private(set) var items: [FocusItem] = []
    public private(set) var rules: [FocusRule] = []

    private let inboxID: UUID
    private var examples: [FocusExample] = []
    private var lastEdit: Edit?

    private enum Edit: Codable, Sendable, Equatable {
        case messages([FocusItem], [FocusExample])
        case rules([FocusRule])
        case category(String)
    }

    public init(categories: [String]) {
        inboxID = UUID()
        for category in categories {
            addCategory(category)
        }
        lastEdit = nil
    }

    public var canUndo: Bool {
        if case .category(let name) = lastEdit {
            return !items.contains(where: { $0.category == name })
        }
        return lastEdit != nil
    }

    public var offer: FocusOffer? {
        guard items.contains(where: { $0.recovery == .suggested }) else { return nil }
        let conversations = Dictionary(grouping: items, by: \.message.threadID)
        let revisions = conversations.compactMapValues { conversation -> [String: Int]? in
            guard conversation.contains(where: { $0.recovery == .suggested }),
                conversation.allSatisfy({ !$0.pending && (!$0.inFocus || $0.recovery == .suggested) })
            else { return nil }
            return Dictionary(uniqueKeysWithValues: conversation.map { ($0.id, $0.revision) })
        }
        guard !revisions.isEmpty else { return nil }
        return FocusOffer(threadIDs: revisions.keys.sorted(), inboxID: inboxID, revisions: revisions)
    }

    public func request(for id: String) -> FocusRequest? {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].needsClassification else {
            return nil
        }
        let message = items[index].message
        let context = items[index...].dropFirst().lazy.map(\.message)
            .filter { $0.threadID == message.threadID && $0.hasContent }
            .prefix(2)
        return FocusRequest(
            message: message,
            categories: categories,
            examples: examples.filter(message.matches),
            context: Array(context.reversed())
        )
    }

    public mutating func insert(_ message: FocusMessage) {
        guard !items.contains(where: { $0.id == message.id }) else { return }
        items.insert(FocusItem(message, rules: rules, categories: categories), at: 0)
    }

    public mutating func resolve(
        _ id: String, revision: Int, result: Result<FocusPrediction, FocusFailure>, elapsedMS: Int
    ) {
        guard let index = items.firstIndex(where: { $0.id == id }),
            items[index].revision == revision, items[index].needsClassification
        else { return }
        items[index].resolve(result, elapsedMS: elapsedMS, categories: categories)
    }

    public mutating func apply(_ action: FocusAction) {
        switch action {
        case .setFocus(let id, let include):
            correct(id, include: include)
        case .setCategory(let id, let category):
            correct(id, category: category)
        case .settle(let threadID, let revisions):
            let indices = items.indices.filter { index in
                let item = items[index]
                return item.message.threadID == threadID && !item.pending && item.reason != .settled
                    && (revisions == nil || revisions?[item.id] == item.revision)
            }
            edit(indices) { $0.setVisibility(false, reason: .settled) }
        case .remind(let id):
            remind(id)
        case .addRule(let rule):
            addRule(rule)
        case .deleteRule(let id):
            deleteRule(id)
        case .addCategory(let category):
            addCategory(category)
        case .cleanup(let snapshot):
            review(snapshot, remove: true)
        case .dismiss(let snapshot):
            review(snapshot, remove: false)
        case .undo:
            undo()
        }
    }

    private mutating func remind(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].setVisibility(true, reason: .reminder)
        items[index].revision += 1
    }

    private mutating func correct(_ id: String, category: String? = nil, include: Bool? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }),
            category.map(categories.contains) ?? true
        else { return }
        edit([index]) { item in
            if let include {
                item.setVisibility(include, reason: .manual)
            } else {
                item.correctCategory(category)
            }
        }
        let message = items[index].message
        guard let kind = message.kind, kind.contains(where: { !$0.isWhitespace }),
            message.address.contains(where: { !$0.isWhitespace })
        else { return }
        let previous = examples.first(where: message.matches)
        examples.removeAll(where: message.matches)
        let example = FocusExample(
            kind: kind,
            address: message.address,
            category: include == nil ? category : previous?.category,
            include: include ?? previous?.include
        )
        if example.include != nil || example.category != nil {
            examples.append(example)
        }
    }

    private mutating func addRule(_ rule: FocusRule) {
        guard rule.address.contains(where: { !$0.isWhitespace }),
            rule.kind?.contains(where: { !$0.isWhitespace }) != false, rule.category != nil || rule.include != nil,
            rule.category.map(categories.contains) ?? true,
            !rules.contains(where: { $0.id == rule.id })
        else { return }
        lastEdit = .rules(rules)
        rules.append(rule)
    }

    private mutating func deleteRule(_ id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        lastEdit = .rules(rules)
        rules.remove(at: index)
    }

    private mutating func addCategory(_ name: String) {
        let category = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !category.isEmpty,
            !categories.contains(where: { $0.caseInsensitiveCompare(category) == .orderedSame })
        else { return }
        categories.append(category)
        lastEdit = .category(category)
    }

    private mutating func review(_ snapshot: FocusOffer, remove: Bool) {
        guard snapshot.inboxID == inboxID, let current = offer else { return }
        let eligible = Set(
            snapshot.threadIDs.filter { threadID in
                guard let captured = snapshot.revisions[threadID] else { return false }
                return captured == current.revisions[threadID]
            })
        let indices = items.indices.filter { index in
            items[index].recovery == .suggested && eligible.contains(items[index].message.threadID)
        }
        edit(indices) { item in
            item.recovery = nil
            if remove { item.setVisibility(false, reason: .model) }
        }
    }

    private mutating func edit(_ indices: [Int], change: (inout FocusItem) -> Void) {
        guard !indices.isEmpty else { return }
        lastEdit = .messages(indices.map { items[$0] }, examples)
        for index in indices {
            change(&items[index])
            items[index].revision += 1
        }
    }

    private mutating func undo() {
        guard canUndo, let lastEdit else { return }
        self.lastEdit = nil
        switch lastEdit {
        case .rules(let previous):
            rules = previous
        case .category(let name):
            categories.removeAll { $0 == name }
        case .messages(let previous, let feedback):
            examples = feedback
            let prior = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
            for index in items.indices {
                let current = items[index]
                guard var item = prior[current.id], item.revision + 1 == current.revision else { continue }
                item.revision = current.revision + 1
                if item.pending {
                    item.resolve(.failure(.unavailable), elapsedMS: 0, categories: categories)
                }
                items[index] = item
            }
        }
    }
}
