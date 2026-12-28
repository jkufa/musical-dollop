import CryptoKit
import Foundation

public enum Protection: String, Codable, CaseIterable, Sendable {
    case background
    case strict
}

public struct ImageSummary: Codable, Equatable, Sendable {
    public var ready: Int
    public var waiting: Int
    public var unavailable: Int
    public var trackers: Int
    public var personal: Int
    public var omitted: Int

    public init() {
        (ready, waiting, unavailable, trackers, personal, omitted) = (0, 0, 0, 0, 0, 0)
    }

    public init(_ html: ReaderHTML, policy: ImagePolicy) {
        self.init(html, decisions: policy.decisions(for: html))
    }

    init(_ html: ReaderHTML, decisions: [String: ImageDecision]) {
        self.init()
        trackers = decisions.values.count { $0 == .tracker }
        personal = decisions.values.count { $0 == .personal }
        unavailable = decisions.count - trackers - personal
        omitted = html.omittedImages
    }

    @concurrent
    public static func inspect(_ message: MailMessage, recipients: [String]) async -> ImageSummary? {
        message.imageMarkup.map { html in
            ImageSummary(html, policy: ImagePolicy(recipients: recipients).recognizing(message.deliveredTo))
        }
    }

    public var isEmpty: Bool { ready + waiting + unavailable + trackers + personal == 0 }
}

public struct ImageReport: Equatable, Sendable {
    public enum Progress: Sendable {
        case unscheduled
        case fetching
        case retrying
        case finished
        case skipped
    }

    public let summary: ImageSummary
    public let progress: Progress
}

public final class PrivateImages: Sendable {
    package typealias Pause = @Sendable (ClosedRange<Duration>, ContinuousClock.Instant) async throws -> Void
    @_spi(Pacing) public enum Pacing: Sendable {
        case timed(@Sendable (ClosedRange<Duration>, ContinuousClock.Instant) async throws -> Void)
        case released
    }
    typealias Render =
        @Sendable (
            [String], [String: Data], @escaping @Sendable (String, Int) async -> Data?
        ) async -> [Int: ReaderImage]

    public struct Home: Sendable {
        let account: String
        let folder: URL
        let secrets: any ImageCacheSecrets

        public init(account: String, folder: URL, secrets: any ImageCacheSecrets) {
            self.account = account
            self.folder = folder
            self.secrets = secrets
        }
    }

    public let changes: AsyncStream<Void>
    private let change: AsyncStream<Void>.Continuation
    private let shelf: ImageShelf
    private let storage: any ImageStorage
    private let dispatcher: ImageDispatcher
    private let relay: (any ImageRelay)?
    private let pendingLimit: Int
    private let now: @Sendable () -> Date
    private let home: Home?

    @_spi(Pacing)
    public convenience init(
        recipients: [String], relay: any ImageRelay, protection: Protection = .background,
        schedule: FetchSchedule = FetchSchedule(), limits: CacheLimits = CacheLimits(),
        now: @escaping @Sendable () -> Date = { .now }, pacing: Pacing? = nil
    ) {
        self.init(
            shelf: ImageShelf(
                protection: protection, policy: ImagePolicy(recipients: recipients), index: ImageIndex(),
                limits: limits, at: .now),
            relay: relay, schedule: schedule, now: now, pacing: pacing ?? .timed(Self.wait), storage: MemoryImages(),
            home: nil)
    }

    private init(
        shelf: ImageShelf, relay: (any ImageRelay)?, schedule: FetchSchedule, now: @escaping @Sendable () -> Date,
        pacing: Pacing, storage: any ImageStorage, home: Home?
    ) {
        let (changes, change) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.changes = changes
        self.change = change
        self.relay = relay
        self.storage = storage
        self.home = home
        self.now = now
        self.shelf = shelf
        dispatcher = ImageDispatcher(
            relay: relay, schedule: schedule, shelf: shelf, storage: storage, now: now, pacing: pacing,
            changed: { change.yield() })
        pendingLimit = schedule.pendingLimit
    }

    deinit {
        shelf.close()
        change.finish()
    }

    @concurrent
    public static func open(
        _ home: Home, isNew: Bool = false, covered: Date? = nil, recipients: [String], relay: (any ImageRelay)?,
        schedule: FetchSchedule = FetchSchedule(), limits: CacheLimits = CacheLimits()
    ) async throws -> PrivateImages {
        try await open(
            home, isNew: isNew, covered: covered, recipients: recipients, relay: relay, schedule: schedule,
            limits: limits, now: { .now }, pacing: .timed(wait))
    }

