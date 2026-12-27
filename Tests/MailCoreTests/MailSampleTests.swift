import Foundation
import Testing

@testable import MailCore

struct MailSampleTests {
    private typealias Make = RuleFixtures
    private let database: MailDatabase
    private let now = Date(timeIntervalSince1970: 100 * 24 * 60 * 60)

    init() throws { database = try MailDatabase() }

    private func email(
        _ id: String, _ subject: String, from address: String = RuleFixtures.shop, daysAgo: Double = 1,
        thread: String? = nil, sent: Bool? = false, inInbox: Bool = true
    ) -> RemoteMessage {
        let raw = "From: \(address)\nTo: me@example.org\nSubject: \(subject)\n\nSynthetic text"
        return RemoteMessage(
            id: id, threadID: thread ?? id, raw: Data(raw.utf8), unread: true,
            date: now.addingTimeInterval(-daysAgo * 24 * 60 * 60), sent: sent, inInbox: inInbox)
    }

    private func subjects(_ mail: AccountMail, _ rules: [MailRule] = []) -> [String] {
        mail.samples(among: rules, now: now).map(\.subject)
    }

    private func preference(_ match: MailRule.Match, keep: Bool) throws -> MailRule {
        try #require(MailRule(match: match, include: keep, updated: now, origin: .onboarding))
    }

    @Test func samplesCoverDifferentKindsAndCapRepetitiveSendersInAStableOrder() {
        let digests = (1...12).map { email("d\($0)", "\($0 + 1) new jobs for you", from: Make.jobs, daysAgo: 20) }
        let linkedIn = [
            email("m", "Mira sent you a message", from: Make.jobs, daysAgo: 21),
            email("a", "Your application was viewed by Pine Studio", from: Make.jobs, daysAgo: 22),
        ]
        let names = ["Ash", "Birch", "Cedar", "Elm", "Fir", "Hazel"]
        let shop = names.enumerated().map { email("s\($0.offset)", "\($0.element) sale starts now") }
        let others = names.enumerated().map { index, name in
            email("o\(index)", "\(name) weekly letter", from: "n\(index)@example.org", daysAgo: 3)
        }
        let page = digests + linkedIn + shop + others
        let mail = Make.account(page)
        let samples = mail.samples(among: [], now: now)
        #expect(samples.count == 8)
        #expect(samples.count { $0.sender == Make.shop } == 1)
        for kind in MailKind.allCases { #expect(samples.count { $0.match == .kind(kind) } == 1) }
        #expect(samples.map(\.id) == Make.account(page).samples(among: [], now: now).map(\.id))
        #expect(Set(samples.map(\.id)).count == samples.count)
    }

    @Test func nearIdenticalSubjectsShareOneExampleWithoutCollapsingTheSender() {
        let mail = Make.account([
            email("a", "Weekly notes 12", daysAgo: 8), email("b", "Weekly notes 13", daysAgo: 1),
            email("c", "Your order has shipped", daysAgo: 9), email("d", "Your order has shipped", daysAgo: 6),
            email("e", "Order 118 is ready", daysAgo: 2),
        ])
        #expect(subjects(mail) == ["Weekly notes 13", "Your order has shipped"])
        let one = Make.account([
            email("a", "Weekly notes", daysAgo: 8), email("b", "Weekly notes", daysAgo: 7),
            email("c", "Weekly notes 13", daysAgo: 1),
        ])
        #expect(subjects(one) == ["Weekly notes"])
    }

    @Test func equivalentExamplesHaveOneChoiceAndConflictingWritesRollBack() throws {
        let first = email("1", "May Newsletter", daysAgo: 2)
        let second = email("2", "MAY Newsletter")
        let mail = Make.account([first, second])
        #expect(subjects(mail) == ["MAY Newsletter"])
        let keep = try #require(Make.account([first]).samples(among: [], now: now).first)
        let skip = try #require(Make.account([second]).samples(among: [], now: now).first)
        #expect(throws: MailRuleError.duplicate) {
            try database.save([FocusChoice(keep, keep: true), FocusChoice(skip, keep: false)], in: .work)
        }
        #expect(try database.mailRules(in: .work).rules.isEmpty)
        #expect(try database.focusSetupSelection(in: .work) == nil)
        let saved = try database.save([FocusChoice(keep, keep: true)], in: .work)
        let again = mail.samples(among: saved, now: now)
        #expect(again.count == 1 && again.first?.preference == saved.first)
        #expect(try database.save(again.map { FocusChoice($0, keep: true) }, in: .work) == saved)
    }

