import Foundation
import MailCore
import Testing

struct FocusPolicyTests {
    private let address = "notify@example.test"
    private let low = FocusPrediction(category: "Jobs", importance: 0.1)
    private let high = FocusPrediction(category: "Travel", importance: 0.95)
    private var fresh: FocusInbox { FocusInbox(categories: ["Jobs", "Travel"]) }

    private func mail(
        _ id: String, thread: String? = nil, from sender: String? = nil, kind: String? = "digest",
        text: String = "Sample openings", complete: Bool = true
    ) -> FocusMessage {
        FocusMessage(
            id: id, threadID: thread ?? id, sender: "Sample", address: sender ?? address,
            subject: "Synthetic mail", text: text, kind: kind, complete: complete)
    }

    private func resolve(
        _ inbox: inout FocusInbox, _ id: String, _ result: Result<FocusPrediction, FocusFailure>, elapsedMS: Int = 25
    ) throws {
        let item = try #require(inbox.items.first { $0.id == id })
        inbox.resolve(id, revision: item.revision, result: result, elapsedMS: elapsedMS)
    }

    private func recoverLow(_ inbox: inout FocusInbox, _ id: String, thread: String? = nil) throws {
        inbox.insert(mail(id, thread: thread))
        try resolve(&inbox, id, .failure(.offline))
        try resolve(&inbox, id, .success(low))
    }

    @Test func deadlineAndRetryEachUseTheirOwnElapsedTime() throws {
        var inbox = fresh
        inbox.insert(mail("timely"))
        try resolve(&inbox, "timely", .success(low), elapsedMS: 4_999)
        #expect(inbox.items.first?.inFocus == false)
        #expect(inbox.request(for: "timely") == nil)

        for duration in [5_000, 5_001] {
            let id = String(duration)
            inbox.insert(mail(id))
            try resolve(&inbox, id, .success(low), elapsedMS: duration)
            #expect(inbox.items.first?.failure == .timeout)
            #expect(inbox.items.first?.inFocus == true)
            #expect(inbox.request(for: id) != nil)
            #expect(inbox.offer == nil)
            try resolve(&inbox, id, .success(low), elapsedMS: 5_000)
            #expect(inbox.offer == nil)
            try resolve(&inbox, id, .success(low), elapsedMS: 1)
            #expect(inbox.items.first?.inFocus == true)
            #expect(inbox.items.first?.elapsedMS == 1)
            #expect(inbox.items.first?.failure == nil)
            #expect(inbox.request(for: id) == nil)
            let offer = try #require(inbox.offer)
            #expect(offer.threadIDs == [id])
            inbox.apply(.dismiss(offer))
        }
    }

