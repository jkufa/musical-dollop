import Foundation
import MailCore
import Observation

@Observable
final class MailPrivacy {
    struct Storage {
        let defaults: UserDefaults
        let account: String
        let folder: URL

        fileprivate var modeKey: String { "images.mode." + account }
        fileprivate var cacheKey: String { "images.mayHoldCache." + account }
        fileprivate var coveredKey: String { "images.coveredUntil." + account }
        fileprivate var linksKey: String { "links.keepTracking." + account }
    }

    private(set) var mode = ImageMode.ask
    private(set) var changing = false
    private(set) var problem: String?
    private(set) var revision = 0
    var cleansLinks = true {
        didSet { storage.map { $0.defaults.set(!cleansLinks, forKey: $0.linksKey) } }
    }

    private let support: ImageSupport
    private let storage: Storage?
    private var recipients: [String]
    private var direct: [String: ImageNotice.DirectLoad] = [:]
    private var images: PrivateImages?
    @ObservationIgnored private var directLoads: [UUID: Task<[Int: ReaderImage], Never>] = [:]
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var lastChange: Task<Void, any Error>?
    @ObservationIgnored private var choices = 0
    @ObservationIgnored private var leaving = false
    @ObservationIgnored private var departing: PrivateImages?

    init(support: ImageSupport = ImageSupport(), storage: Storage? = nil, recipients: [String] = []) {
        self.support = support
        self.storage = storage
        self.recipients = recipients
        guard let storage else { return }
        mode = storage.defaults.string(forKey: storage.modeKey).flatMap(ImageMode.init) ?? .ask
        cleansLinks = !storage.defaults.bool(forKey: storage.linksKey)
    }

    deinit {
        listener?.cancel()
        directLoads.values.forEach { $0.cancel() }
    }

    var offersBackground: Bool { support.relay != nil && storage != nil }
    var offersDirect: Bool { support.loadsDirectly }
    var relayNote: String? { support.note }

    private var home: PrivateImages.Home? {
        storage.map { PrivateImages.Home(account: $0.account, folder: $0.folder, secrets: support.secrets) }
    }

    private var mayHoldCache: Bool {
        get { storage.map { $0.defaults.bool(forKey: $0.cacheKey) } ?? false }
        set { storage.map { $0.defaults.set(newValue, forKey: $0.cacheKey) } }
    }

    private var covered: Date {
        get { storage?.defaults.object(forKey: storage?.coveredKey ?? "") as? Date ?? .distantPast }
        set { storage.map { $0.defaults.set(newValue, forKey: $0.coveredKey) } }
    }

    func start() {
        guard !leaving else { return }
        guard mode == .background else { return cleanUp() }
        enqueueUnlessChanged { privacy in try await privacy.open() }
    }

    func received(_ threads: [MailThread]) {
        guard !leaving else { return }
        guard mode == .background || changing else { return cleanUp() }
        enqueueUnlessChanged { privacy in
            guard privacy.mode == .background else { return }
            if privacy.images == nil { try await privacy.open() }
            let now = Date.now
            privacy.cover(threads, at: now)
            await privacy.images?.sync(threads, at: now)
        }
    }

    private func cover(_ threads: [MailThread], at date: Date) {
        guard let latest = PrivateImages.latestDate(in: threads, by: date) else { return }
        if latest > covered || covered > date + 86_400 { covered = latest }
    }

    func recognize(_ recipients: [String]) {
        guard recipients != self.recipients else { return }
        self.recipients = recipients
        images?.recognize(recipients: recipients)
        revision += 1
    }

    func choose(_ mode: ImageMode, existing: [MailThread] = [], includingExisting: Bool = false) async {
        guard !leaving, mode != self.mode || changing else { return }
        choices += 1
        let (choice, chosen) = (choices, Date.now)
        changing = true
        problem = nil
        do {
            if mode == .background {
                try await enqueue { privacy in
                    try await privacy.turnOn(
                        choice: choice, at: chosen, existing: existing, includingExisting: includingExisting)
                }.value
            } else {
                save(mode)
                try await release()?.value
            }
        } catch {
            guard choice == choices else { return }
            problem = mode == .background ? "Couldn’t turn on private images. Nothing changed." : Self.removalProblem
        }
        if choice == choices { changing = false }
    }

