import Foundation
import MailCore
import Testing

@testable import MailApp

private actor TrialVault: AccountSecrets, JevSecrets {
    private(set) var accounts: Set<String> = []
    private var refuse = false

    func load(_: MailProvider) -> AccountLogin? { nil }
    func store(_: AccountLogin) throws { try Task.checkCancellation() }
    func forget(_: MailProvider) throws {
        if refuse { throw AccountError.keychain }
    }
    func preventDisconnect() { refuse = true }
    func load(_: String) -> String? { nil }
    func store(_: String, for account: String) { accounts.insert(account) }
    func forget(_ account: String) { accounts.remove(account) }
}

private actor TrialInbox: MailProviderClient {
    var page = [message(1, date: .distantPast)]

    private static func message(_ number: Int, date: Date, thread: Int? = nil) -> RemoteMessage {
        let raw =
            "From: Shop <updates@example.org>\r\nTo: reader@example.com\r\nSubject: Order \(number)\r\n"
            + "Message-ID: <order-\(number)@example.org>\r\nContent-Type: text/plain\r\n\r\nYour order has shipped."
        return RemoteMessage(
            id: "42:\(number)", threadID: "order-\(thread ?? number)", raw: Data(raw.utf8), unread: true, date: date)
    }

    func addReply() { page.insert(Self.message(page.count + 1, date: .now, thread: 1), at: 0) }

    func add(_ count: Int = 1, date: Date = .now) {
        for _ in 0..<count { page.insert(Self.message(page.count + 1, date: date), at: 0) }
    }

    func inbox(limit: Int) -> [RemoteMessage] { Array(page.prefix(limit)) }
    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
}

private actor TrialClassifier: FocusClassifier {
    private(set) var requests: [FocusRequest] = []
    private var suspended = false
    private var calls: [CheckedContinuation<Void, Never>] = []
    private var failure: FocusFailure?
    private var prediction = FocusPrediction(category: "Shopping", importance: 0.01)

    func pause() { suspended = true }
    func releaseOne() { calls.removeFirst().resume() }
    func resume() {
        suspended = false
        for call in calls { call.resume() }
        calls.removeAll()
    }
    func fail(_ failure: FocusFailure?) { self.failure = failure }
    func suggestNoChange() { prediction = FocusPrediction(category: nil, importance: 1) }

    func classify(_ request: FocusRequest) async throws -> FocusPrediction {
        requests.append(request)
        if suspended { await withCheckedContinuation { calls.append($0) } }
        if let failure { throw failure }
        return prediction
    }
}

@MainActor
private struct Trial {
    let center: AccountCenter
    let workspace: Workspace
    let settings: JevSettings
    let provider: TrialInbox
    let classifier: TrialClassifier
    let vault: TrialVault
    let defaults: UserDefaults
    let root: URL

    static func run(_ operation: (Trial) async throws -> Void) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let root = URL.currentDirectory().appending(path: ".local/tests/" + domain)
        let vault = TrialVault()
        let provider = TrialInbox()
        let classifier = TrialClassifier()
        defer {
            defaults.removePersistentDomain(forName: domain)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let center = AccountCenter(
            vault: vault, defaults: defaults, root: root, jevVault: vault, classifier: classifier)
        try await center.install(
            .apple(address: "reader@example.com", password: UUID().uuidString), connect: true, client: provider)
        let workspace = try #require(center.current)
        let settings = try #require(workspace.jevSettings)
        let trial = Trial(
            center: center, workspace: workspace, settings: settings, provider: provider, classifier: classifier,
            vault: vault, defaults: defaults, root: root)
        do {
            try await operation(trial)
        } catch {
            await classifier.resume()
            throw error
        }
        await classifier.resume()
    }

    func enable() async throws { try await settings.enable(key: UUID().uuidString) }

    func refresh() async {
        workspace.refreshMail()
        await workspace.connection?.refreshTask?.value
        #expect(workspace.connection?.problem == nil)
    }

    func select(_ number: Int = 1) throws -> MailTarget {
        let thread = try #require(workspace.inbox.threads.first { $0.subject == "Order \(number)" })
        workspace.select(thread.id)
        return MailTarget(thread: thread.id, message: thread.latest.id)
    }

    func wait(for condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await condition()) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(await condition())
    }

    func proposal(_ target: MailTarget) async throws -> UUID {
        try await wait { workspace.jevState(for: target) != .requesting }
        guard case .suggested(let id, _) = workspace.jevState(for: target) else {
            throw MailStoreError.invalidChange
        }
        return id
    }

    func queuedThread() async throws -> MailThread {
        try await wait { await classifier.requests.count == 4 }
        let sent = Set(await classifier.requests.map(\.message.id))
        return try #require(
            workspace.inbox.threads.first { thread in
                let target = MailTarget(thread: thread.id, message: thread.latest.id)
                return !sent.contains(String(target.message)) && workspace.jevState(for: target) == .requesting
            })
    }
}

