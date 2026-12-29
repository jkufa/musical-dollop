import Foundation
import Testing

@testable import MailApp
@testable import MailCore

private actor RuleVault: AccountSecrets, JevSecrets {
    func load(_: MailProvider) -> AccountLogin? { nil }
    func store(_: AccountLogin) throws { try Task.checkCancellation() }
    func forget(_: MailProvider) throws { try Task.checkCancellation() }
    func load(_: String) -> String? { nil }
    func store(_: String, for _: String) throws { try Task.checkCancellation() }
    func forget(_: String) throws { try Task.checkCancellation() }
}

actor RuleInbox: MailProviderClient {
    private var page: [RemoteMessage] = []

    init(_ subjects: [String]) { page = subjects.enumerated().map { Self.email($0.offset + 1, $0.element) }.reversed() }

    static func email(_ number: Int, _ subject: String, from address: String = RuleTrial.jobs, date: Date? = nil)
        -> RemoteMessage
    {
        let raw =
            "From: LinkedIn <\(address)>\r\nTo: reader@example.com\r\nSubject: \(subject)\r\n"
            + "Message-ID: <rule-\(number)@example.org>\r\nContent-Type: text/plain\r\n\r\nSynthetic text."
        let date = date ?? .now.addingTimeInterval(TimeInterval(number - 100))
        return RemoteMessage(
            id: "42:\(number)", threadID: "rule-\(number)", raw: Data(raw.utf8), unread: true, date: date)
    }

    func add(_ subject: String, from address: String = RuleTrial.jobs) {
        page.insert(Self.email(page.count + 1, subject, from: address, date: .now), at: 0)
    }

    func inbox(limit: Int) -> [RemoteMessage] { Array(page.prefix(limit)) }
    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
}

actor RuleClassifier: FocusClassifier {
    private(set) var requests: [FocusRequest] = []
    private var suspended = false
    private var calls: [CheckedContinuation<Void, Never>] = []

    func pause() { suspended = true }
    func resume() {
        suspended = false
        for call in calls { call.resume() }
        calls.removeAll()
    }

    func classify(_ request: FocusRequest) async -> FocusPrediction {
        requests.append(request)
        if suspended { await withCheckedContinuation { calls.append($0) } }
        return FocusPrediction(category: "Shopping", importance: 0.01)
    }
}

@MainActor
struct RuleTrial {
    nonisolated static let jobs = "jobs-noreply@linkedin.com"
    nonisolated static let first = "12 new jobs matching your profile"
    nonisolated static let next = "17 new jobs matching your profile"

    let center: AccountCenter
    let workspace: Workspace
    let other: Workspace
    let inbox: RuleInbox
    let otherInbox: RuleInbox
    let classifier: RuleClassifier
    private let defaults: UserDefaults
    private let root: URL

    static func run(_ subjects: [String] = [first], _ operation: (RuleTrial) async throws -> Void) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let root = URL.currentDirectory().appending(path: ".local/tests/" + domain)
        let classifier = RuleClassifier()
        defer {
            defaults.removePersistentDomain(forName: domain)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let center = center(defaults: defaults, root: root, classifier: classifier)
        let (inbox, otherInbox) = (RuleInbox(subjects), RuleInbox(subjects))
        try await center.install(google(), connect: true, client: otherInbox)
        try await center.install(apple, connect: true, client: inbox)
        let trial = RuleTrial(
            center: center, workspace: try #require(center.connected[.personal]),
            other: try #require(center.connected[.work]), inbox: inbox, otherInbox: otherInbox,
            classifier: classifier, defaults: defaults, root: root)
        let result: Result<Void, any Error>
        do { result = .success(try await operation(trial)) } catch { result = .failure(error) }
        await classifier.resume()
        try result.get()
    }

    private static func center(defaults: UserDefaults, root: URL, classifier: RuleClassifier) -> AccountCenter {
        let vault = RuleVault()
        return AccountCenter(vault: vault, defaults: defaults, root: root, jevVault: vault, classifier: classifier)
    }

    private static var apple: AccountLogin { .apple(address: "reader@example.com", password: UUID().uuidString) }

    private static func google() throws -> AccountLogin {
        let fixture = """
            {"address":"reader@example.org","client":{"client_id":"fixture","client_secret":"fixture"},
            "refreshToken":"fixture"}
            """
        return try .google(JSONDecoder().decode(GmailCredentials.self, from: Data(fixture.utf8)))
    }

