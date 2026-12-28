import Foundation

public struct RulePreview: Sendable {
    package struct CategoryChange: Sendable, Equatable {
        package let thread: Int
        package let destination: String?
    }

    struct Change: Sendable {
        let before: RuleDecision
        let after: RuleDecision
        let visible: Bool

        func reverting(_ current: RuleDecision, keepVisible: Bool) -> RuleDecision {
            var restored = current
            if current.category == after.category { restored.category = before.category }
            for id in Set(before.messages.keys).union(after.messages.keys)
            where current.messages[id] == after.messages[id] {
                if keepVisible && before.messages[id]?.include == false { continue }
                restored.messages[id] = before.messages[id]
            }
            return restored
        }
    }

    public let matches: [MailTarget]
    public let leavingFocus: [MailTarget]
    public let enteringFocus: [MailTarget]
    public var recategorized: [Int] { categoryChanges.map(\.thread) }
    let changes: [Change]
    package let rule: MailRule
    let others: [MailRule]
    let space: MailSpace

    public var changedConversations: Int { changes.count(where: \.visible) }
    package var affectedConversations: Int { changes.count }

    package var categoryChanges: [CategoryChange] {
        changes.compactMap { change in
            guard change.before.category?.name != change.after.category?.name else { return nil }
            return CategoryChange(thread: change.after.thread, destination: change.after.category?.name)
        }
    }

    package var unchangedVisibility: [MailTarget: Bool] {
        let moved = Set(leavingFocus + enteringFocus)
        var decisions: [MailTarget: Bool] = [:]
        for change in changes {
            let messages = Set(change.before.messages.keys).union(change.after.messages.keys)
            for id in messages where change.before.messages[id] != change.after.messages[id] {
                let target = MailTarget(thread: change.after.thread, message: id)
                if !moved.contains(target) { decisions[target] = change.after.messages[id]?.include == true }
            }
        }
        return decisions
    }
}

public struct RuleChange: Sendable {
    public let previous: MailRule?
    public let saved: MailRule
    let changes: [RulePreview.Change]

    public var changedConversations: Int { changes.count(where: \.visible) }
}

struct RuleUndo: Sendable {
    let edit: RuleChange?
    let changes: [RulePreview.Change]
    let selection: AccountMail.Selection
    var awakened: Set<Int> = []
}

extension AccountMail {
    public func preview(_ rule: MailRule, among rules: [MailRule]) -> RulePreview {
        let others = rules.filter { $0.id != rule.id }.sorted(by: MailRule.newer)
        let set = MailRuleSet(others + [rule])
        var matches: [MailTarget] = []
        var changes: [RulePreview.Change] = []
        var leaving: [MailTarget] = []
        var entering: [MailTarget] = []
        for thread in cachedThreads {
            let stamped = automatic[thread.id] != nil
            let effects = thread.messages.compactMap { message -> (MailMessage, FocusEffects<MailRule>)? in
                guard acceptsRules(message) else { return nil }
                let matched = set.matches(message, in: thread)
                guard matched.contains(rule) else { return stamped ? (message, FocusEffects(matched)) : nil }
                matches.append(MailTarget(thread: thread.id, message: message.id))
                return (message, FocusEffects(matched))
            }
            guard !effects.isEmpty else { continue }
            let before = automatic[thread.id] ?? RuleDecision(thread: thread.id)
            var after = before
            after.category = recategorized(before.category, by: rule, effects: effects.map(\.1), thread: thread.id)
            for (message, effect) in effects
            where effect.focus == rule || before.messages[message.id]?.rule == rule.id {
                let visible = isInFocus(thread: thread.id, message: message.id)
                guard let next = refocused(after, message: message, in: thread, by: effect.focus) else { continue }
                after = next
                guard isInFocus(message, in: thread, following: next) != visible else { continue }
                let target = MailTarget(thread: thread.id, message: message.id)
                if visible { leaving.append(target) } else { entering.append(target) }
            }
            guard after != before else { continue }
            let moved = leaving.last?.thread == thread.id || entering.last?.thread == thread.id
            changes.append(
                RulePreview.Change(
                    before: before, after: after, visible: moved || before.category != after.category))
        }
        return RulePreview(
            matches: matches, leavingFocus: leaving, enteringFocus: entering,
            changes: changes, rule: rule, others: others, space: space)
    }