@MainActor
struct JevWorkflowTests {
    @Test func onlyNewMailAfterConsentProducesProposalsAndNeverWaitsForThem() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let old = try trial.select()
            #expect(workspace.jevState(for: old) == nil)
            workspace.askJev(old)
            await trial.provider.add()
            await trial.refresh()
            try await trial.enable()
            await trial.refresh()
            #expect(await trial.classifier.requests.isEmpty)
            await trial.classifier.pause()
            await trial.provider.add()
            await trial.refresh()
            let target = try trial.select(3)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            #expect(workspace.jevState(for: target) == .requesting)
            let thread = try #require(workspace.inbox.selected)
            #expect(thread.unread)
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
            await trial.classifier.resume()
            let id = try await trial.proposal(target)
            #expect(workspace.hasJevSuggestion(in: thread))
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
            workspace.reviewJev(target, id: id, field: .category, approve: true)
            #expect(workspace.session.mail.focusRow(for: thread).category == "Shopping")
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
            workspace.reviewJev(target, id: id, field: .focus, approve: false)
            #expect(!workspace.hasJevSuggestion(in: thread))
            workspace.reviewJev(target, id: id, field: .focus, approve: true)
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
            #expect(workspace.inbox.selected?.unread == true)
            var reopened = workspace.session.mail
            try reopened.restoreFocus(from: #require(workspace.database))
            #expect(reopened.focusRow(for: thread).category == "Shopping")
            #expect(reopened.focusRow(for: thread).inFocus)
            await trial.refresh()
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func manualReviewChecksSelectionAndStaleActionsAndKeepsTheOtherChoice() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            workspace.askJev(target)
            workspace.askJev(target)
            let id = try await trial.proposal(target)
            #expect(await trial.classifier.requests.count == 1)
            workspace.reviewJev(target, id: UUID(), field: .focus, approve: true)
            workspace.showPalette()
            workspace.reviewJev(target, id: id, field: .focus, approve: true)
            workspace.togglePalette()
            #expect(workspace.inbox.selected?.id == target.thread)
            workspace.reviewJev(target, id: id, field: .focus, approve: true)
            #expect(workspace.inbox.selected == nil)
            workspace.choose(.allMail)
            let thread = try #require(workspace.inbox.selected)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(workspace.hasJevSuggestion(in: thread))
            workspace.reviewJev(target, id: id, field: .category, approve: true)
            #expect(workspace.session.mail.focusRow(for: thread).category == "Shopping")
            #expect(!workspace.session.mail.focusRow(for: thread).inFocus)
            #expect(!workspace.hasJevSuggestion(in: thread))
        }
    }

    @Test func theToolbarAsksAboutThePreviewedEmailOnlyWhenARequestIsPossible() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let earlier = try trial.select()
            await trial.provider.addReply()
            await trial.refresh()
            #expect(JevMessageActions(previewIn: workspace) == nil)
            try await trial.enable()
            let thread = try #require(workspace.inbox.selected)
            workspace.correctFocus(thread: thread.id, message: thread.latest.id)
            try #require(workspace.session.mail.focusRow(for: thread).message.id == earlier.message)
            workspace.run(.reply)
            #expect(JevMessageActions(previewIn: workspace) == nil)
            workspace.run(.fold)
            await trial.classifier.pause()
            let jev = try #require(JevMessageActions(previewIn: workspace))
            #expect(jev.requestTitle == "Ask Delight")
            jev.ask()
            #expect(workspace.jevState(for: earlier) == .requesting)
            #expect(JevMessageActions(previewIn: workspace)?.requestTitle == nil)
            await trial.classifier.resume()
            _ = try await trial.proposal(earlier)
            #expect(JevMessageActions(previewIn: workspace)?.requestTitle == nil)
            #expect(await trial.classifier.requests.map(\.message.id) == [String(earlier.message)])
        }
    }

    @Test func failedRequestsAndLateAnswersLeaveTheMessageAlone() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            await trial.classifier.fail(.offline)
            workspace.askJev(target)
            try await trial.wait { workspace.jevProblem != nil }
            guard case .failed = workspace.jevState(for: target) else {
                Issue.record("Missing retry")
                return
            }
            await trial.classifier.fail(nil)
            await trial.classifier.pause()
            workspace.askJev(target)
            try await trial.wait { await trial.classifier.requests.count == 2 }
            try await trial.settings.disable()
            try await trial.enable()
            await trial.classifier.resume()
            await trial.refresh()
            #expect(workspace.jevState(for: target) == .ready)
            let thread = try #require(workspace.inbox.selected)
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(workspace.jevProblem == nil)
        }
    }

    @Test func rateLimitsStopQueuedUploadsAndConcurrentSuccessDoesNotHideTheWarning() async throws {
        try await Trial.run { trial in
            try await trial.enable()
            let workspace = trial.workspace
            await trial.classifier.pause()
            await trial.provider.add(10)
            await trial.refresh()
            try await trial.wait { await trial.classifier.requests.count == 4 }
            #expect(workspace.inbox.threads.count == 11)
            await trial.classifier.fail(.rateLimited)
            await trial.classifier.releaseOne()
            try await trial.wait { workspace.jevProblem != nil }
            await trial.classifier.fail(nil)
            await trial.classifier.resume()
            try await trial.wait { workspace.inbox.threads.filter { workspace.hasJevSuggestion(in: $0) }.count == 3 }
            #expect(workspace.jevProblem != nil)
            #expect(await trial.classifier.requests.count == 4)
            let target = try trial.select(2)
            workspace.askJev(target)
            _ = try await trial.proposal(target)
            #expect(workspace.jevProblem == nil)
            #expect(workspace.inbox.threads.count == 11)
        }
    }

    @Test func droppingAStaleQueuedJobPreservesANewerManualRequest() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            await trial.provider.add(5)
            await trial.refresh()
            let queued = try await trial.queuedThread()
            let target = MailTarget(thread: queued.id, message: queued.latest.id)
            let original = workspace.session.mail
            workspace.session.mail = AccountMail(
                space: workspace.space, threads: workspace.inbox.threads.filter { $0.id != queued.id })
            workspace.jev?.refreshed(workspace, previous: original, consent: trial.settings.enabledSince)
            workspace.session.mail = original
            workspace.select(queued.id)
            workspace.askJev(target)
            let request = try #require(workspace.jevRequest(for: target))
            await trial.classifier.fail(.rateLimited)
            await trial.classifier.releaseOne()
            try await trial.wait { workspace.jevProblem != nil }
            try #require(workspace.jevRequest(for: target) == request)
            await trial.classifier.fail(nil)
            await trial.classifier.resume()
            #expect(try await trial.proposal(target) == request)
            #expect(await trial.classifier.requests.count == 5)
        }
    }

    @Test func authorizationErrorsPauseAutomaticUploadsUntilAManualRetrySucceeds() async throws {
        try await Trial.run { trial in
            try await trial.enable()
            let workspace = trial.workspace
            await trial.classifier.fail(.unauthorized)
            await trial.provider.add()
            await trial.refresh()
            try await trial.wait { workspace.jevProblem != nil }
            await trial.classifier.fail(nil)
            await trial.provider.add()
            await trial.refresh()
            let target = try trial.select(3)
            #expect(workspace.jevState(for: target) == .ready)
            #expect(await trial.classifier.requests.count == 1)
            workspace.askJev(target)
            _ = try await trial.proposal(target)
            await trial.provider.add()
            await trial.refresh()
            _ = try await trial.proposal(trial.select(4))
            #expect(await trial.classifier.requests.count == 3)
        }
    }

    @Test func aDeferredPageLoadedBeforeConsentIsNeverSubmitted() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            workspace.run(.reply)
            await trial.provider.add(date: .now.addingTimeInterval(0.2))
            await trial.refresh()
            try #require(workspace.connection?.pendingMail != nil)
            try await trial.enable()
            try await Task.sleep(for: .milliseconds(230))
            await trial.provider.add()
            await trial.refresh()
            workspace.run(.fold)
            workspace.checkConnection(now: .now)
            let target = try trial.select(3)
            _ = try await trial.proposal(target)
            #expect(await trial.classifier.requests.map(\.message.subject) == ["Order 3"])
        }
    }

    @Test func failedDisconnectAndUnavailableLoginBothRevokeConsent() async throws {
        try await Trial.run { trial in
            try await trial.enable()
            await trial.vault.preventDisconnect()
            await #expect(throws: AccountError.keychain) { try await trial.center.disconnect(trial.workspace) }
            #expect(trial.settings.enabledSince == nil)
            #expect(await trial.vault.accounts.isEmpty)
            try await trial.enable()
            let reopened = AccountCenter(
                vault: trial.vault, defaults: trial.defaults, root: trial.root, jevVault: trial.vault,
                classifier: trial.classifier)
            await reopened.open(sampleFile: DraftFile(url: trial.root.appending(path: "sample.json")))
            try #require(reopened.unavailable.contains(.iCloud))
            await #expect(throws: AccountError.keychain) { try await reopened.forgetUnavailable(.iCloud) }
            #expect(await trial.vault.accounts.isEmpty)
            let settings = JevSettings(account: trial.settings.account, defaults: trial.defaults, vault: trial.vault)
            #expect(settings.enabledSince == nil)
        }
    }
}

