import Foundation
import Testing

@testable import MailCore

struct FocusCleanupTests {
    private typealias Make = RuleFixtures
    private let database: MailDatabase
    private let ids = ["d1", "d2", "d3", "d4", "d5"]

    init() throws { database = try MailDatabase() }

    private func digests() -> AccountMail {
        let now = Date.now.timeIntervalSince1970
        return Make.account(
            ids.enumerated().map { index, id in
                Make.email(id, "\(index + 2) new jobs for you", time: now - TimeInterval(index + 1) * 60)
            } + [
                Make.email("old", "9 new jobs for you", time: now - 31 * 24 * 60 * 60),
                Make.email("dm", "Mira sent you a message", time: now - 5),
            ])
    }

    private func skipDigests(in mail: AccountMail) throws -> [MailRule] {
        try database.save(
            mail.samples(among: []).map { FocusChoice($0, keep: $0.match != .kind(.linkedInJobs)) }, in: .work)
    }

    private func cleanup(_ mail: AccountMail, _ rules: [MailRule]) throws -> FocusCleanup {
        mail.focusCleanup(
            among: rules, for: Set(rules.map(\.id)), protecting: try database.awakenedThreads(in: .work))
    }

    private func reopened(_ mail: AccountMail) throws -> AccountMail {
        var copy = AccountMail(space: mail.space, threads: mail.cachedThreads, samplesAllowed: false)
        copy.apply(try database.placements(in: .work), rules: try database.rules(in: .work))
        copy.applyReminders(try database.reminders(in: .work))
        try copy.restoreFocus(from: database)
        try copy.restoreRules(from: database)
        return copy
    }