    func leave() {
        guard !leaving else { return }
        leaving = true
        choices += 1
        changing = false
        stopDirectLoads()
        departing = detach()
    }

    func discard() async throws {
        leave()
        let retiring = departing
        departing = nil
        guard retiring != nil || mayHoldCache else { return }
        do { try await enqueue { privacy in try await privacy.removeCache(retiring) }.value } catch {
            throw ImagePrivacyError.removal
        }
    }

    func forget() {
        if mode == .background { save(.ask) }
    }

    func stay() {
        let closing = departing
        (leaving, departing) = (false, nil)
        if let closing { enqueue { _ in await closing.close() } }
        start()
    }

    func settleChanges() async { _ = await lastChange?.result }

    func settle() async {
        await settleChanges()
        await images?.settle()
    }

    private func turnOn(
        choice: Int, at chosen: Date, existing: [MailThread], includingExisting: Bool
    ) async throws {
        guard let home, support.relay != nil else { throw ImagePrivacyError.keychain }
        func confirm() throws {
            if choice != choices { throw CancellationError() }
        }
        try confirm()
        let since = max(chosen, covered)
        if images != nil || mayHoldCache { try await removeCache(detach()) }
        try confirm()
        mayHoldCache = true
        do {
            let opened = try await cache(at: home, isNew: true)
            if !includingExisting { try await opened.skip(existing: existing, since: since) }
            guard choice == choices else { return await opened.close() }
            adopt(opened)
        } catch {
            try await removeCache(nil)
            throw error
        }
        save(.background)
        if includingExisting { received(existing) }
    }

    private func open() async throws {
        guard let home, mode == .background, images == nil else { return }
        let choice = choices
        mayHoldCache = true
        do {
            let opened = try await cache(at: home, isNew: false)
            guard choice == choices else { return await opened.close() }
            adopt(opened)
        } catch {
            if choice == choices {
                problem = "Couldn’t open saved images. Delight will try again after the next mail check."
            }
            throw error
        }
    }

    private func cache(at home: PrivateImages.Home, isNew: Bool) async throws -> PrivateImages {
        try await PrivateImages.open(
            home, isNew: isNew, covered: covered, recipients: recipients, relay: support.relay,
            schedule: support.schedule)
    }

    private func adopt(_ opened: PrivateImages) {
        opened.recognize(recipients: recipients)
        images = opened
        problem = nil
        revision += 1
        listener?.cancel()
        listener = Task { [weak self, changes = opened.changes] in
            for await _ in changes { self?.revision += 1 }
        }
    }

    private func detach() -> PrivateImages? {
        let detached = images
        detached?.halt()
        images = nil
        listener?.cancel()
        listener = nil
        revision += 1
        return detached
    }

    private func release() -> Task<Void, any Error>? {
        let retiring = detach()
        guard retiring != nil || mayHoldCache else { return nil }
        return enqueue { privacy in try await privacy.removeCache(retiring) }
    }

    private static let removalProblem =
        "Couldn’t remove saved images. Delight will try again after the next mail check."

    private func cleanUp() {
        guard mayHoldCache, !changing else { return }
        enqueueUnlessChanged { privacy in
            guard privacy.mayHoldCache else { return }
            do {
                try await privacy.removeCache(nil)
                privacy.problem = nil
            } catch { privacy.problem = Self.removalProblem }
        }
    }

    private func removeCache(_ opened: PrivateImages?) async throws {
        guard let home else { return }
        if let opened { try await opened.retire() } else { try await PrivateImages.erase(home) }
        mayHoldCache = false
    }

    private func save(_ mode: ImageMode) {
        self.mode = mode
        if mode != .ask { stopDirectLoads() }
        storage.map { $0.defaults.set(mode.rawValue, forKey: $0.modeKey) }
    }

