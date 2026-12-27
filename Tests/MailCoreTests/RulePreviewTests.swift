import Foundation
import Testing

@testable import MailCore

struct RulePreviewTests {
    private typealias Make = RuleFixtures
    private let database: MailDatabase

    init() throws { database = try MailDatabase() }

    private func digests(_ count: Int = 4) -> [RemoteMessage] {
        (1...count).map { Make.email("d\($0)", "\($0 + 1) new jobs for you", time: TimeInterval($0)) }
    }

    private func reopened(_ mail: AccountMail) throws -> AccountMail {
        var copy = AccountMail(space: mail.space, threads: mail.cachedThreads, samplesAllowed: false)
        copy.apply(try database.placements(in: mail.space), rules: try database.rules(in: mail.space))
        copy.applyReminders(try database.reminders(in: mail.space))
        try copy.restoreFocus(from: database)
        try copy.restoreRules(from: database)
        return copy
    }

    @Test func applyingToExistingMailIsCountedPersistedAndUndoable() throws {
        var mail = Make.account(digests() + [Make.email("dm", "Mira sent you a message", time: 9)])
        let rule = try Make.digests()
        let preview = mail.preview(rule, among: [])
        #expect(preview.matches.count == 4 && preview.leavingFocus.count == 4 && preview.recategorized.count == 4)
        #expect(preview.enteringFocus.isEmpty && preview.changedConversations == 4)
        #expect(mail.inbox.threads.count == 5)
        let change = try database.save(rule, applying: preview, in: .work)
        mail.apply(change)
        #expect(change.changedConversations == 4 && mail.inbox.threads.count == 1 && mail.canUndoFocus)
        #expect(try reopened(mail).inbox.threads.count == 1)
        #expect(mail.preview(rule, among: [rule]).changedConversations == 0)
        #expect(try mail.undoRule(in: database)?.saved == rule)
        #expect(mail.inbox.threads.count == 5 && !mail.canUndoFocus)
        #expect(try reopened(mail).inbox.threads.count == 5 && database.mailRules(in: .work).rules.isEmpty)
        #expect(try database.recordKeys(in: .work, category: "rule-decision").isEmpty)
    }

    @Test func savingWithoutApplyingLeavesExistingMailAlone() throws {
        var mail = Make.account(digests())
        mail.apply(try database.save(Make.digests(), in: .work))
        #expect(mail.inbox.threads.count == 4)
        #expect(try reopened(mail).inbox.threads.count == 4)
    }

    @Test func previewsSkipManualSettledSnoozedAndBlockedMail() throws {
        var mail = Make.account(
            digests(3) + [Make.email("x", "Sale", from: Make.shop, time: 9), Make.email("y", "Sale", from: Make.shop)])
        let first = try mail.target("d1")
        mail.correctFocus(thread: first.thread, message: first.message, include: false)
        mail.correctFocus(thread: first.thread, message: first.message, include: true)
        mail.categorize(thread: first.thread, as: nil)
        let snoozed = try #require(mail.thread(try mail.target("d2").thread))
        mail.applyReminders([Reminder(snoozed, kind: .snooze, due: .distantFuture)])
        let settled = Placement(thread: try mail.target("d3").thread, destination: .inbox, owner: nil)
            .moved(to: .settled, conversation: mail.thread(try mail.target("d3").thread))
        mail.apply([settled], rules: [SenderRule(address: Make.shop, kind: .block)])
        let preview = mail.preview(try Make.digests(), among: [])
        #expect(preview.matches.count == 3 && preview.leavingFocus.isEmpty && preview.recategorized.count == 2)
        #expect(mail.preview(try Make.sender(include: true), among: []).changedConversations == 0)
    }

    @Test func aPreviewCannotBeSavedWithAnotherRuleRulesetOrSpace() throws {
        let mail = Make.account(digests())
        let rule = try Make.digests()
        let preview = mail.preview(rule, among: [])
        let other = try Make.sender(category: "Shopping", include: false)
        #expect(throws: MailRuleError.stalePreview) { try database.save(other, applying: preview, in: .work) }
        #expect(throws: MailRuleError.stalePreview) { try database.save(rule, applying: preview, in: .personal) }
        let narrower = try Make.subject(["new jobs"], from: Make.jobs, include: true)
        _ = try database.save(narrower, in: .work)
        #expect(throws: MailRuleError.stalePreview) { try database.save(rule, applying: preview, in: .work) }
        #expect(try database.mailRules(in: .work).rules == [narrower])
        #expect(try database.recordKeys(in: .work, category: "rule-decision").isEmpty)
        let current = mail.preview(rule, among: [narrower])
        #expect(current.leavingFocus.isEmpty && current.recategorized.count == 4)
        let change = try database.save(rule, applying: current, in: .work)
        #expect(change.changedConversations == 4)
        #expect(try reopened(mail).inbox.threads.count == 4)
    }

