import Foundation
@_spi(Pacing) @testable import MailCore
import Synchronization
import Testing

struct ImageSimulationTests {
    @Test(.timeLimit(.minutes(1))) func randomInterruptionsNeverRepeatOrStrandAnImage() async throws {
        let results = try await withThrowingTaskGroup(of: Simulation.Result.self) { group in
            for seed in 1...300 { group.addTask { try await Simulation(seed: UInt64(seed)).run() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        let problems = results.flatMap(\.problems)
        #expect(problems.isEmpty, "\(problems.prefix(8).joined(separator: "\n"))")
        #expect(results.map(\.checked).reduce(0, +) * 2 > results.map(\.total).reduce(0, +))
    }
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }
}

private final class SimulatedDisk: ImageStorage {
    let saved: Mutex<Data?>
    private let interrupts: @Sendable (ImageIndex) throws -> (@Sendable () -> Void)?
    private let crashed = Mutex(false)

    init(_ saved: Data?, interrupts: @escaping @Sendable (ImageIndex) throws -> (@Sendable () -> Void)?) {
        self.saved = Mutex(saved)
        self.interrupts = interrupts
    }

    func crash() { crashed.withLock { $0 = true } }

    private func check() throws { if crashed.withLock({ $0 }) { throw CocoaError(.fileWriteUnknown) } }

    func name(for key: String) -> String { key }

    func read(_: String) -> Data? { nil }

    func write(_: Data, as _: String) throws { try check() }

    func keep(_ index: ImageIndex) throws {
        try check()
        let commit = try interrupts(index)
        let data = try JSONEncoder().encode(index)
        saved.withLock { $0 = data }
        commit?()
    }

    func clear() throws { try check() }
}

private final class Simulation: ImageRelay {
    struct Result: Sendable {
        let problems: [String]
        let checked: Int
        let total: Int
    }

    private struct Engine {
        let shelf: ImageShelf
        let disk: SimulatedDisk
        let dispatcher: ImageDispatcher
    }

    private struct Item {
        let arrival: MailLedger.Arrival
        let images: [String]
        let turn: Int
    }

    private struct State {
        var dice: Dice
        var time = ImageReferee.Moment(clock: Date(timeIntervalSince1970: 1_798_126_437))
        var hidden: Set<String> = []
        var referee: ImageReferee
        var late: [Task<Void, Never>] = []
        var isCalm = false
        var turn = 0
    }

    private static let picture = try? ImageFixture.picture()
    private static let roundSize = 4
    private static let steps: [TimeInterval] = [-3_600, -5, 1, 30, 901, 3_601, 21_601, 86_401, 4 * 86_400]
    private let seed: UInt64
    private let state: Mutex<State>
    private let engine = Mutex<Engine?>(nil)
    private let oneAtATime = Mutex(())
    private let mail: [Item]

    init(seed: UInt64) {
        self.seed = seed
        var dice = Dice(state: seed)
        let start = Date(timeIntervalSince1970: 1_798_126_437)
        let mail = (0..<8).map { index in
            let own = (0..<Int.random(in: 1...7, using: &dice)).map { "own-\(index)-\($0)" }
            let shared = ["shared-0", "shared-1"].filter { _ in index > 1 && Bool.random(using: &dice) }
            return Item(
                arrival: MailLedger.Arrival(token: "mail-\(index)", date: start - 86_400 - Double(index)),
                images: own + shared, turn: index > 3 ? Int.random(in: 0..<45, using: &dice) : 0)
        }
        self.mail = mail
        let images = Dictionary(uniqueKeysWithValues: mail.map { ($0.arrival.token, $0.images) })
        state = Mutex(State(dice: dice, referee: ImageReferee(images: images)))
    }

    private var now: ImageReferee.Moment { state.withLock(\.time) }

    private func chance(_ percent: Int) -> Bool {
        state.withLock { !$0.isCalm && Int.random(in: 0..<100, using: &$0.dice) < percent }
    }

    private func start(from saved: Data?) throws -> Engine {
        let index = try saved.map { try JSONDecoder().decode(ImageIndex.self, from: $0) } ?? ImageIndex()
        let shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: index, limits: CacheLimits(),
            at: now.clock)
        let disk = SimulatedDisk(saved) { [weak self] index in try self?.interruptSave(index) }
        let dispatcher = ImageDispatcher(
            relay: self, schedule: FetchSchedule(roundSize: Self.roundSize), shelf: shelf, storage: disk,
            now: { [weak self] in self?.now.clock ?? .now },
            pacing: .released, changed: { _ = shelf.version })
        return Engine(shelf: shelf, disk: disk, dispatcher: dispatcher)
    }

    private func interruptSave(_ index: ImageIndex) throws -> (@Sendable () -> Void)? {
        let known = Set(mail.map(\.arrival).filter { index.mail.standing(of: $0) != nil }.map(\.token))
        let commit = state.withLock { $0.referee.save(knowing: known) }
        if chance(15) { changePolicy() }
        if chance(15) {
            let queued = reserve()
            let task = Task { await queued() }
            state.withLock { $0.late.append(task) }
        }
        if chance(10) { throw CocoaError(.fileWriteOutOfSpace) }
        return { [self] in state.withLock { commit(&$0.referee) } }
    }

    private func changePolicy() {
        let address = state.withLock { state in
            let images = mail.flatMap(\.images).filter { image in
                image.hasSuffix("-3") && Bool.random(using: &state.dice)
            }
            state.hidden = state.isCalm ? [] : Set(images)
            return "\(state.dice.next())@example.org"
        }
        let policy = ImagePolicy(recipients: [address])
        let shelf = engine.withLock { $0?.shelf }
        oneAtATime.withLock { _ in shelf?.recognize(policy) }
    }

    private func reserve() -> @Sendable () async -> Void { oneAtATime.withLock { _ in reserveInTurn() } }

    private func reserveInTurn() -> @Sendable () async -> Void {
        guard let engine = engine.withLock({ $0 }) else { return { await Task.yield() } }
        let (shelf, epoch, time) = (engine.shelf, engine.shelf.epoch, now)
        let turn = state.withLock { $0.isCalm ? .max : $0.turn }
        let present = mail.enumerated().filter { $0.element.turn <= turn && ($0.offset > 1 || !chance(50)) }
            .map(\.element)
        let due = shelf.due(present.map(\.arrival), at: time.clock, epoch: epoch)
        if shelf.accepts(epoch) {
            state.withLock { $0.referee.see(Set(present.map(\.arrival.token)), at: time) }
        }
        let hidden = state.withLock(\.hidden)
        let new = present.filter { due.contains($0.arrival.token) }.flatMap { item in
            let names = item.images.filter { !hidden.contains($0) }
            let cached = zip(names, shelf.states(for: names, at: time.clock)).filter { $0.1 == .ready }.map(\.0)
            let new = shelf.reserve(names, for: item.arrival, at: time.clock, limit: 12, epoch: epoch)
            if shelf.standing(of: item.arrival) != nil {
                state.withLock { $0.referee.read(item.arrival.token, hiding: hidden, cached: Set(cached), at: time) }
            }
            return new.sorted().compactMap { name in
                RemoteImage("https://images.example/\(name).png").map { (name: name, image: $0) }
            }
        }
        return {
            await engine.dispatcher.enqueue(new, epoch: epoch)
            await engine.dispatcher.resume(epoch: epoch)
        }
    }

    func carries(_: RemoteImage) -> Bool { true }

    func request(_ image: RemoteImage?, at _: Date) async throws -> RelayReply {
        await interruptRequest()
        guard let image else { return .refused }
        let name = String(image.path.dropFirst().dropLast(4))
        let outcome = state.withLock { state in
            let isDown = seed.isMultiple(of: 3) && Int.random(in: 0..<10, using: &state.dice) < 9
            let mixed = ImageReferee.Outcome.allCases.randomElement(using: &state.dice) ?? .lost
            let outcome = state.isCalm ? .stored : isDown ? .unsent : mixed
            state.referee.request(name, outcome: outcome, at: state.time)
            return outcome
        }
        await interruptRequest()
        switch outcome {
        case .stored: return Self.picture.map(RelayReply.image) ?? .refused
        case .refused: return .refused
        case .lost: throw URLError(.networkConnectionLost)
        case .unsent: throw ImageRelayError.unsent
        }
    }

    private func interruptRequest() async {
        if chance(5) { changePolicy() }
        if chance(10) { await reserve()() }
        if chance(1) { crash() }
    }

    private func crash() {
        let engine = engine.withLock { $0 }
        oneAtATime.withLock { _ in
            engine?.disk.crash()
            engine?.shelf.close()
        }
    }

    private func finishRound(releasing: Bool) async throws {
        guard let current = engine.withLock({ $0 }) else { return }
        if releasing { await current.dispatcher.releaseRound() }
        await current.dispatcher.settle()
        let late = state.withLock { state in
            defer { state.late = [] }
            return state.late
        }
        for task in late { await task.value }
        await current.dispatcher.settle()
        if !current.shelf.accepts(current.shelf.epoch) {
            let next = try start(from: current.disk.saved.withLock { $0 })
            engine.withLock { $0 = next }
            let ledger = next.shelf.snapshot.index.mail
            let wanted = mail.flatMap { item in
                item.images.filter { ledger.wants($0, for: item.arrival) }
                    .map { ImageReferee.Want(mail: item.arrival.token, image: $0) }
            }
            let claimed = try claims(in: current.disk.saved.withLock { $0 })
            state.withLock { state in
                state.referee.reopen(
                    wanting: Set(wanted), claimed: claimed, roundSize: Self.roundSize, at: state.time)
            }
        }
    }

    private func claims(in saved: Data?) throws -> [String: Date] {
        guard let saved else { return [:] }
        let index = try JSONSerialization.jsonObject(with: saved) as? [String: Any]
        let mail = index?["mail"] as? [String: Any]
        let asked = try #require(mail?["asked"] as? [String: Double])
        return asked.mapValues(Date.init(timeIntervalSinceReferenceDate:))
    }

    func run() async throws -> Result {
        let first = try start(from: nil)
        engine.withLock { $0 = first }
        for turn in 0..<60 {
            state.withLock { $0.turn = turn }
            switch state.withLock({ Int.random(in: 0..<10, using: &$0.dice) }) {
            case 0..<3: await reserve()()
            case 3..<6: try await finishRound(releasing: true)
            case 6: changePolicy()
            case 7: crash()
            default:
                state.withLock { state in
                    let isLate = state.time.elapsed > 30 * 86_400
                    state.time.step(isLate ? 901 : Self.steps.randomElement(using: &state.dice) ?? 1)
                }
            }
            try await finishRound(releasing: false)
        }
        state.withLock { $0.isCalm = true }
        changePolicy()
        for _ in 0..<8 {
            await reserve()()
            for _ in 0..<20 { try await finishRound(releasing: true) }
            state.withLock { $0.time.step(86_401) }
        }
        defer { engine.withLock { $0 = nil } }
        let referee = state.withLock(\.referee)
        let problems = (referee.problems + unfinished() + referee.stranded).map { "seed \(seed): \($0)" }
        return Result(problems: problems, checked: referee.strictness.checked, total: referee.strictness.total)
    }

    private func unfinished() -> [String] {
        mail.compactMap { item in
            let standing = engine.withLock { $0 }?.shelf.standing(of: item.arrival)
            return standing == .finished
                ? nil : "\(item.arrival.token) stayed \(standing.map { "\($0)" } ?? "unseen")"
        }
    }
}
