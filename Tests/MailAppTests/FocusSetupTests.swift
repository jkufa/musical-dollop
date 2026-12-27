import Foundation
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct FocusSetupTests {
    private let message = "Mira sent you a message"
    private let shipped = "Your order has shipped"
    private let shop = "updates@shop.example"

    private func begin(_ trial: RuleTrial, skipping kinds: Set<MailRule.Match> = [.kind(.linkedInJobs)]) throws
        -> FocusSetup
    {
        trial.center.openFocusSetup()
        let setup = try #require(trial.center.focusSetup)
        for account in setup.accounts { account.skipped.formUnion(account.samples.map(\.id).filter(kinds.contains)) }
        return setup
    }

    private func account(_ setup: FocusSetup, _ workspace: Workspace) throws -> FocusSetup.Account {
        try #require(setup.accounts.first { $0.workspace === workspace })
    }

    @Test(arguments: MailSpace.allCases)
    func upgradedAccountsGetOneOfferAndSkippingChangesNothing(active: MailSpace) async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            trial.center.switchAccount(to: active)
            for current in [trial.workspace, try await trial.relaunch()] {
                #expect(current.offersFocusSetup && current.session.rules.isEmpty && current.inbox.threads.count == 2)
            }
            let setup = try begin(trial, skipping: [])
            #expect(trial.center.presented && !setup.revisiting && setup.accounts.first?.id == active)
            #expect(Set(setup.accounts.map(\.id)) == [.work, .personal])
            #expect(setup.accounts.allSatisfy { $0.included && $0.skipped.isEmpty && $0.samples.count == 2 })
            try account(setup, trial.workspace).skipped = [.kind(.linkedInJobs)]
            setup.skip()
            trial.center.closeFocusSetup()
            #expect(!trial.center.presented && trial.center.focusSetup == nil)
            for current in [trial.workspace, trial.other, try await trial.relaunch()] {
                #expect(!current.offersFocusSetup && current.session.rules.isEmpty)
                #expect(current.inbox.threads.count == 2)
            }
            await trial.receive(RuleTrial.next)
            #expect(try trial.workspace.inFocus(RuleTrial.next))
        }
    }

    @Test func choicesSortOnlyNewMailInTheirOwnAccountAndSurviveRelaunch() async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            let workspace = trial.workspace
            await trial.receive(shipped, from: shop)
            let setup = try begin(trial, skipping: [])
            let choices = try account(setup, workspace)
            choices.skipped = Set(choices.samples.map(\.id).filter { $0 != .kind(.linkedInMessages) })
            try account(setup, trial.other).included = false
            #expect(!setup.save())
            #expect(setup.step == .reviewing && setup.reviewing.map(\.id) == [.personal] && setup.removalCount == 2)
            #expect(workspace.inbox.threads.count == 3)
            trial.center.closeFocusSetup()

            for subject in [RuleTrial.next, "Your application was viewed by Pine Studio", "Omar sent you a message"] {
                await trial.receive(subject)
            }
            for subject in [shipped, "Re: " + shipped, "Your order was cancelled"] {
                await trial.receive(subject, from: shop)
            }
            await trial.otherInbox.add(RuleTrial.next)
            await trial.refresh(trial.other)
            for current in [workspace, try await trial.relaunch()] {
                #expect(try !current.inFocus(RuleTrial.next) && current.category(RuleTrial.next) == nil)
                let orders = current.session.mail.cachedThreads.filter { $0.subject == shipped }
                #expect(
                    orders.map { current.session.mail.isInFocus(thread: $0.id, message: $0.latest.id) } == [
                        false, true,
                    ])
                for subject in [
                    RuleTrial.first, message, "Omar sent you a message", "Re: " + shipped, "Your order was cancelled",
                    "Your application was viewed by Pine Studio",
                ] {
                    #expect(try current.inFocus(subject), "\(subject)")
                }
                #expect(current.session.rules.count == 3 && !current.offersFocusSetup)
            }
            #expect(try trial.other.inFocus(RuleTrial.next))
            #expect(trial.other.session.rules.isEmpty && !trial.other.offersFocusSetup)
            #expect(await trial.classifier.requests.isEmpty)
            #expect(workspace.jevSettings?.enabledSince == nil && workspace.jevSettings?.mayHoldKey == false)
        }
    }

    @Test func anOptedOutAccountStaysUncheckedUntilExplicitlyIncludedAgain() async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            let setup = try begin(trial, skipping: [])
            try account(setup, trial.workspace).included = false
            #expect(setup.save())
            trial.center.closeFocusSetup()
            let personal = try await trial.relaunch()
            let revisit = FocusSetup([personal, trial.other], returnsToAccounts: true)
            #expect(try !account(revisit, personal).included)
            #expect(try account(revisit, trial.other).included)
            #expect(revisit.save() && personal.session.rules.isEmpty)

            let alone = FocusSetup([personal], returnsToAccounts: true)
            try account(alone, personal).included = true
            alone.skip()
            let reopened = try await trial.relaunch()
            let again = FocusSetup([reopened], returnsToAccounts: true)
            #expect(try !account(again, reopened).included)
            try account(again, reopened).included = true
            #expect(again.save())
            let saved = try await trial.relaunch()
            #expect(saved.session.includedInFocusSetup == true && saved.session.rules.count == 2)
        }
    }

    @Test func revisitingShowsAndUpdatesTheSameChoices() async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            let workspace = trial.workspace
            #expect(try !begin(trial).save())
            trial.center.closeFocusSetup()
            await trial.receive(RuleTrial.next)
            let saved = workspace.session.rules
            let again = try begin(trial, skipping: [])
            let choices = try account(again, workspace)
            #expect(again.revisiting && choices.skipped == [.kind(.linkedInJobs)])
            again.skip()
            #expect(workspace.session.rules == saved)
            #expect(try !begin(trial, skipping: []).save())
            #expect(workspace.session.rules == saved)
            for account in again.accounts { account.skipped = [] }
            #expect(again.save())
            #expect(Set(workspace.session.rules.map(\.id)) == Set(saved.map(\.id)))
            #expect(workspace.session.rules.allSatisfy { $0.include == true && $0.category == nil })
            await trial.receive("18 new jobs for you")
            #expect(try workspace.inFocus("18 new jobs for you") && !workspace.inFocus(RuleTrial.next))
        }
    }

    @Test func explicitRulesAndHandPickedMailOutrankChoices() async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            let workspace = trial.workspace
            let manual = try workspace.offer(RuleTrial.first).target
            for _ in 1...2 { workspace.correctFocus(thread: manual.thread, message: manual.message) }
            await trial.receive(RuleTrial.next)
            #expect(try !begin(trial).save())
            let personal = try account(try #require(trial.center.focusSetup), workspace)
            let next = try workspace.thread(RuleTrial.next)
            #expect(personal.cleanup?.items.map(\.id.thread) == [next.id])
            trial.center.closeFocusSetup()

            let keep = try #require(MailRule(match: .sender(RuleTrial.jobs), include: true))
            try workspace.saveRule(keep)
            await trial.receive("18 new jobs for you")
            #expect(try workspace.inFocus("18 new jobs for you"))
            try workspace.deleteRule(keep)
            let preset = try workspace.preset(.linkedInJobs)
            try workspace.saveRule(preset)
            await trial.receive("19 new jobs for you")
            #expect(
                try !workspace.inFocus("19 new jobs for you") && workspace.category("19 new jobs for you") == "Jobs")
            #expect(workspace.session.rules.contains(preset) && workspace.session.rules.count == 3)
            let jobs = try begin(trial, skipping: []).accounts.flatMap(\.samples).filter { sample in
                sample.match == .kind(.linkedInJobs)
            }
            #expect(jobs.count == 1)
        }
    }

    @Test func editingAChoiceInRulesTurnsItIntoARuleAndItCanBeRemoved() async throws {
        try await RuleTrial.run([shipped]) { trial in
            let workspace = trial.workspace
            #expect(try !begin(trial, skipping: [.exactSubject(shipped, from: RuleTrial.jobs)]).save())
            trial.center.closeFocusSetup()
            let choice = try #require(workspace.session.rules.first)
            #expect(choice.isPreference && choice.title.contains(shipped) && choice.source == RuleTrial.jobs)
            workspace.openRule(try workspace.offer(shipped))
            var draft = try #require(workspace.ruleDraft)
            #expect(draft.original == choice && draft.scope == .exactSubject && draft.include == false)
            draft.category = "Shopping"
            let rule = try #require(draft.rule)
            #expect(rule.match == choice.match && !rule.isPreference)
            try workspace.saveRule(rule, replacing: choice)
            workspace.ruleDraft = nil
            #expect(workspace.session.rules == [rule])
            try workspace.undoRule()
            #expect(workspace.session.rules == [choice])
            try workspace.deleteRule(choice)
            await trial.receive(shipped)
            #expect(workspace.session.rules.isEmpty && workspace.inbox.threads.count == 2)
        }
    }

    @Test func savingANewChoiceInvalidatesOnlyAnUndoThatWouldDuplicateIt() async throws {
        try await RuleTrial.run([shipped]) { trial in
            let workspace = trial.workspace
            let setup = try begin(trial, skipping: [.exactSubject(shipped, from: RuleTrial.jobs)])
            #expect(!setup.save())
            trial.center.closeFocusSetup()
            let choice = try #require(workspace.session.rules.first)
            let rule = try #require(
                MailRule(id: choice.id, match: .exactSubject("Other update", from: RuleTrial.jobs), include: true))
            try workspace.saveRule(rule, replacing: choice)
            #expect(workspace.session.mail.canUndoRule)
            let otherRule = try trial.other.preset(.linkedInJobs)
            try trial.other.saveRule(otherRule)
            let again = try begin(trial, skipping: [])
            try account(again, trial.other).included = false
            #expect(again.save())
            trial.center.closeFocusSetup()
            #expect(!workspace.session.mail.canUndoRule && trial.other.session.mail.canUndoRule)
            workspace.run(.undo)
            let saved = try await trial.relaunch()
            let choices = saved.session.rules.filter(\.isPreference)
            #expect(choices.count == 1 && choices.first?.include == true && saved.session.rules.contains(rule))
            #expect(FocusSetup([saved], returnsToAccounts: false).save())
        }
    }

    @Test func aRoutineApplicationChoiceProtectsQuotedRequestsInHistoryAndOnArrival() async throws {
        let routine = "Your application was viewed by Pine"
        let offer = #"Your application to Pine: "Job offer enclosed""#
        let request = #"Your application to Pine: "Can you schedule a call?""#
        try await RuleTrial.run([routine, offer, request]) { trial in
            let setup = try begin(trial, skipping: [.kind(.linkedInApplications)])
            let personal = try account(setup, trial.workspace)
            #expect(personal.samples.map(\.subject) == [routine])
            #expect(!setup.save() && personal.cleanup?.items.map(\.subject) == [routine])
            #expect(setup.removeSelected())
            trial.center.closeFocusSetup()
            let next = "Your application was viewed by Oak"
            let newOffer = offer.replacingOccurrences(of: "Pine", with: "Oak")
            let newRequest = request.replacingOccurrences(of: "Pine", with: "Oak")
            for subject in [next, newOffer, newRequest] { await trial.receive(subject) }
            for current in [trial.workspace, try await trial.relaunch()] {
                #expect(try !current.inFocus(next) && !current.inFocus(routine))
                for subject in [offer, request, newOffer, newRequest] { #expect(try current.inFocus(subject)) }
            }
        }
    }

    @Test func keepingAllInOneAccountIsHonoredWhenRemovingInAnother() async throws {
        try await RuleTrial.run { trial in
            let setup = try begin(trial)
            let personal = try account(setup, trial.workspace)
            #expect(!setup.save() && setup.removalCount == 2)
            let target = try trial.workspace.offer(RuleTrial.first).target
            personal.kept = [target]
            #expect(setup.removalCount == 1 && setup.removeSelected())
            trial.center.closeFocusSetup()
            #expect(try !trial.other.inFocus(RuleTrial.first))
            for current in [trial.workspace, try await trial.relaunch()] {
                #expect(try current.inFocus(RuleTrial.first))
                #expect(current.session.mail.suggestionRequest(for: target, categories: []) == nil)
                #expect(FocusSetup([current], returnsToAccounts: true).save())
            }
            #expect(trial.workspace.session.mail.keptAllInReview)
            trial.workspace.run(.undo)
            let again = try begin(trial)
            #expect(!again.save() && again.reviewing.map(\.id) == [.personal])
            #expect(try !trial.other.inFocus(RuleTrial.first))
        }
    }

    @Test func approvedCleanupLeavesLaterArrivalsAndExceptionsAloneAndUndoesInOneStep() async throws {
        try await RuleTrial.run([RuleTrial.first, RuleTrial.next, "18 new jobs for you", message]) { trial in
            let workspace = trial.workspace
            let setup = try begin(trial)
            #expect(!setup.save() && setup.removalCount == 6 && workspace.inbox.threads.count == 4)
            let review = try account(setup, workspace)
            let items = try #require(review.cleanup?.items)
            #expect(items.count == 3 && review.groups.count == 1)
            review.kept = [try workspace.offer(RuleTrial.next).target]
            await trial.receive("Omar sent you a message")
            await trial.receive("20 new jobs for you")
            #expect(review.cleanup?.items.map(\.id) == items.map(\.id) && setup.removalCount == 5)
            #expect(setup.removeSelected())
            trial.center.closeFocusSetup()
            let visible = Set([RuleTrial.next, message, "Omar sent you a message"])
            for current in [workspace, try await trial.relaunch()] {
                #expect(Set(current.inbox.threads.map(\.subject)) == visible)
            }
            #expect(workspace.session.notice?.text == "2 emails removed from Focus.")
            let rules = workspace.session.rules
            trial.center.switchAccount(to: .personal)
            workspace.run(.undo)
            #expect(workspace.inbox.threads.count == 5 && workspace.session.rules == rules)
            #expect(try !workspace.inFocus("20 new jobs for you"))
            #expect(try trial.other.inFocus(message) && !trial.other.inFocus(RuleTrial.first))
            #expect(try await trial.relaunch().inbox.threads.count == 5)
        }
    }

    @Test func aRuleChangedDuringReviewNeedsAnotherLookAndNeverAddsMail() async throws {
        try await RuleTrial.run([RuleTrial.first, RuleTrial.next]) { trial in
            let workspace = trial.workspace
            let setup = try begin(trial)
            try account(setup, trial.other).included = false
            #expect(!setup.save())
            let review = try account(setup, workspace)
            let kept = try workspace.offer(RuleTrial.next).target
            review.kept = [kept]
            await trial.receive("18 new jobs for you", from: "jobalerts-noreply@linkedin.com")
            let rule = try #require(MailRule(match: .sender(shop), include: false))
            _ = try #require(workspace.database).save(rule, in: .personal)
            #expect(!setup.removeSelected())
            #expect(setup.problem?.contains("rules changed") == true && workspace.inbox.threads.count == 2)
            #expect(review.cleanup?.items.count == 2 && review.kept == [kept] && setup.removalCount == 1)
            #expect(setup.removeSelected() && workspace.inbox.threads.map(\.subject) == [RuleTrial.next])
        }
    }

    @Test func theLastAccountsExceptionsCanBeRetriedAfterAPartialCleanup() async throws {
        try await RuleTrial.run { trial in
            trial.center.switchAccount(to: .work)
            let setup = try begin(trial)
            let workspace = trial.workspace
            let personal = try account(setup, workspace)
            #expect(!setup.save())
            let target = try workspace.offer(RuleTrial.first).target
            personal.kept = [target]
            #expect(setup.removalCount == 1 && !setup.canRetryExceptions)
            let rule = try #require(MailRule(match: .sender(shop), include: true))
            _ = try #require(workspace.database).save(rule, in: .personal)
            #expect(!setup.removeSelected())
            #expect(setup.removalCount == 0 && setup.canRetryExceptions)
            #expect(setup.problem?.contains("Saved Work") == true && setup.closeTitle == "Close")
            #expect(try !trial.other.inFocus(RuleTrial.first) && workspace.inFocus(RuleTrial.first))
            #expect(setup.removeSelected() && setup.reviewing.isEmpty)
            #expect(try await trial.relaunch().session.mail.suggestionRequest(for: target, categories: []) == nil)
            #expect(trial.other.session.mail.canUndoCleanup && workspace.session.mail.keptAllInReview)
        }
    }

    @Test func uncheckingEveryItemBeforeApprovalDoesNotSaveExceptions() async throws {
        try await RuleTrial.run { trial in
            let setup = try begin(trial)
            #expect(!setup.save())
            for group in setup.reviewing { group.kept = group.selected }
            #expect(setup.removalCount == 0 && !setup.canRetryExceptions && setup.closeTitle == "Keep All")
            #expect(!setup.removeSelected())
            trial.center.closeFocusSetup()
            let again = try begin(trial)
            #expect(!again.save() && again.removalCount == 2)
        }
    }

    @Test func anOpenDraftKeepsItsAccountOutOfTheCleanup() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            workspace.run(.reply)
            let editor = try #require(workspace.editor)
            let setup = try begin(trial)
            #expect(!setup.save() && setup.removalCount == 1)
            #expect(setup.removeSelected() && workspace.editor === editor)
            #expect(try workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
            #expect(workspace.session.rules.count == 1)
        }
    }

    @Test func aReminderThatWakesDuringReviewKeepsItsMailInFocus() async throws {
        try await RuleTrial.run([RuleTrial.first, RuleTrial.next]) { trial in
            let workspace = trial.workspace
            let setup = try begin(trial)
            try account(setup, trial.other).included = false
            #expect(!setup.save() && setup.removalCount == 2)
            workspace.updateReminder(
                Reminder(try workspace.thread(RuleTrial.first), kind: .followUp, due: .distantPast))
            workspace.process(now: .now)
            workspace.openReminder(try #require(workspace.session.reminders.first))
            #expect(setup.removeSelected())
            for current in [workspace, try await trial.relaunch()] {
                #expect(try current.inFocus(RuleTrial.first) && !current.inFocus(RuleTrial.next))
            }
        }
    }

    @Test func choicesNeverReachJevAndItCannotOverrideThem() async throws {
        try await RuleTrial.run([RuleTrial.first, message]) { trial in
            let workspace = trial.workspace
            let settings = try #require(workspace.jevSettings)
            try await settings.enable(key: UUID().uuidString)
            let since = settings.enabledSince
            let target = try workspace.offer(message).target
            #expect(workspace.jevState(for: target) == .ready)
            workspace.select(target.thread)
            workspace.askJev(target)
            try await trial.wait { workspace.jevState(for: target) != .requesting }
            guard case .suggested(_, let proposed) = workspace.jevState(for: target) else {
                Issue.record("Expected a suggestion")
                return
            }
            #expect(proposed.removeFromFocus)
            #expect(try !begin(trial).save())
            trial.center.closeFocusSetup()
            guard case .suggested(_, let remaining) = workspace.jevState(for: target) else {
                Issue.record("Expected the category suggestion to remain")
                return
            }
            #expect(!remaining.removeFromFocus && remaining.category == "Shopping")
            #expect(settings.enabledSince == since && trial.other.jevSettings?.enabledSince == nil)
            #expect(await trial.classifier.requests.map(\.message.subject) == [message])
            #expect(await trial.classifier.requests.allSatisfy { $0.examples.isEmpty && $0.context.isEmpty })
        }
    }

    @Test func anEmptyFirstSyncCanStillOpenSetupAndIsOfferedLater() async throws {
        try await RuleTrial.run([]) { trial in
            #expect(!trial.workspace.offersFocusSetup)
            trial.center.show(.accounts)
            trial.center.offerFocusSetup(for: .iCloud)
            #expect(trial.center.focusSetup == nil)
            trial.center.openFocusSetup(fromAccounts: true)
            let setup = try #require(trial.center.focusSetup)
            #expect(setup.isEmpty && setup.saving.isEmpty)
            setup.skip()
            trial.center.closeFocusSetup()
            #expect(trial.center.presented)
            await trial.receive(RuleTrial.first)
            #expect(trial.workspace.offersFocusSetup && !trial.other.offersFocusSetup)
            trial.center.offerFocusSetup(for: .iCloud)
            #expect(trial.center.focusSetup?.returnsToAccounts == true)
            trial.center.presented = false
            #expect(trial.center.focusSetup == nil && trial.workspace.offersFocusSetup)
        }
    }

    @Test func aFailedAccountReportsItAndRetryingFinishesWithoutDuplicates() async throws {
        try await RuleTrial.run { trial in
            trial.center.switchAccount(to: .work)
            let workspace = trial.workspace
            let setup = try begin(trial)
            let sample = try #require(try account(setup, workspace).samples.first)
            _ = try #require(workspace.database).save([FocusChoice(sample, keep: true)], in: .personal)
            #expect(!setup.save() && setup.step == .choosing && setup.problem?.contains("Personal") == true)
            #expect(setup.problem?.contains("Saved Work") == true && setup.closeTitle == "Close")
            #expect(trial.other.session.rules.count == 1)
            try account(setup, workspace).skipped = [.kind(.linkedInJobs)]
            #expect(!setup.save() && setup.step == .reviewing && setup.problem == nil)
            #expect(workspace.session.rules.map(\.include) == [false] && trial.other.session.rules.count == 1)
        }
    }
}
