import Foundation

public struct FocusCleanup: Sendable {
    public struct Item: Identifiable, Sendable {
        public let id: MailTarget
        public let sender: String
        public let subject: String
        public let timestamp: String
        public let preference: MailRule
        let address: String
        let date: Date
        let before: RuleDecision.Focus?
    }

    public let items: [Item]
    let rules: [MailRule]
    let space: MailSpace

    public func limited(to targets: Set<MailTarget>) -> FocusCleanup {
        FocusCleanup(items: items.filter { targets.contains($0.id) }, rules: rules, space: space)
    }
}

public struct FocusCleanupChange: Sendable {
    public let removed: Int
    public let skipped: Int
    let changes: [RulePreview.Change]

    public var hasChanges: Bool { !changes.isEmpty }
}

extension AccountMail {
    public func focusCleanup(
        among rules: [MailRule], for preferences: Set<MailRule.ID>, protecting awakened: Set<Int>, now: Date = .now
    ) -> FocusCleanup {
        let set = MailRuleSet(rules)
        let items = cachedThreads.filter { !reminded.contains($0.id) && !awakened.contains($0.id) }.flatMap { thread in
            thread.messages.compactMap { message -> FocusCleanup.Item? in
                guard let date = recentArrival(message, now: now), isInFocus(thread: thread.id, message: message.id),
                    focus[thread.id]?.messages[message.id] == nil,
                    let rule = FocusEffects(set.matches(message, in: thread)).focus,
                    automatic[thread.id]?.messages[message.id]?.exception != true,
                    rule.isPreference, rule.include == false, preferences.contains(rule.id)
                else { return nil }
                return FocusCleanup.Item(
                    id: MailTarget(thread: thread.id, message: message.id), sender: message.sender,
                    subject: thread.subject(of: message), timestamp: WireDate.display(date), preference: rule,
                    address: message.address.lowercased(), date: date,
                    before: automatic[thread.id]?.messages[message.id])
            }
        }
        return FocusCleanup(
            items: items.sorted { ($0.date, $0.id.message) > ($1.date, $1.id.message) },
            rules: rules.sorted(by: MailRule.newer), space: space)
    }

    public func previewText(of target: MailTarget) -> String {
        thread(target.thread)?.messages.first { $0.id == target.message }?.preview ?? ""
    }

    public mutating func apply(_ cleanup: FocusCleanupChange) {
        if cleanup.hasChanges { apply(cleanup.changes) }
    }
}

extension MailDatabase {
    public func apply(_ cleanup: FocusCleanup, removing targets: Set<MailTarget>, in space: MailSpace) throws
        -> FocusCleanupChange
    {
        try transaction {
            let saved = try mailRules(in: space)
            guard !saved.damaged else { throw MailRuleError.damaged }
            guard cleanup.space == space, cleanup.rules == saved.rules else { throw MailRuleError.stalePreview }
            let blocked = Set(try rules(in: space).map(\.address))
            let protected = try awakenedThreads(in: space).union(reminders(in: space).map(\.thread))
            let threads = Dictionary(grouping: cleanup.items) { $0.id.thread }.filter { !protected.contains($0.key) }
            let updates = try threads.compactMap { thread, items -> (change: RulePreview.Change, removed: Int)? in
                let current = try unchanged(items, in: thread, space: space).filter { !blocked.contains($0.address) }
                guard !current.isEmpty else { return nil }
                let before = try ruleDecision(for: thread, in: space) ?? RuleDecision(thread: thread)
                var after = before
                for item in current {
                    let removes = targets.contains(item.id)
                    after.messages[item.id.message] = RuleDecision.Focus(
                        include: !removes, rule: item.preference.id, exception: removes ? nil : true)
                }
                let removed = current.count { targets.contains($0.id) }
                return (RulePreview.Change(before: before, after: after, visible: removed > 0), removed)
            }
            let removed = updates.map(\.removed).reduce(0, +)
            for update in updates { try save(update.change.after, in: space) }
            return FocusCleanupChange(
                removed: removed, skipped: targets.count - removed, changes: updates.map(\.change))
        }
    }

    private func unchanged(_ items: [FocusCleanup.Item], in thread: Int, space: MailSpace) throws
        -> [FocusCleanup.Item]
    {
        let filed = try placement(thread, in: space)
        guard let manual = try manualChoices(for: thread, in: space), filed?.destination ?? .inbox == .inbox
        else { return [] }
        let decided = try ruleDecision(for: thread, in: space)?.messages ?? [:]
        return items.filter { item in
            let message = item.id.message
            return !manual.messages.contains(message) && filed?.finished?.contains(message) != true
                && decided[message] == item.before
        }
    }
}