    private func refocused(
        _ decision: RuleDecision, message: MailMessage, in thread: MailThread, by rule: MailRule?
    ) -> RuleDecision? {
        var next = decision
        next.messages[message.id] = RuleDecision.Focus(rule)
        let visible = isInFocus(thread: thread.id, message: message.id)
        let staysVisible = isInFocus(message, in: thread, following: next)
        guard visible else { return staysVisible ? next : nil }
        let allowed = staysVisible ? focus[thread.id]?.messages[message.id] == nil : !reminded.contains(thread.id)
        return allowed ? next : nil
    }

    private func recategorized(
        _ current: RuleDecision.Category?, by rule: MailRule, effects: [FocusEffects<MailRule>], thread: Int
    ) -> RuleDecision.Category? {
        guard focus[thread]?.category == nil, placements[thread]?.category == nil else { return current }
        let winners = effects.compactMap(\.category)
        let next = winners.contains(rule) ? rule : current?.rule == rule.id ? winners.first : nil
        guard next != nil || current?.rule == rule.id else { return current }
        return next?.category == current?.name ? current : RuleDecision.Category(next)
    }

    public var canUndoRule: Bool { ruleUndo != nil }
    public var canUndoCleanup: Bool { ruleUndo.map { $0.edit == nil } ?? false }
    public var keptAllInReview: Bool { canUndoCleanup && ruleUndo?.changes.contains(where: \.visible) == false }

    public mutating func apply(_ change: RuleChange) { apply(change.changes, edit: change) }

    mutating func apply(_ changes: [RulePreview.Change], edit: RuleChange? = nil) {
        let selection = selection
        for item in changes { automatic[item.after.thread] = item.after }
        reloadAfterEdit()
        discardFocusUndo()
        ruleUndo = RuleUndo(edit: edit, changes: changes, selection: selection)
    }

    public mutating func undoRule(in database: MailDatabase) throws -> RuleChange? {
        guard let undo = ruleUndo else { return nil }
        for restored in try database.revert(undo, in: space) {
            automatic[restored.thread] = restored.isEmpty ? nil : restored
        }
        discardFocusUndo()
        restore(undo.selection)
        return undo.edit
    }
}

extension MailDatabase {
    public func save(
        _ rule: MailRule, replacing original: MailRule? = nil, applying preview: RulePreview? = nil,
        in space: MailSpace
    ) throws -> RuleChange {
        try transaction {
            guard original == nil || original?.id == rule.id,
                try mailRule(rule.id.uuidString, in: space) == original
            else { throw MailRuleError.changed }
            let saved = try mailRules(in: space)
            let others = saved.rules.filter { $0.id != rule.id }
            guard !others.contains(where: rule.covers) else { throw MailRuleError.duplicate }
            if let preview {
                guard !saved.damaged || preview.leavingFocus.isEmpty else { throw MailRuleError.damaged }
                guard preview.rule == rule, preview.others == others, preview.space == space
                else { throw MailRuleError.stalePreview }
            }
            try put(rule, in: space)
            let reminded = Set(try reminders(in: space).map(\.thread))
            let applied = try (preview?.changes ?? []).filter { change in
                let thread = change.after.thread
                guard try ruleDecision(for: thread, in: space) ?? RuleDecision(thread: thread) == change.before,
                    let manual = try manualChoices(for: thread, in: space)
                else { return false }
                let messages = change.after.messages.filter { change.before.messages[$0.key] != $0.value }
                return (change.before.category == change.after.category || !manual.category)
                    && manual.messages.isDisjoint(with: messages.keys)
                    && (!reminded.contains(thread) || messages.values.allSatisfy(\.include))
            }
            for change in applied { try save(change.after, in: space) }
            return RuleChange(previous: original, saved: rule, changes: applied)
        }
    }

    func revert(_ undo: RuleUndo, in space: MailSpace) throws -> [RuleDecision] {
        try transaction {
            if let edit = undo.edit {
                guard try mailRule(edit.saved.id.uuidString, in: space) == edit.saved else {
                    throw MailRuleError.changed
                }
                if let previous = edit.previous {
                    let rules = try mailRules(in: space).rules
                    guard !rules.contains(where: { $0.id != previous.id && previous.covers($0) }) else {
                        throw MailRuleError.changed
                    }
                    try put(previous, in: space)
                } else {
                    try removeRule(edit.saved.id, in: space)
                }
            }
            let incomplete = try mailRules(in: space).damaged
            let reminded = undo.awakened.union(try reminders(in: space).map(\.thread))
            return try undo.changes.map { item in
                let thread = item.after.thread
                let current = try ruleDecision(for: thread, in: space) ?? RuleDecision(thread: thread)
                let restored = item.reverting(current, keepVisible: incomplete || reminded.contains(thread))
                try save(restored, in: space)
                return restored
            }
        }
    }
}