    @concurrent
    @_spi(Pacing)
    public static func open(
        _ home: Home, isNew: Bool = false, covered: Date? = nil, recipients: [String], relay: (any ImageRelay)?,
        schedule: FetchSchedule = FetchSchedule(), limits: CacheLimits = CacheLimits(),
        now: @escaping @Sendable () -> Date, pacing: Pacing
    ) async throws -> PrivateImages {
        try await FolderLease.inTurn(for: home.folder) {
            let found = try await home.secrets.load(home.account)
            let saved = found.flatMap { $0.count == SealedImages.secretBytes ? $0 : nil }
            let secret = saved ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            if found != saved { try await home.secrets.forget(home.account) }
            if saved == nil { try await home.secrets.store(secret, for: home.account) }
            let storage = try SealedImages(folder: home.folder, secret: secret, account: home.account)
            let restored = try storage.restore()
            let startsEmpty = isNew && found == nil && restored.isEmpty
            let index =
                restored.index
                ?? ImageIndex(mail: startsEmpty ? MailLedger() : .recovering(after: covered, at: now()))
            let shelf = ImageShelf(
                protection: .background, policy: ImagePolicy(recipients: recipients), index: index, limits: limits,
                at: now())
            let images = PrivateImages(
                shelf: shelf, relay: relay, schedule: schedule, now: now, pacing: pacing, storage: storage, home: home)
            try storage.keep(shelf.snapshot.index)
            return images
        }
    }

    @concurrent
    public static func erase(_ home: Home) async throws {
        try await FolderLease.inTurn(for: home.folder) {
            try await remove(home) { try SealedImages.remove(home.folder) }
        }
    }

    private static func remove(_ home: Home, files: () throws -> Void) async throws {
        let removal = Result { try files() }
        try await home.secrets.forget(home.account)
        try removal.get()
    }

    public var protection: Protection { shelf.protection }

    @concurrent
    public func sync(_ threads: [MailThread], at moment: Date? = nil) async {
        let messages = threads.flatMap { $0.messages.reversed() }
        shelf.learn(Set(messages.compactMap(\.deliveredTo)))
        guard relay != nil else { return await dispatcher.resume(epoch: shelf.expire(at: now())) }
        let (policy, epoch) = shelf.rules
        let arrivals = arrivals(of: messages)
        let cutoff = moment ?? now()
        let due = shelf.due(arrivals, at: now(), epoch: epoch)
        for (message, arrival) in zip(messages, arrivals) where due.contains(arrival.token) && arrival.hasMarkup {
            guard arrival.date.map({ $0 <= cutoff }) ?? true else { continue }
            guard !Task.isCancelled, shelf.epoch == epoch else { break }
            guard shelf.canUse(arrival, at: now(), limit: pendingLimit) else { continue }
            let images = message.imageMarkup.map { html in
                wanted(in: html, policy: policy.recognizing(message.deliveredTo))
            }
            await fetch(images ?? [], for: arrival, epoch: epoch)
        }
        await dispatcher.resume(epoch: epoch)
    }

    @concurrent
    public func skip(existing threads: [MailThread], since moment: Date? = nil) async throws {
        let messages = threads.flatMap(\.messages)
        shelf.learn(Set(messages.compactMap(\.deliveredTo)))
        let date = now()
        guard let epoch = shelf.skip(arrivals(of: messages), since: moment ?? date, at: date) else {
            throw CancellationError()
        }
        try await dispatcher.saveBaseline(epoch: epoch)
        change.yield()
    }

    public static func latestDate(in threads: [MailThread], by date: Date) -> Date? {
        threads.flatMap(\.messages).compactMap(\.order?.date).filter { $0 <= date }.max()
    }

    private func arrivals(of messages: [MailMessage]) -> [MailLedger.Arrival] {
        let copies = messages.map(arrival)
        let dates = Dictionary(grouping: copies, by: \.token).mapValues { copies in
            copies.map { $0.date ?? .distantPast }
        }
        return copies.map { copy in
            MailLedger.Arrival(
                token: copy.token, date: dates[copy.token]?.max(), oldest: dates[copy.token]?.min(),
                hasMarkup: copy.hasMarkup)
        }
    }

    private func arrival(_ message: MailMessage) -> MailLedger.Arrival {
        MailLedger.Arrival(
            token: storage.name(for: "mail " + message.imageToken), date: message.order?.date,
            hasMarkup: message.hasMarkup)
    }

    @concurrent
    @_spi(Pacing)
    public func receive(_ html: ReaderHTML) async {
        await receive([html])
    }

    @concurrent
    @_spi(Pacing)
    public func receive(_ delivery: [ReaderHTML]) async {
        let (policy, epoch) = shelf.rules
        let images = delivery.flatMap { wanted(in: $0, policy: policy) }
        await fetch(images, for: nil, epoch: epoch)
        await dispatcher.resume(epoch: epoch)
    }

    private func wanted(in html: ReaderHTML, policy: ImagePolicy) -> [RemoteImage] {
        guard let relay else { return [] }
        let decisions = policy.decisions(for: html)
        return html.images.compactMap(RemoteImage.init).filter { decisions[$0.key] == .fetch && relay.carries($0) }
    }

