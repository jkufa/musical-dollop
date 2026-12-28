import Foundation
import MailCore

extension Workspace {
    var ruleDraft: RuleDraft? {
        get { session.ruleDraft }
        set { session.ruleDraft = newValue }
    }

    var canOpenRule: Bool { editor == nil && !sheetPresented && !palette }

    var previewedRuleOffer: RuleOffer? {
        guard !mailbox.isCollection, let thread = inbox.selected else { return nil }
        let message = session.mail.focusRow(for: thread).message
        return session.mail.acceptsRules(message)
            ? RuleOffer(target: MailTarget(thread: thread.id, message: message.id)) : nil
    }

    var ruleActionTitle: String { previewedRuleOffer.map(ruleTitle) ?? MailCommand.rule.label }

    func ruleOffer(_ target: MailTarget, category: String? = nil, include: Bool? = nil) -> RuleOffer? {
        guard let message = message(for: target), session.mail.acceptsRules(message) else { return nil }
        let clear = category == nil && include == nil
        let offer = RuleOffer(target: target, category: category, include: include, clearCategory: clear)
        return clear && matchingRule(for: offer)?.category == nil ? nil : offer
    }

    func matchingRules(for target: MailTarget) -> [MailRule] {
        session.mail.rules(matching: target, from: session.rules)
    }

    private func matchingRule(for offer: RuleOffer) -> MailRule? {
        let matches = matchingRules(for: offer.target)
        if offer.include != nil { return matches.first { $0.include != nil } ?? matches.first }
        if offer.category != nil || offer.clearCategory {
            return matches.first { $0.category != nil } ?? matches.first
        }
        return matches.first
    }

    func ruleTitle(for offer: RuleOffer) -> String {
        matchingRule(for: offer) == nil ? "Create Rule…" : "Edit Rule…"
    }

    func sortPreviewed(with command: MailCommand) {
        guard command == .rule else { return toggleFocus() }
        if let previewedRuleOffer { openRule(previewedRuleOffer) }
    }

    func openRule(_ offer: RuleOffer, editing selected: MailRule? = nil) {
        guard canOpenRule else { return }
        if let selected, !matchingRules(for: offer.target).contains(selected) { return }
        let rule = selected ?? matchingRule(for: offer)
        guard var draft = rule.map(RuleDraft.init(editing:)) ?? newRule(offer) else { return }
        if offer.category != nil || offer.clearCategory { draft.category = offer.category }
        if let include = offer.include { draft.include = include }
        session.ruleDraft = draft
    }

    private func message(for target: MailTarget) -> MailMessage? {
        session.mail.thread(target.thread)?.messages.first { $0.id == target.message }
    }

    private func newRule(_ offer: RuleOffer) -> RuleDraft? {
        guard let thread = session.mail.thread(offer.target.thread), let message = message(for: offer.target),
            session.mail.acceptsRules(message)
        else { return nil }
        let subject = thread.subject(of: message)
        var draft = RuleDraft(
            address: message.address,
            subject: session.mail.suggestedPhrase(for: message, in: thread))
        if let kind = MailKind.recognize(address: message.address, subject: subject) { draft.scope = .kind(kind) }
        return draft
    }

    func saveRule(_ rule: MailRule, replacing original: MailRule? = nil, applying preview: RulePreview? = nil) throws {
        guard let database else { throw MailStoreError.database }
        guard rule.category.map(categoryNames.contains) ?? true, preview == nil || editor == nil else {
            throw MailStoreError.invalidChange
        }
        let change = try database.save(rule, replacing: original, applying: preview, in: space)
        session.cancelSearch()
        session.rules = [rule] + session.rules.filter { $0.id != rule.id }
        session.mail.apply(change)
        if inbox.selected == nil { session.zen = false }
        let count = change.changedConversations
        let result = count == 0 ? "" : count == 1 ? " 1 conversation updated." : " \(count) conversations updated."
        session.notice = MailNotice("Rule saved." + result, undoFiling: true)
    }

    func deleteRule(_ rule: MailRule) throws {
        guard let database else { throw MailStoreError.database }
        try database.delete(rule, in: space)
        session.rules.removeAll { $0.id == rule.id }
        guard session.mail.canUndoRule else { return }
        session.mail.discardFocusUndo()
        clearNotice()
    }

    func undoRule() throws {
        guard let database else { throw MailStoreError.database }
        var updated = session.mail
        guard updated.canUndoRule else { return }
        let change = try updated.undoRule(in: database)
        session.mail = updated
        if let change {
            session.rules = [change.previous].compactMap(\.self) + session.rules.filter { $0.id != change.saved.id }
        }
        session.notice = nil
    }

    static func describeRule(_ error: any Error) -> String {
        switch error {
        case MailRuleError.duplicate: "Another rule already covers this mail. Edit that rule instead."
        case MailRuleError.changed: "This rule changed since you opened it. Close it and try again."
        case MailRuleError.stalePreview: "Your rules changed since this preview. Check the matches and save again."
        case MailRuleError.damaged: "Some rules couldn’t be read. Earlier mail hasn’t changed."
        default: "Couldn’t save the rule. Try again."
        }
    }
}