    @Test func insufficientEvidenceStaysVisibleAndCategoryIsIndependent() throws {
        var inbox = fresh
        for sample in [mail("headers", complete: false), mail("empty", text: " \n ")] {
            inbox.insert(sample)
            #expect(inbox.request(for: sample.id) == nil)
            try resolve(&inbox, sample.id, .success(low))
            #expect(inbox.items.first?.inFocus == true)
            #expect(inbox.items.first?.pending == false)
        }
        let scores: [Double?] = [nil, 0.21, 0.5, -1, 1.1, .nan, .infinity]
        for (index, score) in scores.enumerated() {
            let id = String(index)
            inbox.insert(mail(id))
            try resolve(&inbox, id, .success(FocusPrediction(category: "Jobs", importance: score)))
            #expect(inbox.items.first?.category == "Jobs")
            #expect(inbox.items.first?.reason == .uncertain)
            #expect(inbox.items.first?.inFocus == true)
        }
        inbox.insert(mail("unknown"))
        try resolve(&inbox, "unknown", .success(FocusPrediction(category: "Unknown", importance: 0.95)))
        #expect(inbox.items.first?.category == nil)
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.offer == nil)
        _ = try JSONEncoder().encode(inbox)
    }

    @Test func deduplicationAndContextAreBoundedToEarlierCompleteReplies() throws {
        var inbox = fresh
        for id in ["one", "two", "three"] { inbox.insert(mail(id, thread: "topic")) }
        inbox.insert(mail("other"))
        inbox.insert(mail("missing", thread: "topic", complete: false))
        inbox.insert(mail("four", thread: "topic"))
        inbox.insert(mail("five", thread: "topic"))
        let original = inbox
        inbox.insert(mail("four", thread: "other", text: "Duplicate"))
        #expect(inbox == original)
        let request = try #require(inbox.request(for: "four"))
        #expect(request.context.map(\.id) == ["two", "three"])
        #expect(inbox.items.first?.id == "five")
        #expect(inbox.request(for: "absent") == nil)
    }

    @Test func pendingAndRecoveryCallbacksCannotOverrideUserActions() throws {
        let actions: [FocusAction] = [
            .setFocus("a", true), .setFocus("a", false), .remind("a"), .settle("a"), .setCategory("a", "Travel"),
        ]
        for action in actions {
            for recovering in [false, true] {
                if case .settle = action, !recovering { continue }
                var inbox = fresh
                inbox.insert(mail("a"))
                if recovering { try resolve(&inbox, "a", .failure(.unavailable)) }
                let revision = try #require(inbox.items.first?.revision)
                inbox.apply(action)
                let corrected = inbox
                inbox.resolve("a", revision: revision, result: .success(low), elapsedMS: 1)
                inbox.resolve("a", revision: revision, result: .failure(.timeout), elapsedMS: 5_000)
                #expect(inbox == corrected)
                #expect(inbox.items.first?.pending == false)
                #expect(inbox.offer == nil)
                if action == .setCategory("a", "Travel") {
                    #expect(inbox.items.first?.category == "Travel")
                    #expect(inbox.items.first?.inFocus == true)
                }
            }
        }
    }

    @Test func settleLeavesPendingNewAndChangedMessagesAlone() throws {
        var inbox = fresh
        inbox.insert(mail("first", thread: "thread"))
        try resolve(&inbox, "first", .success(high))
        inbox.insert(mail("pending", thread: "thread"))
        let revisions = Dictionary(uniqueKeysWithValues: inbox.items.map { ($0.id, $0.revision) })
        let settle = FocusAction.settle("thread", revisions: revisions)
        inbox.insert(mail("new", thread: "thread"))
        try resolve(&inbox, "new", .success(high))
        inbox.apply(settle)
        #expect(inbox.items.last?.reason == .settled)
        #expect(inbox.request(for: "pending") != nil)
        try resolve(&inbox, "pending", .success(high))
        inbox.apply(.remind("first"))
        inbox.apply(settle)
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["new", "pending", "first"])
    }

    @Test func missingThreadIdentifiersNeverCombineUnrelatedMail() throws {
        var inbox = fresh
        inbox.insert(mail("one", thread: ""))
        inbox.insert(mail("two", thread: " "))
        #expect(inbox.request(for: "two")?.context.isEmpty == true)
        try resolve(&inbox, "one", .success(high))
        try resolve(&inbox, "two", .success(high))
        inbox.apply(.settle("one"))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["two"])
    }

    @Test func rulesAreProspectiveAndResolveSpecificityThenRecencyPerField() throws {
        var inbox = fresh
        inbox.insert(mail("old"))
        let category = FocusRule(address: address, kind: "digest", category: "Jobs")
        let exclude = FocusRule(address: address.uppercased(), kind: "digest", include: false)
        let include = FocusRule(address: address, kind: "digest", include: true)
        let broad = FocusRule(address: address, category: "Travel", include: false)
        for rule in [category, exclude, include, broad] { inbox.apply(.addRule(rule)) }
        try resolve(&inbox, "old", .success(low))
        #expect(inbox.items.first?.reason == .model)
        inbox.insert(mail("digest"))
        #expect(inbox.request(for: "digest") == nil)
        #expect(inbox.items.first?.category == "Jobs")
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.items.first?.reason == .rule)
        inbox.apply(.deleteRule(include.id))
        inbox.insert(mail("next"))
        #expect(inbox.items.first?.inFocus == false)
        #expect(inbox.items.first?.category == "Jobs")
        #expect(inbox.items.first { $0.id == "digest" }?.inFocus == true)
        inbox.insert(mail("other", kind: "Digest"))
        #expect(inbox.items.first?.category == "Travel")
        inbox.insert(mail("lookalike", from: "fake-" + address))
        #expect(inbox.request(for: "lookalike") != nil)
    }

    @Test func partialRulesPreserveTheOtherDecision() throws {
        var inbox = fresh
        inbox.apply(.addRule(FocusRule(address: address, kind: "digest", category: "Jobs")))
        inbox.insert(mail("classified"))
        try resolve(&inbox, "classified", .success(high))
        #expect(inbox.items.first?.category == "Jobs")
        #expect(inbox.items.first?.inFocus == true)
        inbox.apply(.addRule(FocusRule(address: address, kind: "offer", include: true)))
        inbox.insert(mail("offer", kind: "offer"))
        try resolve(&inbox, "offer", .success(low))
        #expect(inbox.items.first?.category == "Jobs")
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.items.first?.reason == .rule)
        inbox.insert(mail("late", kind: "offer"))
        try resolve(&inbox, "late", .failure(.offline))
        #expect(inbox.request(for: "late") != nil)
        try resolve(&inbox, "late", .success(low))
        #expect(inbox.items.first?.category == "Jobs")
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.request(for: "late") == nil)
        #expect(inbox.offer == nil)
    }

    @Test func categoriesAreUniqueAndUndoCannotOrphanACategorizedMessage() throws {
        var inbox = FocusInbox(categories: [" Jobs ", "jobs", " "])
        #expect(inbox.categories == ["Jobs"])
        #expect(!inbox.canUndo)
        inbox.apply(.addCategory(" Travel "))
        #expect(inbox.categories == ["Jobs", "Travel"])
        inbox.apply(.undo)
        #expect(inbox.categories == ["Jobs"])
        inbox.apply(.addCategory("Travel"))
        inbox.insert(mail("a"))
        try resolve(&inbox, "a", .success(high))
        #expect(!inbox.canUndo)
        inbox.apply(.undo)
        #expect(inbox.categories == ["Jobs", "Travel"])
        #expect(inbox.items.first?.category == "Travel")
    }

    @Test func undoOfAnInterruptedRequestKeepsItVisibleAndRejectsTheOldWorker() throws {
        var inbox = fresh
        inbox.insert(mail("a"))
        let original = try #require(inbox.items.first)
        inbox.apply(.setFocus("a", false))
        inbox.apply(.undo)
        inbox.resolve("a", revision: original.revision, result: .success(low), elapsedMS: 1)
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.items.first?.pending == false)
        #expect(inbox.request(for: "a")?.examples.isEmpty == true)
        try resolve(&inbox, "a", .success(low))
        #expect(inbox.items.first?.inFocus == true)
        #expect(inbox.offer?.threadIDs == ["a"])
    }

    @Test func feedbackIsLocalNarrowAndIndependentOfSettle() throws {
        var inbox = fresh
        inbox.insert(mail("a"))
        try resolve(&inbox, "a", .success(high))
        inbox.apply(.setCategory("a", "Jobs"))
        #expect(inbox.items.first?.inFocus == true)
        inbox.apply(.setFocus("a", false))
        inbox.apply(.settle("a"))
        inbox.insert(mail("match", from: address.uppercased()))
        let example = FocusExample(kind: "digest", address: address, category: "Jobs", include: false)
        #expect(inbox.request(for: "match")?.examples == [example])
        for sample in [
            mail("interview", kind: "interview"), mail("new", from: "other@example.test"), mail("no", kind: nil),
        ] {
            inbox.insert(sample)
            #expect(inbox.request(for: sample.id)?.examples.isEmpty == true)
        }
        var separate = fresh
        separate.insert(mail("match"))
        #expect(separate.request(for: "match")?.examples.isEmpty == true)
        inbox.apply(.setFocus("a", true))
        inbox.apply(.undo)
        #expect(inbox.request(for: "match")?.examples == [example])
        inbox.apply(.setCategory("a", nil))
        #expect(inbox.request(for: "match")?.examples.first?.category == nil)
        #expect(inbox.request(for: "match")?.examples.first?.include == false)
    }

    @Test func aQuietReplyDoesNotEraseAnEarlierRequestAndSettleIsNeutral() throws {
        var inbox = fresh
        inbox.insert(mail("request", thread: "a"))
        try resolve(&inbox, "request", .success(high))
        inbox.insert(mail("quiet", thread: "a"))
        try resolve(&inbox, "quiet", .success(low))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["request"])
        inbox.apply(.settle("a"))
        #expect(inbox.items.allSatisfy { $0.reason == .settled && !$0.inFocus })
        inbox.insert(mail("later", thread: "a"))
        #expect(inbox.request(for: "later")?.examples.isEmpty == true)
        try resolve(&inbox, "later", .success(high))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["later"])
        inbox.apply(.remind("request"))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["later", "request"])
    }

    @Test func outageRecoveryOffersOnlyConversationsThatWouldActuallyLeave() throws {
        var inbox = fresh
        for index in 0..<80 {
            let id = String(index)
            inbox.insert(mail(id))
            try resolve(&inbox, id, .failure(.offline))
        }
        #expect(inbox.items.filter(\.inFocus).count == 80)
        inbox.apply(.settle("0"))
        inbox.apply(.settle("1"))
        inbox.apply(.setFocus("2", true))
        inbox.apply(.remind("3"))
        inbox.insert(mail("reply", thread: "4"))
        try resolve(&inbox, "reply", .success(high))
        for index in 0..<80 where inbox.request(for: String(index)) != nil {
            try resolve(&inbox, String(index), .success(index < 65 ? low : high))
        }
        let offer = try #require(inbox.offer)
        #expect(Set(offer.threadIDs) == Set((5..<65).map(String.init)))
        inbox.insert(mail("late", thread: "5"))
        inbox.apply(.cleanup(offer))
        #expect(inbox.items.filter { !$0.inFocus && $0.reason == .model }.count == 59)
        #expect(inbox.items.first { $0.id == "5" }?.inFocus == true)
        #expect(inbox.items.count == 82)
        #expect(inbox.offer == nil)
    }

    @Test func cleanupChecksAllRevisionsAndCountsEachThreadOnce() throws {
        var inbox = fresh
        try recoverLow(&inbox, "a", thread: "topic")
        let old = try #require(inbox.offer)
        inbox.insert(mail("b", thread: "topic"))
        #expect(inbox.offer == nil)
        try resolve(&inbox, "b", .failure(.timeout))
        #expect(inbox.offer == nil)
        try resolve(&inbox, "b", .success(low))
        let current = try #require(inbox.offer)
        #expect(current.threadIDs == ["topic"])
        inbox.apply(.cleanup(old))
        #expect(inbox.items.map(\.inFocus) == [true, true])
        inbox.apply(.cleanup(current))
        #expect(inbox.items.map(\.inFocus) == [false, false])
        inbox.apply(.remind("a"))
        inbox.insert(mail("reply", thread: "topic"))
        try resolve(&inbox, "reply", .success(high))
        inbox.apply(.undo)
        #expect(inbox.items.map(\.reason) == [.model, .fallback, .reminder])
        #expect(inbox.items.map(\.inFocus) == [true, true, true])
        #expect(inbox.offer == nil)
    }

    @Test func staleDuplicateAndOverlappingOffersAreIdempotentAcrossRestarts() throws {
        var inbox = fresh
        try recoverLow(&inbox, "a")
        let first = try #require(inbox.offer)
        try recoverLow(&inbox, "b")
        let both = try #require(inbox.offer)
        inbox.apply(.cleanup(first))
        let once = inbox
        inbox.apply(.cleanup(first))
        #expect(inbox == once)
        #expect(inbox.offer?.threadIDs == ["b"])
        inbox.apply(.dismiss(both))
        #expect(inbox.offer == nil)
        inbox = try JSONDecoder().decode(FocusInbox.self, from: JSONEncoder().encode(inbox))
        inbox.apply(.cleanup(both))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["b"])
        #expect(inbox.offer == nil)
        inbox.insert(mail("future"))
        #expect(inbox.request(for: "future")?.examples.isEmpty == true)
        var other = fresh
        try recoverLow(&other, "a")
        other.apply(.cleanup(first))
        #expect(other.items.first?.inFocus == true)
    }

    @Test func recategorizingDuringReviewProtectsTheMessageWithoutTrainingFocus() throws {
        var inbox = fresh
        try recoverLow(&inbox, "a")
        try recoverLow(&inbox, "b")
        let offer = try #require(inbox.offer)
        inbox.apply(.setCategory("a", "Travel"))
        inbox.apply(.cleanup(offer))
        #expect(inbox.items.filter(\.inFocus).map(\.id) == ["a"])
        #expect(inbox.items.last?.category == "Travel")
        #expect(inbox.offer == nil)
        inbox.insert(mail("next"))
        let feedback = try #require(inbox.request(for: "next")?.examples.first)
        #expect(feedback.category == "Travel")
        #expect(feedback.include == nil)
    }

    @Test func undoAfterRestartPreservesLaterArrivalsAndRejectsOldOffers() throws {
        var inbox = fresh
        try recoverLow(&inbox, "a")
        let snapshot = try #require(inbox.offer)
        inbox.apply(.cleanup(snapshot))
        inbox.insert(mail("b"))
        #expect(inbox.request(for: "b")?.examples.isEmpty == true)
        var reopened = try JSONDecoder().decode(FocusInbox.self, from: JSONEncoder().encode(inbox))
        #expect(reopened == inbox)
        #expect(reopened.canUndo)
        reopened.apply(.undo)
        reopened.apply(.cleanup(snapshot))
        #expect(reopened.items.last?.inFocus == true)
        #expect(reopened.items.first?.pending == true)
        #expect(!reopened.canUndo)
    }
}