    private func fetch(_ wanted: [RemoteImage], for mail: MailLedger.Arrival?, epoch: Int) async {
        let named = wanted.map { (name: storage.name(for: $0.key), image: $0) }
        let new = shelf.reserve(named.map(\.name), for: mail, at: now(), limit: pendingLimit, epoch: epoch)
        var remaining = new
        await dispatcher.enqueue(named.filter { remaining.remove($0.name) != nil }, epoch: epoch)
    }

    public func open(_ sources: [String], inline: [String: Data]) async -> [Int: ReaderImage] {
        await open(sources, inline: inline) { await ReaderImages.load($0, inline: $1, remote: $2) }
    }

    @concurrent
    func open(_ sources: [String], inline: [String: Data], render: Render) async -> [Int: ReaderImage] {
        let names = Dictionary(
            sources.compactMap { source -> (String, String)? in
                guard let url = ReaderImages.remoteURL(source), let image = RemoteImage(source) else { return nil }
                return (url, storage.name(for: image.key))
            }, uniquingKeysWith: { first, _ in first })
        if let (stored, era) = shelf.stored(Set(names.values), at: now()) {
            let images = await render(sources, inline) { [storage, shelf, change] url, limit in
                guard let name = names[url], stored.contains(name) else { return nil }
                guard let data = storage.read(name) else {
                    if shelf.markUnreadable(name, era: era) { change.yield() }
                    return nil
                }
                return data.count <= limit ? data : nil
            }
            if shelf.era == era { return images }
        }
        return await ReaderImages.load(sources, inline: inline, allowRemote: false)
    }

    @concurrent
    public func summary(for html: ReaderHTML) async -> ImageSummary { summary(for: html, recipient: nil) }

    @concurrent
    public func report(for message: MailMessage) async -> ImageReport? {
        guard let html = message.imageMarkup else { return nil }
        let summary = summary(for: html, recipient: message.deliveredTo)
        let progress: ImageReport.Progress =
            switch shelf.standing(of: arrival(message)) {
            case _ where summary.waiting > 0: .fetching
            case .retrying: .retrying
            case .finished: .finished
            case .skipped: .skipped
            case .started, nil: .unscheduled
            }
        return ImageReport(summary: summary, progress: progress)
    }

    private func summary(for html: ReaderHTML, recipient: String?) -> ImageSummary {
        let policy = shelf.policy.recognizing(recipient)
        let decisions = policy.decisions(for: html)
        var summary = ImageSummary(html, decisions: decisions)
        func states(_ decision: ImageDecision) -> [ImageShelf.ImageState] {
            shelf.states(for: decisions.filter { $0.value == decision }.map { storage.name(for: $0.key) }, at: now())
        }
        let saved = states(.personal).count { $0 == .ready }
        summary.personal -= saved
        let states = states(.fetch)
        summary.ready = saved + states.count { $0 == .ready }
        summary.waiting = states.count { $0 == .waiting }
        summary.unavailable = states.count { $0 == .missing }
        return summary
    }

    public func recognize(recipients: [String]) {
        shelf.recognize(ImagePolicy(recipients: recipients))
    }

    @_spi(Pacing)
    public nonisolated(nonsending) func protect(_ protection: Protection) async {
        if shelf.protect(protection) { await dispatcher.stop(erasing: true) }
    }

    @_spi(Pacing)
    public nonisolated(nonsending) func erase() async {
        if shelf.erase() { await dispatcher.stop(erasing: true) }
    }

    public func halt() { shelf.retire() }

    public nonisolated(nonsending) func close() async {
        shelf.close()
        await dispatcher.stop(erasing: false)
        change.finish()
    }

    public nonisolated(nonsending) func retire() async throws {
        shelf.retire()
        await dispatcher.stop(erasing: false)
        change.finish()
        guard let home else { return }
        try await FolderLease.inTurn(for: home.folder) { [storage] in
            try storage.confirm()
            try await Self.remove(home) { try storage.remove() }
        }
    }

    @_spi(Pacing)
    public func releaseRound() async {
        await dispatcher.releaseRound()
    }

    public func settle() async {
        await dispatcher.settle()
    }

    private static let wait: Pause = { range, start in
        let delay = range.lowerBound + (range.upperBound - range.lowerBound) * Double.random(in: 0...1)
        try await Task.sleep(until: start + delay, clock: .continuous)
    }
}

extension MailMessage {
    package var imageToken: String { remoteID ?? "local-\(id)" }

    var hasMarkup: Bool { if case .html = body { true } else { false } }

    var imageMarkup: ReaderHTML? {
        guard case .html(let markup) = body else { return nil }
        return ReaderHTML.prepare(markup)
    }
}