    private func stopDirectLoads() {
        directLoads.values.forEach { $0.cancel() }
    }

    private func enqueueUnlessChanged(_ change: @escaping (MailPrivacy) async throws -> Void) {
        enqueue { [choices] privacy in
            if choices == privacy.choices { try await change(privacy) }
        }
    }

    @discardableResult
    private func enqueue(_ change: @escaping (MailPrivacy) async throws -> Void) -> Task<Void, any Error> {
        let previous = lastChange
        let next = Task { [weak self] in
            _ = await previous?.result
            guard let self else { throw CancellationError() }
            try await change(self)
        }
        lastChange = next
        return next
    }
}

extension MailPrivacy {
    func services(for message: MailMessage, base: ReaderServices) -> ReaderServices {
        ReaderServices(
            open: { [weak self] url in self?.open(url, with: base) },
            load: { [weak self] sources, inline, remote in
                guard let self else { return await base.load(sources, inline, false) }
                guard remote else { return await saved(sources, inline: inline, base: base) }
                return await load(sources, inline: inline, for: message.imageToken, base: base)
            },
            access: mode == .ask && !offersDirect ? .never : mode, revision: revision)
    }

    private func open(_ url: URL, with base: ReaderServices) {
        let destination = cleansLinks ? LinkCleaner.clean(url) : url
        if support.isPreview { support.openLink?(destination) } else { base.open(destination) }
    }

    private func saved(
        _ sources: [String], inline: [String: Data], base: ReaderServices
    ) async -> [Int: ReaderImage] {
        if mode == .background, let images { return await images.open(sources, inline: inline) }
        return await base.load(sources, inline, false)
    }

    private func load(
        _ sources: [String], inline: [String: Data], for message: String, base: ReaderServices
    ) async -> [Int: ReaderImage] {
        guard mode == .ask, offersDirect, !leaving else {
            return await saved(sources, inline: inline, base: base)
        }
        let request = Task { [support] in
            guard !Task.isCancelled else { return [Int: ReaderImage]() }
            if let direct = support.direct { return await direct(sources, inline) }
            return await base.load(sources, inline, true)
        }
        let id = UUID()
        directLoads[id] = request
        direct[message] = direct[message] ?? .requested
        let loaded = await withTaskCancellationHandler {
            await request.value
        } onCancel: {
            request.cancel()
        }
        directLoads[id] = nil
        guard !request.isCancelled else { return [:] }
        if loaded.keys.contains(where: { RemoteImage(sources[$0]) != nil }) { direct[message] = .loaded }
        return loaded
    }

    struct NoticeKey: Equatable {
        let message: String
        let body: MessageBody
        let mode: ImageMode
        let revision: Int
        let direct: ImageNotice.DirectLoad?
        let problem: String?
    }

    func noticeKey(for message: MailMessage) -> NoticeKey {
        NoticeKey(
            message: message.imageToken, body: message.body, mode: mode, revision: revision,
            direct: direct[message.imageToken], problem: problem)
    }

    func notice(for message: MailMessage) async -> ImageNotice? {
        let context = ImageNotice.Context(
            mode: mode, hasRelay: support.relay != nil, offersDirect: offersDirect, isOpen: images != nil,
            failedToOpen: problem != nil,
            direct: direct[message.imageToken], relayNote: support.note)
        if mode == .background, let images {
            return await images.report(for: message).flatMap { ImageNotice($0.summary, $0.progress, in: context) }
        }
        let summary = await ImageSummary.inspect(message, recipients: recipients)
        return summary.flatMap { ImageNotice($0, .unscheduled, in: context) }
    }
}

extension Workspace {
    var receivedThreads: [MailThread] { (connection?.pendingMail ?? session.mail).cachedThreads }

    func chooseImages(_ mode: ImageMode, includingExisting: Bool = false) async {
        await privacy.choose(mode, existing: receivedThreads, includingExisting: includingExisting)
    }
}
