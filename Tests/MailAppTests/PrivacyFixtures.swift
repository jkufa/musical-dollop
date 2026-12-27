import AppKit
import MailCore
import Synchronization
import Testing

@testable import MailApp

nonisolated final class RecordingRelay: ImageRelay {
    private let state = Mutex<(sent: [String?], online: Bool)>(([], true))
    private let gate = Mutex<Task<Void, Never>?>(nil)
    private let answered = Mutex(0)
    private let failure = Mutex<any Error>(ImageRelayError.unsent)
    private let image: Data

    init(image: Data) {
        self.image = image
    }

    var fetched: [String] { state.withLock { $0.sent.compactMap(\.self) } }
    var isIdle: Bool { state.withLock { $0.sent.isEmpty } }
    var count: Int { state.withLock { $0.sent.count } }

    func connect(_ online: Bool) { state.withLock { $0.online = online } }
    func fail(with error: any Error) { failure.withLock { $0 = error } }

    func hold() -> AsyncStream<Void>.Continuation {
        let (events, release) = AsyncStream<Void>.makeStream()
        gate.withLock { $0 = Task { for await _ in events { continue } } }
        return release
    }

    func waitForRequest() async throws { try await wait { !isIdle } }

    func waitForAnswer() async throws { try await wait { answered.withLock { $0 } > 0 } }

    private func wait(until isReady: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !isReady() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func carries(_: RemoteImage) -> Bool { true }

    func request(_ image: RemoteImage?, at _: Date) async throws -> RelayReply {
        let online = state.withLock { state in
            state.sent.append(image?.key)
            return state.online
        }
        await gate.withLock { $0 }?.value
        defer { answered.withLock { $0 += 1 } }
        guard online else { throw failure.withLock { $0 } }
        return image == nil ? .refused : .image(self.image)
    }
}

actor MemorySecrets: ImageCacheSecrets {
    private(set) var saved: [String: Data] = [:]
    private(set) var uses = 0
    private var failure: (any Error)?
    private var holds = false
    private var held: CheckedContinuation<Void, Never>?

    func lock(_ locked: Bool) { failure = locked ? ImagePrivacyError.keychain : nil }
    func fail(with error: any Error) { failure = error }
    func hold() { holds = true }

    func waitUntilHeld() async {
        while held == nil { await Task.yield() }
    }

    func resume() {
        holds = false
        held?.resume()
        held = nil
    }

    private func use() throws {
        uses += 1
        if let failure { throw failure }
    }

    func load(_ account: String) async throws -> Data? {
        try use()
        if holds { await withCheckedContinuation { held = $0 } }
        return saved[account]
    }

    func store(_ secret: Data, for account: String) throws {
        try use()
        saved[account] = secret
    }

    func forget(_ account: String) throws {
        try use()
        saved[account] = nil
    }
}

actor PictureMailbox: MailProviderClient {
    private var messages: [RemoteMessage] = []

    init(_ names: String...) {
        messages = names.map { Self.message($0) }
    }

    func deliver(_ name: String, ahead interval: TimeInterval = 0) async throws {
        let second = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down) + 1)
        while Date.now < second { try await Task.sleep(for: .milliseconds(10)) }
        messages.insert(Self.message(name, date: .now + interval), at: 0)
    }

    func replace(_ messages: [RemoteMessage]) { self.messages = messages }

    func inbox(limit _: Int) -> [RemoteMessage] { messages }

    func submit(_: OutgoingMail) { Issue.record("Nothing should be sent.") }

    private static func message(_ name: String, date moment: Date = .now) -> RemoteMessage {
        let raw = """
            From: Field Notes <letters@example.com>
            To: reader@example.org
            Subject: \(name)
            Date: \(moment.formatted(date))
            Message-ID: <\(name)@example.com>
            Content-Type: text/html; charset=utf-8

            <p>Hello from \(name)</p><img src="\(source(name))" alt="\(name)" width="40">
            <img src="https://images.example.com/wf/open?upn=\(name)" alt="">
            """
        return RemoteMessage(id: name, threadID: name, raw: Data(raw.utf8), unread: true)
    }

    private static let date = Date.VerbatimFormatStyle(
        format: """
            \(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \(year: .defaultDigits) \
            \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\
            \(second: .twoDigits) +0000
            """,
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .gregorian))

    nonisolated static func source(_ name: String) -> String { "https://images.example.com/\(name).png" }
}

