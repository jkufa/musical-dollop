import Foundation
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct RuleWorkflowTests {
    private let first = RuleTrial.first
    private let next = RuleTrial.next
    private let message = "Mira sent you a message"
    private let application = "Your application was viewed by Pine Studio"

    @Test func aDigestRuleSortsTheNextDigestOnlyInItsAccountAndSurvivesRelaunch() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            await trial.receive("Hello", from: "alex@example.org")
            #expect(try workspace.inFocus(first) && workspace.session.rules.isEmpty)
            try workspace.saveRule(workspace.preset(.linkedInJobs))
            #expect(try workspace.inFocus(first) && workspace.category(first) == nil)
            for subject in [next, message, application] { await trial.receive(subject) }
            await trial.otherInbox.add(next)
            await trial.refresh(trial.other)
            for current in [workspace, try await trial.relaunch()] {
                #expect(try !current.inFocus(next) && current.category(next) == "Jobs")
                #expect(try current.inFocus(first))
                for subject in [message, application] {
                    #expect(try current.inFocus(subject) && current.category(subject) == nil)
                }
                #expect(!current.inbox.threads.contains { $0.subject == next })
                #expect(current.session.rules.count == 1)
                current.choose(.allMail)
                #expect(current.inbox.threads.contains { $0.subject == next })
            }
            #expect(try trial.other.inFocus(next) && trial.other.category(next) == nil)
            #expect(trial.other.session.rules.isEmpty)
        }
    }

    @Test func thePreviewedEmailPrefillsANarrowRuleWithNothingChosen() async throws {
        try await RuleTrial.run([RuleTrial.first, "Weekly notes 12", "Weekly notes 13", "Mira sent you a message"]) {
            trial in
            let workspace = trial.workspace
            workspace.select(try workspace.thread(first).id)
            #expect(workspace.ruleActionTitle == "Create Rule…")
            workspace.run(.rule)
            var draft = try #require(workspace.ruleDraft)
            #expect(draft.scope == .kind(.linkedInJobs) && draft.include == nil && draft.category == nil)
            #expect(draft.rule == nil && draft.missing != nil && draft.original == nil)
            draft.scope = .subject
            #expect(draft.address == RuleTrial.jobs && draft.subjects == ["new jobs matching your profile"])
            draft.include = false
            #expect(draft.rule != nil)
            draft.subjects = ["  "]
            #expect(draft.rule == nil && draft.missing != nil)
            workspace.ruleDraft = nil

            workspace.openRule(try workspace.offer(message))
            #expect(workspace.ruleDraft?.scope == .kind(.linkedInMessages))
            workspace.ruleDraft = nil
            workspace.openRule(try workspace.offer("Weekly notes 13"))
            #expect(workspace.ruleDraft?.scope == .subject && workspace.ruleDraft?.subjects == ["Weekly notes"])
        }
    }

    @Test func correctionsOfferAPrefilledRuleAndMatchedMailOffersAnEdit() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            workspace.select(try workspace.thread(first).id)
            workspace.toggleFocus()
            let removed = try #require(workspace.session.notice?.rule)
            #expect(removed.include == false && workspace.ruleTitle(for: removed) == "Create Rule…")
            workspace.openRule(removed)
            #expect(workspace.ruleDraft?.include == false && workspace.ruleDraft?.category == nil)
            workspace.ruleDraft = nil
            workspace.categorize(thread: removed.target.thread, as: "Jobs")
            let moved = try #require(workspace.session.notice?.rule)
            #expect(moved.category == "Jobs" && moved.include == nil)
            let rule = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(rule)
            #expect(workspace.ruleTitle(for: moved) == "Edit Rule…")
            workspace.openRule(moved)
            let draft = try #require(workspace.ruleDraft)
            #expect(draft.original == rule && draft.include == false && draft.category == "Jobs")
        }
    }

    @Test func correctionsEditTheWinningRuleForJustThatField() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let topic = try #require(
                MailRule(match: .subject(["new jobs"], from: RuleTrial.jobs), category: "Jobs"))
            let skip = try #require(MailRule(match: .sender(RuleTrial.jobs), include: false))
            try workspace.saveRule(topic)
            try workspace.saveRule(skip)
            await trial.receive(next)
            workspace.choose(.allMail)
            workspace.select(try workspace.thread(next).id)
            #expect(try !workspace.inFocus(next) && workspace.category(next) == "Jobs")
            workspace.toggleFocus()
            let correction = try #require(workspace.session.notice?.rule)
            #expect(workspace.matchingRules(for: correction.target) == [topic, skip])
            workspace.openRule(correction)
            #expect(workspace.ruleDraft?.original == skip && workspace.ruleDraft?.include == true)
            workspace.ruleDraft = nil
            workspace.categorize(thread: correction.target.thread, as: "Reading")
            workspace.openRule(try #require(workspace.session.notice?.rule))
            #expect(workspace.ruleDraft?.original == topic && workspace.ruleDraft?.category == "Reading")
            workspace.ruleDraft = nil
            workspace.categorize(thread: correction.target.thread, as: nil)
            workspace.openRule(try #require(workspace.session.notice?.rule))
            #expect(workspace.ruleDraft?.original == topic && workspace.ruleDraft?.category == nil)
            #expect(workspace.session.rules == [skip, topic])
        }
    }

    @Test func narrowingReportsBothNewAndReleasedCategories() async throws {
        try await RuleTrial.run(["Weekly digest", "Receipt"]) { trial in
            let workspace = trial.workspace
            let wide = try #require(MailRule(match: .sender(RuleTrial.jobs), category: "Shopping", include: false))
            try workspace.saveRule(wide, applying: workspace.session.mail.preview(wide, among: []))
            let narrow = try #require(
                MailRule(
                    id: wide.id, match: .subject(["digest"], from: RuleTrial.jobs), category: "Reading",
                    include: false))
            let preview = workspace.session.mail.preview(narrow, among: [wide])
            let impact = RuleImpact(preview, mail: workspace.session.mail, draft: RuleDraft(editing: narrow))
            #expect(impact.summary.contains("1 conversation moves to Reading"))
            #expect(impact.summary.contains("1 conversation moves to Uncategorized"))
            let receipt = try #require(impact.samples.first { $0.subject == "Receipt" })
            #expect(!receipt.matched && receipt.effect?.contains("Returns to Focus") == true)
            try workspace.saveRule(narrow, replacing: wide, applying: preview)
            #expect(try workspace.category("Receipt") == nil && workspace.inFocus("Receipt"))
            #expect(try workspace.category("Weekly digest") == "Reading" && !workspace.inFocus("Weekly digest"))
        }
    }

    @Test func losingAnExceptionShowsTheFallbackExclusionEvenForADifferentSender() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let skip = try #require(MailRule(match: .sender(RuleTrial.jobs), include: false))
            try workspace.saveRule(skip)
            let keep = try #require(MailRule(match: .subject(["new jobs"], from: RuleTrial.jobs), include: true))
            try workspace.saveRule(keep, applying: workspace.session.mail.preview(keep, among: [skip]))
            let edited = try #require(
                MailRule(id: keep.id, match: .subject(["new jobs"], from: "other@example.org"), include: true))
            let preview = workspace.session.mail.preview(edited, among: workspace.session.rules)
            let impact = RuleImpact(preview, mail: workspace.session.mail, draft: RuleDraft(editing: edited))
            #expect(impact.summary == "1 email leaves Focus")
            #expect(impact.samples.first?.effect == "Previously matched · Leaves Focus")
            try workspace.saveRule(edited, replacing: keep, applying: preview)
            #expect(try !workspace.inFocus(first))
        }
    }

    @Test func applyingToExistingMailIsOneUndoableStep() async throws {
        try await RuleTrial.run([RuleTrial.first, RuleTrial.next, "Mira sent you a message"]) { trial in
            let workspace = trial.workspace
            let rule = try workspace.preset(.linkedInJobs)
            let preview = workspace.session.mail.preview(rule, among: [])
            #expect(preview.leavingFocus.count == 2)
            try workspace.saveRule(rule, applying: preview)
            #expect(workspace.inbox.threads.map(\.subject) == [message])
            #expect(workspace.session.notice?.text == "Rule saved. 2 conversations updated.")
            #expect(workspace.enabled(.undo))
            workspace.run(.undo)
            #expect(workspace.inbox.threads.count == 3 && workspace.session.rules.isEmpty)
            #expect(try await trial.relaunch().session.rules.isEmpty)
            try workspace.saveRule(rule)
            workspace.run(.undo)
            #expect(workspace.session.rules.isEmpty)
        }
    }

    @Test func undoAfterACorrectionLeavesTheRuleInPlace() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let rule = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(rule)
            workspace.select(try workspace.thread(first).id)
            workspace.toggleFocus()
            workspace.run(.undo)
            #expect(try workspace.inFocus(first) && workspace.session.rules == [rule])
            workspace.run(.undo)
            #expect(workspace.session.rules == [rule])
        }
    }

    @Test func aDigestThatArrivesWhileARuleIsBeingEditedUsesTheSavedRule() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let rule = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(rule)
            workspace.openRule(try workspace.offer(first))
            var draft = try #require(workspace.ruleDraft)
            draft.category = "Reading"
            let edited = try #require(draft.rule)
            let stale = workspace.session.mail.preview(edited, among: workspace.session.rules)
            await trial.receive(next)
            #expect(try workspace.category(next) == "Jobs" && workspace.ruleDraft?.id == rule.id)
            try workspace.saveRule(edited, replacing: draft.original, applying: stale)
            #expect(try workspace.category(first) == "Reading" && workspace.category(next) == "Jobs")
            let current = workspace.session.mail.preview(edited, among: workspace.session.rules)
            #expect(current.changedConversations == 1)
            #expect(throws: MailRuleError.changed) { try workspace.saveRule(rule, replacing: rule) }
            await trial.receive("3 new jobs for you")
            #expect(try workspace.category("3 new jobs for you") == "Reading")
            try workspace.deleteRule(edited)
            await trial.receive("4 new jobs for you")
            #expect(try workspace.inFocus("4 new jobs for you") && workspace.category(next) == "Jobs")
        }
    }

    @Test func mailHeldBackWhileComposingIsAlreadySortedWhenItAppears() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let rule = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(rule)
            workspace.run(.reply)
            workspace.openRule(try workspace.offer(first))
            #expect(workspace.ruleDraft == nil)
            await trial.receive(next)
            #expect(!workspace.session.mail.cachedThreads.contains { $0.subject == next })
            let preview = workspace.session.mail.preview(rule, among: [])
            #expect(throws: (any Error).self) {
                try workspace.saveRule(rule, replacing: rule, applying: preview)
            }
            workspace.run(.fold)
            workspace.process(now: .now)
            #expect(try !workspace.inFocus(next) && workspace.category(next) == "Jobs")
            #expect(!workspace.inbox.threads.contains { $0.subject == next })
        }
    }

    @Test func dueRemindersBringASortedDigestBackInTheRunningApp() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            try workspace.saveRule(workspace.preset(.linkedInJobs))
            await trial.receive(next)
            workspace.choose(.allMail)
            workspace.select(try workspace.thread(next).id)
            workspace.run(.followUp)
            workspace.run(.tomorrow)
            #expect(try workspace.session.reminders.count == 1 && !workspace.inFocus(next))
            workspace.process(now: .distantFuture)
            #expect(try workspace.inFocus(next) && workspace.category(next) == "Jobs")
            #expect(try await trial.relaunch().inFocus(next))
        }
    }

    @Test func openingAReadyReminderProtectsItWhenUndoingAnEarlierRuleEdit() async throws {
        try await RuleTrial.run([first, next]) { trial in
            let workspace = trial.workspace
            let skip = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(skip, applying: workspace.session.mail.preview(skip, among: []))
            let keep = try #require(MailRule(id: skip.id, match: skip.match, category: "Jobs", include: true))
            try workspace.saveRule(keep, replacing: skip, applying: workspace.session.mail.preview(keep, among: [skip]))
            let reminder = Reminder(try workspace.thread(first), kind: .followUp, due: .distantPast)
            workspace.updateReminder(reminder)
            workspace.process(now: .now)
            let ready = try #require(workspace.session.reminders.first)
            try #require(ready.ready)
            workspace.openReminder(ready)
            try #require(workspace.session.reminders.isEmpty)
            workspace.run(.undo)
            for account in [workspace, try await trial.relaunch()] {
                #expect(try account.inFocus(first))
                #expect(try !account.inFocus(next))
                #expect(account.session.rules == [skip])
            }
        }
    }

    @Test func jevNeverReceivesResolvedMailAndLateAnswersCannotOverrideARule() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            let settings = try #require(workspace.jevSettings)
            try workspace.saveRule(workspace.preset(.linkedInJobs))
            try await settings.enable(key: UUID().uuidString)
            await trial.classifier.pause()
            await trial.receive(next)
            await trial.receive("Order shipped", from: "updates@shop.example")
            try await trial.wait { await !trial.classifier.requests.isEmpty }
            let requests = await trial.classifier.requests
            #expect(requests.map(\.message.subject) == ["Order shipped"])
            let rule = try #require(
                MailRule(match: .sender("updates@shop.example"), category: "Travel", include: true))
            let preview = workspace.session.mail.preview(rule, among: workspace.session.rules)
            try workspace.saveRule(rule, applying: preview)
            await trial.classifier.resume()
            let target = try workspace.offer("Order shipped").target
            try await trial.wait { workspace.jevState(for: target) != .requesting }
            let thread = try workspace.thread("Order shipped")
            #expect(!workspace.hasJevSuggestion(in: thread))
            #expect(try workspace.category("Order shipped") == "Travel" && workspace.inFocus("Order shipped"))
        }
    }

    @Test func aDamagedRuleIsReportedAndLeavesMailInFocus() async throws {
        try await RuleTrial.run { trial in
            let database = try #require(trial.workspace.database)
            try database.put("damaged", in: .personal, category: "mail-rule", key: UUID().uuidString)
            await trial.receive(next)
            #expect(try trial.workspace.inFocus(next))
            let reopened = try await trial.relaunch()
            #expect(try reopened.inFocus(next) && reopened.storageWarning?.contains("saved rule") == true)
        }
    }
}