extension TestWindow {
    fileprivate func openSuggestions() throws {
        try focus(ConversationTable.self)
        try press("A", 0, [.command, .shift])
        try #require(workspace.palette && workspace.step == .suggestions)
    }
}

extension HotkeyTests {
    @Test func findingSuggestionsInCommandsRequiresAFreshReturn() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("k", 40, .command)
            try app.focusPalette()
            workspace.query = "ask delight"
            #expect(workspace.results == [.suggestions])
            try app.press("\r", 36)
            try #require(workspace.step == .suggestions)
            let stale = try #require(workspace.results.first)
            try app.press("\r", 36, repeating: true)
            #expect(workspace.palette && workspace.jevState(for: target) == .ready)
            try app.press("\u{1b}", 53)
            try app.openSuggestions()
            workspace.run(stale)
            #expect(workspace.palette && workspace.jevState(for: target) == .ready)
            #expect(await trial.classifier.requests.isEmpty)
            try app.press("\r", 36)
            _ = try await trial.proposal(target)
            #expect(await trial.classifier.requests.count == 1)
            try #require(workspace.step == .suggestions && workspace.results.count == 4)
            try app.press("\r", 36)
            #expect(workspace.results.count == 4)
            try app.press("\u{1b}", 53)

            try app.focus(ConversationTable.self)
            try app.press("k", 40, .command)
            workspace.query = "suggestions"
            try app.press("\r", 36)
            try app.press("\r", 36, repeating: true)
            try app.press("\r", 36)
            #expect(workspace.step == .suggestions && workspace.results.count == 4)
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette)
        }
    }

    @Test func commandPaletteDoesNotRunTheNextCommandWhenSuggestionsDisappear() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            _ = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("k", 40, .command)
            let index = try #require(workspace.results.firstIndex(of: .suggestions))
            workspace.moveHighlight(by: index)
            try await trial.settings.disable()
            #expect(!workspace.results.contains(.suggestions))
            try app.press("\r", 36)
            #expect(workspace.palette && workspace.step == nil)
            #expect(await trial.classifier.requests.isEmpty)
        }
    }

    @Test func suggestionsAskOnlyOnReturnAndFollowTheEarlierFocusPreview() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let original = try trial.select()
            await trial.provider.addReply()
            await trial.refresh()
            try await trial.enable()
            let thread = try #require(workspace.inbox.selected)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("F", 3, [.command, .shift])
            let preview = workspace.session.mail.focusRow(for: thread)
            try #require(preview.message.id == original.message && preview.newerCount == 1)
            try app.openSuggestions()
            #expect(workspace.paletteOptions.map(\.title) == ["Ask Delight"])
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette)
            #expect(workspace.jevState(for: original) == .ready)
            #expect(workspace.session.mail.focusRow(for: thread) == preview)
            #expect(await trial.classifier.requests.isEmpty)

            await trial.classifier.pause()
            try app.openSuggestions()
            try app.press("\r", 36)
            try #require(workspace.step == .suggestions && workspace.results.isEmpty)
            #expect(workspace.suggestionPreview?.target == original)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            #expect(await trial.classifier.requests.first?.message.id == String(original.message))
            #expect(workspace.jevState(for: original) == .requesting)
            await trial.classifier.resume()
            _ = try await trial.proposal(original)
            #expect(
                workspace.paletteOptions.map(\.title) == ["Remove this message from Focus", "Dismiss Focus suggestion"])
            try app.press("\r", 36)
            #expect(workspace.palette)
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette)
            #expect(workspace.hasJevSuggestion(in: thread, includingLatest: false))
            #expect(workspace.session.mail.focusRow(for: thread) == preview)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func inputDuringTheWaitCannotApproveOrRepeatTheRequest() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            let initial = workspace.session.mail.focusRow(for: thread)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.focusPalette()
            let ask = try #require(workspace.results.first)
            workspace.query = "ask"
            try app.press("\r", 36)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            try #require(workspace.suggestionPreview?.state == .requesting)
            #expect(workspace.suggestionPreview?.subject == "Order 1")
            #expect(workspace.results.isEmpty)
            workspace.run(ask)
            try app.press("\r", 36, repeating: true)
            try app.press("s", 1)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            try #require(workspace.step == .suggestions && workspace.results.isEmpty)
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            try #require(workspace.query.isEmpty && workspace.results.count == 4)
            workspace.run(ask)
            try app.press("\u{f701}", 125, repeating: true)
            try app.press("\r", 36)
            try app.press("\r", 36, repeating: true)
            #expect(workspace.results.count == 4 && workspace.suggestionPreview?.target == target)
            #expect(workspace.session.mail.focusRow(for: thread) == initial)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func escapeLeavesTheRequestRunningWithoutStealingFocus(rejoin: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.focusPalette()
            try app.press("\r", 36)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette && workspace.jevState(for: target) == .requesting)
            #expect(app.window.firstResponder === app.table)
            if rejoin {
                try app.openSuggestions()
                #expect(workspace.suggestionPreview?.state == .requesting)
                try app.press("\r", 36)
                #expect(workspace.results.isEmpty)
            }
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            #expect(workspace.palette == rejoin)
            if !rejoin {
                #expect(app.window.firstResponder === app.table)
                try app.openSuggestions()
            }
            try app.press("\r", 36)
            #expect(workspace.suggestionPreview?.target == target && workspace.results.count == 4)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func openingDuringAutomaticSortingJoinsTheExistingRequest() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            await trial.provider.add()
            await trial.refresh()
            let target = try trial.select(2)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try #require(workspace.suggestionPreview?.state == .requesting)
            try app.press("\r", 36)
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            try app.press("\r", 36)
            #expect(workspace.results.count == 4 && workspace.suggestionPreview?.target == target)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false], [true, false])
    func joinedAutomaticRequestsOfferAnExplicitRetry(timedOut: Bool, escape: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            if timedOut {
                await trial.classifier.fail(.timeout)
            } else {
                await trial.classifier.suggestNoChange()
            }
            await trial.provider.add()
            await trial.refresh()
            let target = try trial.select(2)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try #require(workspace.awaitingSuggestion)
            if escape { try app.press("\u{1b}", 53) }
            await trial.classifier.resume()
            try await trial.wait { workspace.jevState(for: target) != .requesting }
            if escape { try app.openSuggestions() }
            let preview = try #require(workspace.suggestionPreview)
            #expect(preview.target == target && preview.notice != nil)
            if timedOut {
                #expect(preview.notice == workspace.jevProblem)
            } else {
                #expect(preview.state == .unchanged)
            }
            try app.press("\r", 36)
            #expect(workspace.paletteOptions.map(\.title) == ["Ask Delight Again"])
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func aDroppedAutomaticRequestEndsTheWaitWithoutUploadingTheQueuedEmail(escape: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            await trial.provider.add(5)
            await trial.refresh()
            let queued = try await trial.queuedThread()
            workspace.select(queued.id)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try #require(workspace.awaitingSuggestion)
            if escape { try app.press("\u{1b}", 53) }
            await trial.classifier.fail(.rateLimited)
            await trial.classifier.releaseOne()
            try await trial.wait { workspace.jevProblem != nil }
            if escape { try app.openSuggestions() }
            #expect(!workspace.awaitingSuggestion)
            #expect(workspace.suggestionPreview?.target.thread == queued.id)
            #expect(workspace.suggestionPreview?.notice == workspace.jevProblem)
            await trial.classifier.fail(nil)
            await trial.classifier.resume()
            try await trial.wait { workspace.inbox.threads.filter { workspace.hasJevSuggestion(in: $0) }.count == 3 }
            try app.press("\r", 36)
            try #require(workspace.paletteOptions.map(\.title) == ["Ask Delight Again"])
            #expect(await trial.classifier.requests.count == 4)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            _ = try await trial.proposal(MailTarget(thread: queued.id, message: queued.latest.id))
            #expect(workspace.results.count == 4)
            #expect(await trial.classifier.requests.count == 5)
        }
    }

    @Test(arguments: [true, false])
    func anAnswerWhileSearchingCommandsRequiresTheOriginalSelection(changeSelection: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            await trial.provider.add()
            await trial.refresh()
            try await trial.enable()
            await trial.classifier.pause()
            let other = try trial.select(2)
            let target = try trial.select()
            workspace.askJev(target)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("k", 40, .command)
            workspace.query = "suggestions"
            try #require(workspace.results == [.suggestions])
            if changeSelection { workspace.select(other.thread) }
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            #expect(workspace.query == "suggestions" && workspace.step == nil)
            try app.press("\r", 36)
            try app.press("\r", 36)
            if changeSelection {
                #expect(workspace.results.isEmpty && workspace.step == nil)
                #expect(workspace.jevState(for: other) == .ready)
            } else {
                #expect(workspace.suggestionPreview?.target == target && workspace.results.count == 4)
            }
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func anEarlierSuggestionLeavesAskAvailableButUnselectedForTheLatestEmail() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let earlier = try trial.select()
            await trial.provider.addReply()
            await trial.refresh()
            try await trial.enable()
            await trial.classifier.pause()
            workspace.askJev(earlier)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            let latest = try #require(workspace.suggestionPreview?.target)
            try #require(latest != earlier && workspace.highlight == 0)
            let stale = try #require(workspace.results.first)
            await trial.classifier.resume()
            _ = try await trial.proposal(earlier)
            let preview = try #require(workspace.suggestionPreview)
            #expect(preview.target == latest && preview.otherSuggestion)
            #expect(workspace.paletteOptions.map(\.title) == ["Ask Delight"])
            workspace.run(stale)
            try app.press("\r", 36)
            #expect(workspace.jevState(for: latest) == .ready)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func switchingAccountsWhileWaitingKeepsTheAnswerWithItsAccount() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.press("\r", 36)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            try app.press("\u{1b}", 53)
            let other = Workspace()
            other.accounts = trial.center
            trial.center.select(other)
            other.showPalette()
            other.query = "move"
            let commands = other.results
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            #expect(trial.center.current === other && other.query == "move" && other.results == commands)
            #expect(!workspace.palette && other.suggestionPreview == nil)
            trial.center.select(workspace)
            try app.openSuggestions()
            #expect(workspace.results.count == 4 && workspace.suggestionPreview?.target == target)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func aBackgroundAnswerLeavesTheNextCommandAlone() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            await trial.classifier.pause()
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.press("\r", 36)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            try app.press("\u{1b}", 53)
            try app.focus(ConversationTable.self)
            try app.press("v", 9)
            try app.focusPalette()
            workspace.query = "Shopping"
            let choices = workspace.results
            try #require(workspace.step == .move && !choices.isEmpty)
            let responder = app.window.firstResponder
            await trial.classifier.resume()
            _ = try await trial.proposal(target)
            app.host.layoutSubtreeIfNeeded()
            #expect(workspace.step == .move && workspace.query == "Shopping")
            #expect(workspace.results == choices)
            #expect(app.window.firstResponder === responder)
            try app.press("\u{1b}", 53)
            #expect(workspace.step == nil)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func lateAnswersDoNotRetargetTheOpenMenu(changeSelection: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            await trial.provider.add()
            await trial.refresh()
            try await trial.enable()
            await trial.classifier.pause()
            let other = try trial.select(2)
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.press("\r", 36)
            try await trial.wait { await trial.classifier.requests.count == 1 }
            if changeSelection {
                workspace.select(other.thread)
            } else {
                try await trial.settings.disable()
                try await trial.enable()
            }
            await trial.classifier.resume()
            if changeSelection { _ = try await trial.proposal(target) }
            try #require(workspace.results.isEmpty || !workspace.palette)
            try app.press("\r", 36)
            #expect(workspace.jevState(for: other) == .ready)
            #expect(await trial.classifier.requests.count == 1)
            #expect(workspace.inbox.threads.count == 2)
            #expect(workspace.inbox.threads.allSatisfy { workspace.session.mail.focusRow(for: $0).category == nil })
        }
    }

    @Test func suggestionsOfferOneRetryAfterFailureOrNoChange() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            await trial.classifier.fail(.offline)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.press("\r", 36)
            try await trial.wait { workspace.jevProblem != nil }
            try #require(workspace.paletteOptions.map(\.title) == ["Ask Delight Again"])
            #expect(workspace.suggestionPreview?.notice == workspace.jevProblem)
            let failedRetry = try #require(workspace.results.first)
            try app.press("\r", 36)
            #expect(workspace.jevState(for: target) != .requesting)
            #expect(await trial.classifier.requests.count == 1)
            await trial.classifier.fail(nil)
            await trial.classifier.suggestNoChange()
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            try await trial.wait { workspace.jevState(for: target) == .unchanged }
            try #require(workspace.paletteOptions.map(\.title) == ["Ask Delight Again"])
            #expect(workspace.suggestionPreview?.notice != nil)
            workspace.run(failedRetry)
            try app.press("\r", 36)
            #expect(workspace.palette && workspace.jevState(for: target) == .unchanged)
            #expect(await trial.classifier.requests.count == 2)
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette)
        }
    }

    @Test func removingTheLatestMessageDoesNotDefaultToAskingAboutAnEarlierOne() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let earlier = try trial.select()
            await trial.provider.addReply()
            await trial.refresh()
            try await trial.enable()
            let thread = try #require(workspace.inbox.selected)
            let latest = MailTarget(thread: thread.id, message: thread.latest.id)
            workspace.askJev(latest)
            _ = try await trial.proposal(latest)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try #require(workspace.suggestionPreview?.target == latest)
            #expect(workspace.suggestionPreview?.subject == "Order 2")
            try app.press("\u{f701}", 125)
            try app.press("\u{f701}", 125)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            #expect(workspace.session.mail.focusRow(for: thread).message.id == earlier.message)
            try #require(workspace.palette && workspace.suggestionPreview?.target == latest)
            #expect(workspace.suggestionPreview?.subject == "Order 2")
            #expect(workspace.paletteOptions.map(\.title) == ["Categorize as Shopping", "Dismiss category suggestion"])
            try app.press("\u{1b}", 53)
            #expect(!workspace.palette)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(!workspace.session.mail.isInFocus(thread: latest.thread, message: latest.message))
            try app.openSuggestions()
            let preview = try #require(workspace.suggestionPreview)
            #expect(preview.target == earlier)
            #expect(preview.subject == "Order 1")
            #expect(preview.otherSuggestion && preview.notice != nil)
            try app.press("\r", 36)
            #expect(workspace.palette && workspace.jevState(for: earlier) == .ready)
            #expect(await trial.classifier.requests.count == 1)
            try app.press("\u{1b}", 53)
        }
    }

    @Test(arguments: [true, false])
    func approveOneSuggestionDismissTheOtherAndUndo(approveCategory: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            workspace.choose(.allMail)
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            let initial = workspace.session.mail.focusRow(for: thread)
            workspace.askJev(target)
            _ = try await trial.proposal(target)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            let category = ["Categorize as Shopping", "Dismiss category suggestion"]
            let focus = ["Remove this message from Focus", "Dismiss Focus suggestion"]
            try app.openSuggestions()
            #expect(workspace.paletteOptions.map(\.title) == category + focus)
            try app.focusPalette()
            try app.press("\r", 36)
            try #require(workspace.results.count == 4)
            for _ in 0..<(approveCategory ? 2 : 4) { try app.press("\u{f701}", 125) }
            try app.press("\u{f700}", 126)
            #expect(workspace.highlight == (approveCategory ? 0 : 2))
            let stale = try #require(workspace.results.last)
            try app.press("\r", 36)
            try #require(workspace.palette && workspace.step == .suggestions)
            #expect(workspace.suggestionPreview?.target == target)
            let approved = workspace.session.mail.focusRow(for: thread)
            #expect(approved.category == (approveCategory ? "Shopping" : nil))
            #expect(approved.inFocus == approveCategory)
            workspace.run(stale)
            try app.press("\r", 36, repeating: true)
            #expect(workspace.paletteOptions.map(\.title) == (approveCategory ? focus : category))
            try app.press("\r", 36)
            #expect(workspace.palette)
            #expect(workspace.session.mail.focusRow(for: thread) == approved)
            try app.press("\u{f700}", 126)
            try app.press("\r", 36)
            #expect(!workspace.palette)
            #expect(!workspace.hasJevSuggestion(in: thread))
            #expect(workspace.session.mail.focusRow(for: thread) == approved)
            try app.focus(ConversationTable.self)
            try app.press("z", 6, .command)
            #expect(workspace.session.mail.focusRow(for: thread) == initial)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test func approveBothSuggestionsInFocusWithOneShortcut() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.focusPalette()
            try app.press("\r", 36)
            let id = try await trial.proposal(target)
            try #require(workspace.step == .suggestions && workspace.results.count == 4)
            try app.press("\r", 36)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            try #require(workspace.step == .suggestions && workspace.query.isEmpty)
            #expect(workspace.session.mail.focusRow(for: thread).category == "Shopping")
            #expect(
                workspace.jevState(for: target) == .suggested(id, MailSuggestion(category: nil, removeFromFocus: true)))
            try app.press("\r", 36)
            try #require(workspace.palette && workspace.session.mail.focusRow(for: thread).inFocus)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            #expect(!workspace.palette && workspace.step == nil)
            #expect(workspace.inbox.selected == nil)
            #expect(!workspace.session.mail.isInFocus(thread: target.thread, message: target.message))
            #expect(!workspace.hasJevSuggestion(in: thread))
            #expect(await trial.classifier.requests.count == 1)
            try app.press("z", 6, .command)
            #expect(workspace.inbox.selected == thread)
            #expect(workspace.session.mail.focusRow(for: thread).category == "Shopping")
            #expect(workspace.session.mail.isInFocus(thread: target.thread, message: target.message))
        }
    }

    @Test(arguments: [true, false])
    func focusFirstKeepsTheCategoryOnTheOriginalConversation(hasNeighbor: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            if hasNeighbor {
                await trial.provider.add()
                await trial.refresh()
            }
            try await trial.enable()
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            try app.press("\r", 36)
            _ = try await trial.proposal(target)
            try #require(workspace.step == .suggestions && workspace.results.count == 4)
            workspace.query = "remove"
            try app.press("\r", 36)
            let next = workspace.inbox.selected
            #expect((next != nil) == hasNeighbor)
            #expect(next?.id != thread.id)
            try #require(workspace.palette && workspace.suggestionPreview?.target == target)
            #expect(workspace.suggestionPreview?.subject == "Order 1")
            #expect(workspace.query.isEmpty && workspace.results.count == 2)
            try app.press("\r", 36)
            try #require(workspace.palette && workspace.results.count == 2)
            try app.press("\u{f701}", 125)
            try app.press("\r", 36)
            #expect(!workspace.palette && workspace.inbox.selected == next)
            #expect(workspace.session.mail.focusRow(for: thread).category == "Shopping")
            if let next { #expect(workspace.session.mail.focusRow(for: next).category == nil) }
            #expect(!workspace.hasJevSuggestion(in: thread))
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func dismissBothSuggestionsInOneMenu(categoryFirst: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            let initial = workspace.session.mail.focusRow(for: thread)
            workspace.askJev(target)
            _ = try await trial.proposal(target)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            workspace.query = categoryFirst ? "dismiss category" : "dismiss focus"
            try app.press("\r", 36)
            try #require(workspace.palette && workspace.results.count == 2 && workspace.query.isEmpty)
            try app.press("\u{f700}", 126)
            try app.press("\r", 36)
            #expect(!workspace.palette && !workspace.hasJevSuggestion(in: thread))
            #expect(workspace.session.mail.focusRow(for: thread) == initial)
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func continuingReviewRejectsChangedSelectionOrConsent(changeSelection: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            await trial.provider.add(2)
            await trial.refresh()
            try await trial.enable()
            let target = try trial.select()
            let thread = try #require(workspace.inbox.selected)
            workspace.askJev(target)
            _ = try await trial.proposal(target)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            workspace.query = "remove"
            try app.press("\r", 36)
            try #require(workspace.suggestionPreview?.target == target)
            let stale = try #require(workspace.results.first)
            if changeSelection {
                let neighbor = try #require(workspace.inbox.threads.first { $0.id != workspace.inbox.selected?.id })
                workspace.select(neighbor.id)
            } else {
                try await trial.settings.disable()
                try await trial.enable()
            }
            workspace.run(stale)
            try app.press("\r", 36)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(workspace.inbox.threads.allSatisfy { workspace.session.mail.focusRow(for: $0).category == nil })
            #expect(await trial.classifier.requests.count == 1)
        }
    }

    @Test(arguments: [true, false])
    func confirmingAnOldRequestRequiresTheSameSelectionAndConsent(changeSelection: Bool) async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            await trial.provider.add()
            await trial.refresh()
            try await trial.enable()
            let other = try trial.select(2)
            let original = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.openSuggestions()
            if changeSelection {
                workspace.select(other.thread)
            } else {
                try await trial.settings.disable()
                try await trial.enable()
            }
            try app.press("\r", 36)
            #expect(workspace.jevState(for: original) == .ready)
            #expect(workspace.jevState(for: other) == .ready)
            #expect(await trial.classifier.requests.isEmpty)
        }
    }

    @Test func suggestionShortcutRespectsConsentSheetsPalettesSearchAndDrafts() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            let target = try trial.select()
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            try await trial.enable()
            workspace.connection?.disconnected = true
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            workspace.connection?.disconnected = false
            workspace.focusSheetOpen = true
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            workspace.focusSheetOpen = false
            try app.press("k", 40, .command)
            try app.press("A", 0, [.command, .shift])
            #expect(workspace.palette && workspace.step == nil)
            try app.press("\u{1b}", 53)
            try app.press("f", 3, .command)
            try app.focusPalette()
            try app.press("A", 0, [.command, .shift])
            #expect(workspace.session.searching && !workspace.palette)
            workspace.session.searching = false
            try app.focus(ConversationTable.self)
            try app.press("r", 15, .command)
            try app.focus(DraftText.BodyView.self)
            try app.insert("Still writing.")
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            try app.focus(ConversationTable.self)
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            #expect(workspace.editor?.draft.body == "Still writing.")
            #expect(workspace.jevState(for: target) == .ready)
            workspace.run(.fold)
            workspace.run(.settle)
            workspace.choose(.allMail)
            try #require(workspace.inbox.selected?.id == target.thread)
            #expect(workspace.jevState(for: target) == nil)
            try app.press("A", 0, [.command, .shift])
            #expect(!workspace.palette)
            #expect(await trial.classifier.requests.isEmpty)
        }
    }

    @Test func aSuggestionHasNoDefaultKeyAndApprovingSupportsFilingUndo() async throws {
        try await Trial.run { trial in
            let workspace = trial.workspace
            try await trial.enable()
            let target = try trial.select()
            workspace.askJev(target)
            let id = try await trial.proposal(target)
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            try app.focus(ConversationTable.self)
            try app.press("\r", 36)
            let thread = try #require(workspace.inbox.selected)
            #expect(workspace.session.mail.focusRow(for: thread).category == nil)
            #expect(workspace.hasJevSuggestion(in: thread))
            workspace.reviewJev(target, id: id, field: .focus, approve: true)
            #expect(workspace.inbox.selected == nil)
            try app.press("z", 6, .command)
            #expect(workspace.inbox.selected == thread)
            #expect(workspace.session.mail.focusRow(for: thread).inFocus)
        }
    }
}