    @Test func aDamagedExceptionPreventsApplyingASkipToEarlierMail() throws {
        let mail = Make.account(digests())
        let skip = try Make.digests()
        let preview = mail.preview(skip, among: [])
        try database.put("damaged", in: .work, category: "mail-rule", key: UUID().uuidString)
        #expect(throws: MailRuleError.damaged) {
            try database.save(skip, applying: preview, in: .work)
        }
        #expect(try database.mailRules(in: .work).rules.isEmpty)
        #expect(try reopened(mail).inbox.threads.count == 4)
    }

    @Test func mailThatChangedSinceThePreviewIsSkippedAndLaterMailSurvivesUndo() throws {
        var mail = Make.account(digests())
        let rule = try Make.digests()
        let preview = mail.preview(rule, among: [])
        var edited = mail
        let corrected = try mail.target("d1")
        edited.categorize(thread: corrected.thread, as: "Reading")
        try edited.saveFocus(thread: corrected.thread, to: database)
        let sorted = try mail.target("d2")
        let earlier = RuleDecision(thread: sorted.thread, category: .init(name: "Travel", rule: UUID()))
        try database.save(earlier, in: .work)
        let reminded = try #require(mail.thread(try mail.target("d3").thread))
        try database.save(Reminder(reminded, kind: .followUp, due: .distantFuture), in: .work)
        let change = try database.save(rule, applying: preview, in: .work)
        #expect(change.changedConversations == 1)
        mail.apply(change)
        let last = try mail.target("d4").thread
        var arrival = try #require(try database.ruleDecision(for: last, in: .work))
        arrival.messages[77] = .init(include: false, rule: rule.id)
        try database.save(arrival, in: .work)
        _ = try mail.undoRule(in: database)
        #expect(try database.ruleDecision(for: last, in: .work)?.messages.keys.sorted() == [77])
        #expect(try database.ruleDecision(for: sorted.thread, in: .work) == earlier)
        #expect(try reopened(mail).category("d1") == "Reading")
    }

    @Test func editingAndApplyingReleasesMailTheRuleNoLongerCovers() throws {
        var mail = Make.account([
            Make.email("a", "Weekly digest", from: Make.shop, time: 1),
            Make.email("b", "Receipt", from: Make.shop, time: 2),
        ])
        let broad = try Make.sender(category: "Shopping", include: false)
        mail.apply(try database.save(broad, applying: mail.preview(broad, among: []), in: .work))
        #expect(mail.inbox.threads.isEmpty)
        let narrow = try #require(
            MailRule(id: broad.id, match: .subject(["digest"], from: Make.shop), category: "Reading", include: false))
        let preview = mail.preview(narrow, among: [broad])
        #expect(try preview.matches.count == 1 && preview.enteringFocus == [mail.target("b")])
        mail.apply(try database.save(narrow, replacing: broad, applying: preview, in: .work))
        #expect(try mail.shows("b") && mail.category("b") == nil)
        #expect(try !mail.shows("a") && mail.category("a") == "Reading")
        #expect(try mail.undoRule(in: database)?.previous == broad)
        #expect(mail.inbox.threads.isEmpty)
        #expect(try database.mailRules(in: .work).rules == [broad])
    }

    @Test(arguments: [Reminder.Kind.followUp, .snooze])
    func dueRemindersBringSortedMailBackWithoutOverridingPeople(kind: Reminder.Kind) throws {
        var mail = Make.account(digests())
        let rule = try Make.digests()
        mail.apply(try database.save(rule, applying: mail.preview(rule, among: []), in: .work))
        let now = Date.now
        let manual = try mail.target("d2")
        mail.correctFocus(thread: manual.thread, message: manual.message, include: false)
        mail.correctFocus(thread: manual.thread, message: manual.message, include: true)
        mail.correctFocus(thread: manual.thread, message: manual.message, include: false)
        try mail.saveFocus(thread: manual.thread, to: database)
        let settled = try mail.target("d3").thread
        try database.file(settled, in: .work, destination: .settled, conversation: mail.thread(settled))
        for id in ["d1", "d2", "d3", "d4"] {
            let thread = try #require(mail.thread(try mail.target(id).thread))
            try database.save(Reminder(thread, kind: kind, due: now), in: .work)
        }
        let pending = try #require(mail.thread(try mail.target("d4").thread))
        try database.save(Reminder(pending, kind: .snooze, due: .distantFuture), in: .work)
        #expect(try reopened(mail).inbox.threads.isEmpty)
        let reminders = try database.wake(in: .work, now: now)
        let ready = reminders.contains(where: \.ready)
        #expect(ready)
        var restored = try reopened(mail)
        #expect(restored.inbox.threads.map(\.id) == [try mail.target("d1").thread])
        #expect(try restored.category("d1") == "Jobs")
        for reminder in reminders { try database.cancel(reminder, in: .work) }
        restored = try reopened(mail)
        #expect(try restored.shows("d1") && !restored.shows("d2") && !restored.shows("d3"))
        try database.update(SenderRule(address: Make.jobs, kind: .block), in: .work, enabled: true)
        #expect(try !reopened(mail).shows("d1"))
    }

    @Test func keepingMailAlreadyInFocusIsRecordedButNotCountedAsAChange() throws {
        var mail = Make.account([
            Make.email("a", "Order", from: Make.shop, time: 1), Make.email("b", "Refund", from: Make.shop, time: 2),
        ])
        let hide = try Make.subject(["refund"], include: false)
        mail.apply(try database.save(hide, applying: mail.preview(hide, among: []), in: .work))
        let keep = try Make.sender(include: true)
        let quiet = mail.preview(keep, among: [hide])
        #expect(quiet.matches.count == 2 && quiet.changedConversations == 0)
        #expect(quiet.affectedConversations == 1)
        #expect(try quiet.unchangedVisibility == [mail.target("a"): true])
        let change = try database.save(keep, applying: quiet, in: .work)
        #expect(change.changedConversations == 0)
        mail.apply(change)
        let kept = try mail.target("a").thread
        #expect(try database.ruleDecision(for: kept, in: .work)?.messages.values.map(\.include) == [true])
        #expect(try mail.shows("a") && !mail.shows("b"))
        _ = try mail.undoRule(in: database)
        #expect(try database.ruleDecision(for: kept, in: .work) == nil)
    }

    @Test(arguments: [true, false])
    func undoAfterAReminderFiresCannotReapplyThePreviousExclusion(opened: Bool) throws {
        var mail = Make.account(digests(2))
        let hide = try Make.digests()
        mail.apply(try database.save(hide, applying: mail.preview(hide, among: []), in: .work))
        let keep = try #require(MailRule(id: hide.id, match: hide.match, category: "Jobs", include: true))
        let preview = mail.preview(keep, among: [hide])
        mail.apply(try database.save(keep, replacing: hide, applying: preview, in: .work))
        let first = try #require(mail.thread(try mail.target("d1").thread))
        try database.save(Reminder(first, kind: .followUp, due: .distantPast), in: .work)
        let reminders = try database.wake(in: .work, now: .now)
        mail.applyReminders(reminders)
        try mail.restoreRules(from: database)
        if opened {
            for reminder in reminders { try database.cancel(reminder, in: .work) }
            mail.applyReminders(try database.reminders(in: .work))
        }
        _ = try mail.undoRule(in: database)
        for result in [mail, try reopened(mail)] {
            #expect(try result.shows("d1") && !result.shows("d2"))
        }
        #expect(try database.mailRules(in: .work).rules == [hide])
    }

    @Test func jevSeesOnlyFieldsThatNoRuleResolved() throws {
        let page = [Make.email("a", "Order", from: Make.shop, time: 1)]
        let prediction = FocusPrediction(category: "Travel", importance: 0.1)
        func check(_ category: String?, _ include: Bool?) throws -> (FocusRequest?, MailSuggestion?) {
            let store = try MailDatabase()
            var mail = Make.account(page)
            let target = try mail.target("a")
            let before = try #require(mail.suggestionRequest(for: target, categories: ["Travel"]))
            let rule = try Make.sender(category: category, include: include)
            mail.apply(try store.save(rule, applying: mail.preview(rule, among: []), in: .work))
            return (
                mail.suggestionRequest(for: target, categories: ["Travel"]),
                mail.suggestion(for: target, request: before, prediction: prediction, categories: ["Travel"])
            )
        }
        let both = try check("Shopping", false)
        #expect(both.0 == nil && both.1 == nil)
        let category = try check("Shopping", nil)
        #expect(category.0?.categories.isEmpty == true)
        #expect(category.1 == MailSuggestion(category: nil, removeFromFocus: true))
        let kept = try check("Shopping", true)
        #expect(kept.0 == nil && kept.1 == nil)
        let focus = try check(nil, false)
        #expect(focus.0?.categories == ["Travel"])
        #expect(focus.1 == MailSuggestion(category: "Travel", removeFromFocus: false))
    }

    @Test func previewingRepeatedDigestsKeepsTheEditorResponsive() throws {
        let messages = (1...200).map { index in
            Make.email("\(index)", "\(index) new jobs for you", time: TimeInterval(index))
        }
        let mail = Make.account(messages)
        let rule = try Make.digests()
        let elapsed = ContinuousClock().measure {
            #expect(mail.preview(rule, among: []).leavingFocus.count == messages.count)
        }
        #expect(elapsed < .seconds(1))
    }

    @Test func largeMailboxesPreviewQuickly() throws {
        let messages = (0..<2_000).map { index in
            Make.email(
                "\(index)", "\(index) new jobs for you", from: "s\(index % 400)@example.org", time: TimeInterval(index))
        }
        let mail = Make.account(messages)
        let rules = try (0..<200).map { try Make.subject(["new jobs"], from: "s\($0)@example.org", include: false) }
        let rule = try Make.sender("s300@example.org", category: "Jobs", include: false)
        let elapsed = ContinuousClock().measure {
            #expect(mail.preview(rule, among: rules).changedConversations == 5)
        }
        #expect(elapsed < .seconds(1))
    }
}