    @Test func approvedMailLeavesTogetherExceptionsStayAndUndoKeepsTheChoices() throws {
        var mail = digests()
        let rules = try skipDigests(in: mail)
        let batch = try cleanup(mail, rules)
        #expect(batch.items.map(\.id) == (try ids.map(mail.target)))
        #expect(try reopened(mail).inbox.threads.count == 7)
        let kept = try mail.target("d2")
        let change = try database.apply(batch, removing: Set(batch.items.map(\.id)).subtracting([kept]), in: .work)
        #expect(change.removed == 4 && change.skipped == 0)
        mail.apply(change)
        for current in [mail, try reopened(mail)] {
            #expect(try current.shows("d2") && current.shows("old") && current.shows("dm"))
            for id in ["d1", "d3", "d4", "d5"] { #expect(try !current.shows(id) && current.category(id) == nil) }
            #expect(try cleanup(current, rules).items.isEmpty)
        }
        let request = try #require(digests().suggestionRequest(for: kept, categories: []))
        let prediction = FocusPrediction(category: nil, importance: 0)
        #expect(mail.suggestion(for: kept, request: request, prediction: prediction, categories: []) == nil)
        #expect(mail.canUndoCleanup)
        #expect(try mail.undoRule(in: database) == nil)
        #expect(mail.inbox.threads.count == 7 && !mail.canUndoRule)
        #expect(try reopened(mail).inbox.threads.count == 7 && database.mailRules(in: .work).rules == rules)
        #expect(try database.recordKeys(in: .work, category: "rule-decision").isEmpty)
    }

    @Test func mailThatChangedAfterTheReviewOpenedStaysPut() throws {
        var mail = digests()
        let rules = try skipDigests(in: mail)
        let batch = try cleanup(mail, rules)
        var edited = mail
        let manual = try mail.target("d1")
        edited.correctFocus(thread: manual.thread, message: manual.message, include: false)
        edited.correctFocus(thread: manual.thread, message: manual.message, include: true)
        try edited.saveFocus(thread: manual.thread, to: database)
        let settled = try mail.target("d2").thread
        try database.file(settled, in: .work, destination: .settled, conversation: mail.thread(settled))
        let reminded = try #require(mail.thread(try mail.target("d3").thread))
        let reminder = Reminder(reminded, kind: .followUp, due: .distantPast)
        try database.save(reminder, in: .work)
        for ready in try database.wake(in: .work, now: .now) { try database.cancel(ready, in: .work) }
        let sorted = try mail.target("d4")
        let decision = RuleDecision.Focus(include: true, rule: UUID())
        try database.save(RuleDecision(thread: sorted.thread, messages: [sorted.message: decision]), in: .work)
        let change = try database.apply(batch, removing: Set(batch.items.map(\.id)), in: .work)
        #expect(change.removed == 1 && change.skipped == 4)
        mail.apply(change)
        let current = try reopened(mail)
        #expect(try current.shows("d1") && current.shows("d3") && current.shows("d4") && !current.shows("d5"))
    }

    @Test func confirmedExceptionsSurviveEvenWhenTheOnlyRemovalIsStale() throws {
        var mail = digests()
        let rules = try skipDigests(in: mail)
        let batch = try cleanup(mail, rules)
        let target = try mail.target("d1")
        let keep = try mail.target("d2")
        try database.file(target.thread, in: .work, destination: .settled, conversation: mail.thread(target.thread))
        let change = try database.apply(batch, removing: [target], in: .work)
        #expect(change.removed == 0 && change.skipped == 1 && change.hasChanges)
        mail.apply(change)
        #expect(mail.keptAllInReview)
        let restored = try reopened(mail)
        #expect(try restored.shows("d2") && cleanup(restored, rules).items.isEmpty)
        #expect(restored.suggestionRequest(for: keep, categories: []) == nil)
        #expect(try mail.undoRule(in: database) == nil)
        #expect(try cleanup(reopened(mail), rules).items.count == 4)
    }

    @Test func aChangedRuleBlockedSenderOrDamageStopsTheBatch() throws {
        let mail = digests()
        let batch = try cleanup(mail, try skipDigests(in: mail))
        let all = Set(batch.items.map(\.id))
        #expect(throws: MailRuleError.stalePreview) { try database.apply(batch, removing: all, in: .personal) }
        let explicit = try Make.sender(Make.jobs, include: true)
        _ = try database.save(explicit, in: .work)
        #expect(throws: MailRuleError.stalePreview) { try database.apply(batch, removing: all, in: .work) }
        try database.delete(explicit, in: .work)
        try database.update(SenderRule(address: Make.jobs, kind: .block), in: .work, enabled: true)
        #expect(try database.apply(batch, removing: all, in: .work).removed == 0)
        try database.put("damaged", in: .work, category: "mail-rule", key: UUID().uuidString)
        #expect(throws: MailRuleError.damaged) { try database.apply(batch, removing: all, in: .work) }
        #expect(try database.recordKeys(in: .work, category: "rule-decision").isEmpty)
    }

    @Test(arguments: [true, false])
    func aReminderProtectsItsMailEvenAfterItIsOpened(beforeReview: Bool) throws {
        var mail = digests()
        let rules = try skipDigests(in: mail)
        let thread = try #require(mail.thread(try mail.target("d1").thread))
        func remind() throws {
            try database.save(Reminder(thread, kind: .followUp, due: .distantPast), in: .work)
            mail.applyReminders(try database.wake(in: .work, now: .now))
            for reminder in try database.reminders(in: .work) { try database.cancel(reminder, in: .work) }
            mail.applyReminders([])
            try mail.restoreRules(from: database)
        }
        if beforeReview {
            try remind()
            #expect(try cleanup(mail, rules).items.count == 4)
        } else {
            let batch = try cleanup(mail, rules)
            mail.apply(try database.apply(batch, removing: Set(batch.items.map(\.id)), in: .work))
            #expect(try !mail.shows("d1"))
            try remind()
            _ = try mail.undoRule(in: database)
        }
        #expect(try mail.shows("d1") && reopened(mail).shows("d1"))
        #expect(try cleanup(mail, rules).items.contains { $0.id.thread == thread.id } == false)
    }

    @Test func aKeptKindCannotBeOverriddenByASuggestion() throws {
        var mail = digests()
        let target = try mail.target("d1")
        let request = try #require(mail.suggestionRequest(for: target, categories: ["Jobs"]))
        let prediction = FocusPrediction(category: "Jobs", importance: 0)
        let keep = try database.save(mail.samples(among: []).map { FocusChoice($0, keep: true) }, in: .work)
        mail.prefer(keep)
        let change = mail.suggestion(for: target, request: request, prediction: prediction, categories: ["Jobs"])
        #expect(change == MailSuggestion(category: "Jobs", removeFromFocus: false))
        #expect(mail.suggestionRequest(for: target, categories: []) == nil)
        #expect(mail.inbox.threads.count == 7)
    }
}