    @Test func anOlderUndoCannotRecreateAnEquivalentPreference() throws {
        var mail = Make.account([email("1", "May Newsletter")])
        let choices = mail.samples(among: [], now: now).map { FocusChoice($0, keep: false) }
        let original = try #require(try database.save(choices, in: .work).first)
        let moved = try #require(
            MailRule(id: original.id, match: .exactSubject("Other news", from: Make.shop), include: true))
        mail.apply(try database.save(moved, replacing: original, in: .work))
        let saved = try database.save(
            mail.samples(among: [moved], now: now).map { FocusChoice($0, keep: true) }, in: .work)
        #expect(throws: MailRuleError.changed) { try mail.undoRule(in: database) }
        #expect(try database.mailRules(in: .work).rules == saved)
        mail.prefer(saved)
        #expect(!mail.canUndoRule)
        #expect(mail.samples(among: saved, now: now).count == 1)
    }

    @Test func onlyRecentEligibleIncomingMailCanBeAnExample() throws {
        var mail = Make.account([
            email("ok", "Your garden plan"), email("edge", "Nearly a month old", from: "a@example.org", daysAgo: 29.9),
            email("old", "Over a month old", from: "b@example.org", daysAgo: 30.1),
            email("future", "Not here yet", from: "c@example.org", daysAgo: -1),
            email("sent", "Sent by me", from: "d@example.org", sent: true),
            email("archived", "Archived at the provider", from: "e@example.org", inInbox: false),
            email("blocked", "Blocked sender news", from: "f@example.org"),
            email("snoozed", "Snoozed trip plan", from: "g@example.org"),
            email("reminded", "Reminder is waiting", from: "h@example.org"),
            email("settled", "Settled book list", from: "i@example.org"),
            email("manual", "Corrected by hand", from: "j@example.org"),
        ])
        func thread(_ id: String) throws -> MailThread { try #require(mail.thread(try mail.target(id).thread)) }
        let settled = try thread("settled")
        mail.apply(
            [
                Placement(thread: settled.id, destination: .inbox, owner: nil).moved(
                    to: .settled, conversation: settled)
            ],
            rules: [SenderRule(address: "f@example.org", kind: .block)])
        mail.applyReminders([
            Reminder(try thread("snoozed"), kind: .snooze, due: .distantFuture),
            Reminder(try thread("reminded"), kind: .followUp, due: .distantFuture),
        ])
        let manual = try mail.target("manual")
        mail.correctFocus(thread: manual.thread, message: manual.message, include: false)
        mail.correctFocus(thread: manual.thread, message: manual.message, include: true)
        #expect(subjects(mail) == ["Your garden plan", "Nearly a month old"])
        #expect(mail.hasSamples(among: [], now: now))
        #expect(!mail.hasSamples(among: [], now: now.addingTimeInterval(60 * 24 * 60 * 60)))
        #expect(Make.account([]).samples(among: [], now: now).isEmpty)
    }

    @Test(arguments: [
        "Re: Weekly notes", "Fwd: Your order", "[External] FW: Your order", "AW: Weekly notes", "Urgent: new schedule",
        "Action needed on your plan", "Security alert", "Your verification code", "Payment failed for your plan",
        "Interview with Pine Studio", "Your flight is delayed", "Your order was cancelled", "Hello", "Update", "",
    ])
    func ambiguousForwardedAndUrgentMailIsNeverOffered(subject: String) {
        #expect(subjects(Make.account([email("a", subject)])).isEmpty)
        #expect(!SubjectText.identifiesOneType(subject))
    }

    @Test func routinePullRequestsCanBeChosenWithoutSuppressingRequestsForReview() {
        let mail = Make.account([
            email("a", "Pull request #418 merged"),
            email("b", "Review requested on pull request #418"),
            email("c", "Mira requests your review on pull request #418"),
        ])
        #expect(subjects(mail) == ["Pull request #418 merged"])
    }

    @Test func anExactChoiceNeverReachesOtherSubjectsOrSenders() throws {
        let skip = try preference(.exactSubject("Weekly  digest", from: Make.shop.uppercased()), keep: false)
        #expect(skip.match == .exactSubject("Weekly digest", from: Make.shop))
        let set = MailRuleSet([skip])
        #expect(set.matches(address: Make.shop, subject: "WEEKLY digest ") == [skip])
        for subject in ["Re: Weekly digest", "Fwd: Weekly digest", "Weekly digest: urgent", "Your weekly digest", ""] {
            #expect(set.matches(address: Make.shop, subject: subject).isEmpty)
        }
        #expect(set.matches(address: "other@shop.example", subject: "Weekly digest").isEmpty)
        #expect(MailRule(match: .exactSubject(" ", from: Make.shop), include: false) == nil)
        #expect(MailRule(match: .exactSubject("Weekly digest", from: "shop"), include: false) == nil)
    }

    @Test func skippingMessagesStillLetsUrgentOnesThrough() throws {
        let skip = try preference(.kind(.linkedInMessages), keep: false)
        let set = MailRuleSet([skip])
        #expect(set.matches(address: Make.jobs, subject: "Mira sent you a message") == [skip])
        for subject in ["Urgent: Mira sent you a message", "Interview: Mira sent you a message", "Fwd: 2 new messages"]
        {
            #expect(MailKind.recognize(address: Make.jobs, subject: subject) == .linkedInMessages)
            #expect(set.matches(address: Make.jobs, subject: subject).isEmpty)
        }
        let explicit = try #require(MailRule(match: .kind(.linkedInMessages), include: false))
        #expect(MailRuleSet([explicit]).matches(address: Make.jobs, subject: "Fwd: 2 new messages") == [explicit])
    }

    @Test func aRoutineApplicationPreferenceDoesNotHideImportantUpdates() throws {
        let skip = try preference(.kind(.linkedInApplications), keep: false)
        let keep = try preference(.kind(.linkedInApplications), keep: true)
        let set = MailRuleSet([skip])
        #expect(set.matches(address: Make.jobs, subject: "Your application was viewed by Pine") == [skip])
        for sender in ["mira@linkedin.com", "jobs-team@linkedin.com", "jobs-noreply@linkedin.com.example.org"] {
            #expect(set.matches(address: sender, subject: "Your application was viewed by Pine").isEmpty)
            #expect(set.matches(address: sender, subject: "Next steps for your application").isEmpty)
        }
        for subject in [
            "Your application to Pine: ‘Are you available for a phone screen tomorrow?’",
            "Next steps for your application", "Your application to Pine", "Your application to Pine — a quick note",
            "Your application was viewed by Pine: “Are you free this week?”",
            "Your application was received by Pine. Complete your skills test",
            "Your application was received by Pine submit references",
            "Your application was rejected by Pine", "Your application to Pine needs confirmation",
            "Your application is due tomorrow", "Your application status: critical update",
            "Your application to Pine: “Can you schedule a call?”", "Your application to Pine: “Job offer enclosed”",
            "Your application to Pine: “Invitation to our next round”",
        ] {
            #expect(set.matches(address: Make.jobs, subject: subject).isEmpty)
            let mail = Make.account([email("a", subject, from: Make.jobs)])
            #expect(mail.samples(among: [keep], now: now).first?.target == nil)
        }
    }

    @Test func aSecondSentenceOrClauseNeverCountsAsPartOfAnEmployerName() throws {
        let rule = try preference(.kind(.linkedInApplications), keep: false)
        let set = MailRuleSet([rule])
        for state in ["viewed", "received", "submitted", "sent"] {
            let text = "Your application was \(state) by Pine Studio"
            #expect(set.matches(address: Make.jobs, subject: text + ".") == [rule])
            for punctuation in [". ", "! ", "? ", " — ", " - ", ": ", ", ", " / ", " (", "… "] {
                let subject = text + punctuation + "New document"
                #expect(set.matches(address: Make.jobs, subject: subject).isEmpty)
            }
        }
    }

    @Test func onlyRoutineMessageNotificationsCanBeSkippedBySetup() throws {
        let skip = try preference(.kind(.linkedInMessages), keep: false)
        let set = MailRuleSet([skip])
        for subject in ["You have 3 new messages", "Mira Chen sent you a message", "You have a new InMail"] {
            #expect(set.matches(address: "messages-noreply@linkedin.com", subject: subject) == [skip])
            #expect(set.matches(address: "mira@linkedin.com", subject: subject).isEmpty)
        }
        for subject in ["Mira sent you a message about interviews", "Mira sent you a message: “When are you free?”"] {
            #expect(set.matches(address: "messages-noreply@linkedin.com", subject: subject).isEmpty)
        }
    }

    @Test func setupCanNeverSaveASenderWideRuleOrChooseACategory() {
        #expect(MailRule(match: .sender(Make.shop), include: false, origin: .onboarding) == nil)
        #expect(MailRule(match: .subject(["sale"], from: Make.shop), include: false, origin: .onboarding) == nil)
        #expect(MailRule(match: .kind(.linkedInJobs), category: "Jobs", include: false, origin: .onboarding) == nil)
    }

    @Test func explicitRulesWinEvenWhenBroaderAndOlder() throws {
        let explicit = try Make.sender(Make.jobs, include: true, updated: .distantPast)
        let topic = try Make.digests(category: "Jobs", include: nil)
        let skip = try preference(.kind(.linkedInJobs), keep: false)
        let keep = try preference(.kind(.linkedInJobs), keep: true)
        #expect(!topic.covers(skip) && skip.covers(keep))
        let matches = MailRuleSet([skip, explicit]).matches(address: Make.jobs, subject: "3 new jobs for you")
        #expect(FocusEffects(matches).focus == explicit)
        let both = FocusEffects(MailRuleSet([skip, topic]).matches(address: Make.jobs, subject: "3 new jobs for you"))
        #expect(both.category == topic && both.focus == skip)
        let mail = Make.account([email("d", "3 new jobs for you", from: Make.jobs)])
        #expect(mail.samples(among: [explicit, skip], now: now).allSatisfy { $0.target == nil })
        #expect(mail.samples(among: [topic, skip], now: now).map(\.preference) == [skip])
    }

    @Test func savedChoicesComeBackWithoutDuplicatesAndUnchangedOnesAreUntouched() throws {
        let mail = Make.account([
            email("d", "3 new jobs for you", from: Make.jobs), email("a", "Weekly notes 12", daysAgo: 2),
        ])
        let first = mail.samples(among: [], now: now)
        let saved = try database.save(
            first.map { FocusChoice($0, keep: $0.match != .kind(.linkedInJobs)) }, in: .work, now: now)
        #expect(saved.count == 2 && saved.allSatisfy { $0.isPreference && $0.category == nil })
        #expect(try database.focusSetupSelection(in: .work) == true)
        #expect(try database.focusSetupSelection(in: .personal) == nil)
        #expect(try database.mailRules(in: .personal).rules.isEmpty)
        let again = mail.samples(among: saved, now: now)
        #expect(again.map(\.id) == first.map(\.id) && again.map(\.preference?.include) == [false, true])
        let kept = try database.save(
            again.map { FocusChoice($0, keep: true) }, in: .work, now: now.addingTimeInterval(60))
        #expect(Set(kept.map(\.id)) == Set(saved.map(\.id)) && kept.allSatisfy { $0.include == true })
        #expect(kept.count { $0.updated == now } == 1)
        #expect(throws: MailRuleError.changed) {
            try database.save(again.map { FocusChoice($0, keep: true) }, in: .work, now: now)
        }
        #expect(throws: MailRuleError.changed) {
            try database.save(first.map { FocusChoice($0, keep: false) }, in: .work, now: now)
        }
        #expect(try database.mailRules(in: .work).rules == kept)
        #expect(Make.account([]).samples(among: kept, now: now).map(\.preference?.id) == kept.map(\.id))
    }

    @Test func rulesSavedBeforeOnboardingStillLoadAsExplicitRules() throws {
        let id = UUID()
        let old = """
            {"id":"\(id)","match":{"subject":{"_0":["weekly digest"],"from":"\(Make.shop)"}},
            "category":"Reading","include":false,"updated":1000}
            """
        let rule = try JSONDecoder().decode(MailRule.self, from: Data(old.utf8))
        #expect(rule.id == id && rule.isValid && !rule.isPreference && rule.include == false)
        #expect(rule.match == .subject(["weekly digest"], from: Make.shop))
        let new = try preference(.exactSubject("Weekly digest", from: Make.shop), keep: false)
        #expect(try JSONDecoder().decode(MailRule.self, from: JSONEncoder().encode(new)) == new)
        let decision = #"{"include":false,"rule":"\#(id)"}"#
        #expect(try JSONDecoder().decode(RuleDecision.Focus.self, from: Data(decision.utf8)).exception == nil)
    }
}
