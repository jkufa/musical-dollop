import Foundation
import os

actor ImageDispatcher {
    private struct Job: Sendable {
        let name: String
        let image: RemoteImage
        let epoch: Int
    }

    private static let log = Logger(subsystem: "com.jkufa.Delight", category: "PrivateImages")
    private let relay: (any ImageRelay)?
    private let schedule: FetchSchedule
    private let shelf: ImageShelf
    private let storage: any ImageStorage
    private let now: @Sendable () -> Date
    private let pacing: PrivateImages.Pacing
    private let changed: @Sendable () -> Void
    private var staged: [Job] = []
    private var pending: [Job] = []
    private var released: [[Job]] = []
    private var worker: Task<Void, Never>?
    private var savedVersion = 0
    private var era = 0

    init(
        relay: (any ImageRelay)?, schedule: FetchSchedule, shelf: ImageShelf, storage: any ImageStorage,
        now: @escaping @Sendable () -> Date, pacing: PrivateImages.Pacing, changed: @escaping @Sendable () -> Void
    ) {
        self.relay = relay
        self.schedule = schedule
        self.shelf = shelf
        self.storage = storage
        self.now = now
        self.pacing = pacing
        self.changed = changed
    }

    deinit {
        worker?.cancel()
    }

    func enqueue(_ images: [(name: String, image: RemoteImage)], epoch: Int) {
        catchUp()
        staged += images.map { Job(name: $0.name, image: $0.image, epoch: epoch) }
    }

    func resume(epoch: Int) {
        catchUp()
        guard shelf.accepts(epoch) else { return }
        let hasChanges = shelf.version != savedVersion
        defer { if hasChanges { changed() } }
        do { try save() } catch { return Self.log.error("Couldn’t save the image index. Requests are paused.") }
        pending = (pending + staged).filter { $0.epoch == epoch }
        staged = []
        startWorker()
    }

    func releaseRound() {
        guard case .released = pacing, !pending.isEmpty else { return }
        released.append(takeBatch())
        startWorker()
    }

    func stop(erasing: Bool) {
        catchUp()
        guard erasing else { return }
        do { try storage.clear() } catch { Self.log.error("Couldn’t clear cached images.") }
        changed()
    }

    func saveBaseline(epoch: Int) throws {
        guard shelf.accepts(epoch) else { throw CancellationError() }
        try save()
    }

    func settle() async {
        while let worker {
            await worker.value
        }
    }

    private func catchUp() {
        let current = shelf.era
        guard current != era else { return }
        era = current
        worker?.cancel()
        worker = nil
        (staged, pending, released) = ([], [], [])
    }

    private func save() throws {
        let (index, version) = shelf.snapshot
        guard version != savedVersion else { return }
        try storage.keep(index)
        savedVersion = version
    }

    private var hasWork: Bool {
        switch pacing {
        case .timed: !pending.isEmpty
        case .released: !released.isEmpty
        }
    }

    private func takeBatch() -> [Job] {
        defer { pending.removeFirst(min(schedule.roundSize, pending.count)) }
        return Array(pending.prefix(schedule.roundSize))
    }

    private func startWorker() {
        guard worker == nil, hasWork, let relay else { return }
        worker = Task { [weak self, pacing, schedule, era] in
            var start = ContinuousClock.now
            var range = schedule.delay
            repeat {
                do {
                    if case .timed(let pause) = pacing { try await pause(range, start) }
                } catch { return await self?.stopWaiting(era) ?? () }
                start = .now
                range = schedule.spacing
            } while await self?.runRound(era, relay: relay) == true
        }
    }

    private func stopWaiting(_ round: Int) {
        if round == era { worker = nil }
    }

    private func runRound(_ round: Int, relay: any ImageRelay) async -> Bool {
        catchUp()
        guard round == era else { return false }
        let epoch = shelf.epoch
        pending.removeAll { $0.epoch != epoch }
        let batch = released.isEmpty ? takeBatch() : released.removeFirst().filter { $0.epoch == epoch }
        if !batch.isEmpty {
            guard claim(batch, epoch: epoch) else {
                worker = nil
                return false
            }
            store(await send(batch, epoch: epoch, relay: relay), epoch: epoch, era: round)
        }
        guard round == era else { return false }
        let continues = hasWork
        if !continues { worker = nil }
        return continues
    }

    private func claim(_ batch: [Job], epoch: Int) -> Bool {
        let names = Set(batch.map(\.name))
        guard shelf.claim(names, at: now(), epoch: epoch) else { return false }
        do {
            try save()
            return true
        } catch {
            Self.log.error("Couldn’t save the image index. Requests are paused.")
            shelf.unclaim(names, epoch: epoch, era: era)
            pending = batch + pending
            return false
        }
    }

    private func send(
        _ batch: [Job], epoch: Int, relay: any ImageRelay
    ) async -> [(name: String, reply: Reply)] {
        let covers = Array(repeating: Job?.none, count: schedule.roundSize - batch.count)
        let date = now()
        return await withTaskGroup(of: (name: String, reply: Reply)?.self) { group in
            for job in (batch.map(Optional.some) + covers).shuffled() {
                group.addTask { [shelf, era] in
                    guard shelf.era == era else { return nil }
                    let isWanted = shelf.epoch == epoch
                    let reply = await Self.fetch(isWanted ? job?.image : nil, date: date, relay: relay)
                    return job.map { ($0.name, isWanted ? reply : .held) }
                }
            }
            var replies: [(name: String, reply: Reply)] = []
            for await case let item? in group { replies.append(item) }
            return replies
        }
    }

    private func store(_ replies: [(name: String, reply: Reply)], epoch: Int, era: Int) {
        guard shelf.era == era else { return }
        let results = replies.compactMap { item in outcome(of: item.reply, name: item.name).map { (item.name, $0) } }
        let held = Set(replies.map(\.name)).subtracting(results.map(\.0))
        shelf.unclaim(held, epoch: epoch, era: era)
        guard shelf.record(results, at: now(), retries: schedule.retries, era: era) else { return }
        do { try save() } catch { Self.log.error("Couldn’t save the image index. Requests are paused.") }
        changed()
    }

    private func outcome(of reply: Reply, name: String) -> FetchOutcome? {
        switch reply {
        case .held: return nil
        case .missing: return .missing
        case .unsent: return .unsent
        case .image(let data):
            do {
                try storage.write(data, as: name)
                return .stored(data.count)
            } catch {
                Self.log.error("Couldn’t save a cached image.")
                return .missing
            }
        }
    }

    private enum Reply: Sendable {
        case image(Data)
        case missing
        case unsent
        case held
    }

    private static func fetch(_ image: RemoteImage?, date: Date, relay: any ImageRelay) async -> Reply {
        do {
            let reply = try await relay.request(image, at: date)
            guard let image, case .image(let body) = reply else { return .missing }
            let validated = await ReaderImages.load([image.key], inline: [:]) { _, limit in
                body.count <= limit ? body : nil
            }
            return validated[0].map { .image($0.data) } ?? .missing
        } catch ImageRelayError.unsent {
            return .unsent
        } catch {
            return .missing
        }
    }
}