actor FixtureLogins: AccountSecrets {
    private var logins: [MailProvider: AccountLogin] = [:]
    private var locked = false

    func lock(_ locked: Bool) { self.locked = locked }
    func load(_ provider: MailProvider) -> AccountLogin? { logins[provider] }
    func store(_ login: AccountLogin) { logins[login.identity.provider] = login }
    func forget(_ provider: MailProvider) throws {
        if locked { throw AccountError.keychain }
        logins[provider] = nil
    }
}

@MainActor
struct PrivateMail {
    let relay: RecordingRelay
    let secrets = MemorySecrets()
    let logins = FixtureLogins()
    let mailbox = PictureMailbox("old")
    let login = AccountLogin.apple(address: "reader@example.org", password: "fixture")
    let root = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
    let defaults: UserDefaults
    private let suite = UUID().uuidString

    static func run(_ test: (PrivateMail) async throws -> Void) async throws {
        let mail = try PrivateMail()
        defer {
            mail.defaults.removePersistentDomain(forName: mail.suite)
            do { try FileManager.default.removeItem(at: mail.root) } catch { Issue.record(error) }
        }
        try await test(mail)
    }

    private init() throws {
        relay = RecordingRelay(image: try Self.picture())
        defaults = try #require(UserDefaults(suiteName: suite))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static func picture() throws -> Data {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    var folder: URL { login.identity.directory(under: root).appending(path: "images") }
    var hasCache: Bool { FileManager.default.fileExists(atPath: folder.path) }

    func center(
        relayed: Bool = true, roundSize: Int = 4,
        direct: PreviewImages.DirectLoad? = { _, _ in [:] }
    ) async -> AccountCenter {
        let schedule = FetchSchedule(
            delay: .milliseconds(1)...(.milliseconds(1)), spacing: .zero...(.milliseconds(1)), roundSize: roundSize,
            retries: [.milliseconds(1)])
        let support =
            relayed
            ? ImageSupport(
                preview: PreviewImages(
                    relay: relay, schedule: schedule, note: "Test relay.", secrets: secrets, direct: direct))
            : ImageSupport(secrets: secrets)
        let client = mailbox
        let center = AccountCenter(
            vault: logins, defaults: defaults, root: root, images: support, clientFactory: { _ in client })
        await center.open(sampleFile: DraftFile(url: root.appending(path: "sample.json")))
        return center
    }

    func connect(_ center: AccountCenter) async throws -> Workspace {
        try await center.install(login, connect: true)
        return try #require(center.connected[.personal])
    }

    func refresh(_ workspace: Workspace) async {
        workspace.refreshMail()
        await workspace.connection?.refreshTask?.value
        await workspace.privacy.settle()
    }

    func message(_ name: String, in workspace: Workspace) throws -> MailMessage {
        try #require(workspace.receivedThreads.first { $0.subject == name }?.latest)
    }

    func shown(_ name: String, in workspace: Workspace, remote: Bool = false) async throws -> [Int] {
        let services = workspace.privacy.services(
            for: try message(name, in: workspace),
            base: ReaderServices(load: { _, _, remote in
                #expect(!remote)
                return [:]
            }))
        return await services.load([PictureMailbox.source(name)], [:], remote).keys.sorted()
    }

    func outcome(_ name: String, in workspace: Workspace) async throws -> ImageNotice.Outcome? {
        await workspace.privacy.notice(for: try message(name, in: workspace))?.outcome
    }
}