    func relaunch() async throws -> Workspace {
        let center = Self.center(defaults: defaults, root: root, classifier: classifier)
        try await center.install(Self.apple, connect: false, client: inbox)
        return try #require(center.connected[.personal])
    }

    func refresh(_ workspace: Workspace? = nil) async {
        let workspace = workspace ?? self.workspace
        workspace.refreshMail()
        await workspace.connection?.refreshTask?.value
        #expect(workspace.connection?.problem == nil)
    }

    func receive(_ subject: String, from address: String = jobs) async {
        await inbox.add(subject, from: address)
        await refresh()
    }

    func wait(
        in sheet: RuleSheetWindow? = nil, sourceLocation: SourceLocation = #_sourceLocation,
        for condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        var turns = 0
        while !(await condition()) && (turns < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline) {
            try await Task.sleep(for: .milliseconds(2))
            RunLoop.letSwiftUIApplyPendingState()
            turns += 1
        }
        let met = await condition()
        try #require(met, "\(sheet?.summary ?? "Timed out")", sourceLocation: sourceLocation)
    }
}

@MainActor
extension RunLoop {
    static let minimumTurnsBeforeTimeout = 20

    static func letSwiftUIApplyPendingState() { CFRunLoopRunInMode(.defaultMode, 0.01, false) }
}

@MainActor
final class RestartingRunLoop {
    enum Failure: Error { case startedInsideAnotherLoop }
    private enum State { case starting, serving, ended }

    private let startLimit: CFTimeInterval
    private let limit: CFTimeInterval
    private var state = State.starting

    init(startLimit: CFTimeInterval = 10, limit: CFTimeInterval = 300) {
        self.startLimit = startLimit
        self.limit = limit
    }

    func start() async throws {
        await withCheckedContinuation { started in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                started.resume()
                self.run(while: .starting, for: self.startLimit)
                self.run(while: .serving, for: self.limit)
                self.state = .ended
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        guard state == .starting else { throw Failure.startedInsideAnotherLoop }
        move(to: .serving)
    }

    func finish() -> Bool {
        guard state == .serving else { return false }
        move(to: .ended)
        return true
    }

    private func move(to next: State) {
        state = next
        CFRunLoopStop(CFRunLoopGetMain())
    }

    private func run(while expected: State, for limit: CFTimeInterval) {
        let deadline = CFAbsoluteTimeGetCurrent() + limit
        var result = CFRunLoopRunResult.stopped
        while state == expected && result == .stopped {
            result = CFRunLoopRunInMode(.defaultMode, max(0, deadline - CFAbsoluteTimeGetCurrent()), false)
        }
    }
}

struct RestartsStoppedRunLoop: SuiteTrait, TestScoping {
    private let timeForLateEvents = Duration.seconds(1)

    func provideScope(
        for _: Test, testCase _: Test.Case?, performing tests: @Sendable () async throws -> Void
    ) async throws {
        let loop = await RestartingRunLoop()
        try await loop.start()
        let result: Result<Void, any Error>
        do {
            try await tests()
            result = .success(try await Task.sleep(for: timeForLateEvents))
        } catch { result = .failure(error) }
        let servedToTheEnd = await loop.finish()
        #expect(servedToTheEnd, "The tests outlasted their run loop")
        try result.get()
    }
}

extension Trait where Self == RestartsStoppedRunLoop {
    static var restartsStoppedRunLoop: Self { Self() }
}

@MainActor
extension Workspace {
    func thread(_ subject: String) throws -> MailThread {
        try #require(session.mail.cachedThreads.first { $0.subject == subject }, "Missing \(subject)")
    }

    func inFocus(_ subject: String) throws -> Bool {
        let thread = try thread(subject)
        return session.mail.isInFocus(thread: thread.id, message: thread.latest.id)
    }

    func category(_ subject: String) throws -> String? { session.mail.category(for: try thread(subject).id) }

    func offer(_ subject: String) throws -> RuleOffer {
        let thread = try thread(subject)
        return RuleOffer(target: MailTarget(thread: thread.id, message: thread.latest.id))
    }

    func preset(_ kind: MailKind) throws -> MailRule { try #require(MailRule.preset(kind)) }
}
