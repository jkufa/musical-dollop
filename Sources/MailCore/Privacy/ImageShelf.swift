import Foundation
import Synchronization

enum FetchOutcome: Equatable, Sendable {
    case stored(Int)
    case missing
    case unsent
}

final class ImageShelf: Sendable {
    enum ImageState: Equatable {
        case ready
        case waiting
        case missing
    }

    private struct State {
        var protection: Protection
        var account: ImagePolicy
        var delivered: ImagePolicy
        var policy: ImagePolicy
        var addresses: Set<String>
        var isClosed = false
        var cache: ImageCache
        var ledger: MailLedger
        var unreadable: Set<String> = []
        var epoch = 0
        var era = 0
        var version = 0

        mutating func abandon() {
            epoch += 1
            ledger.clearQueue()
        }

        mutating func erase() {
            cache.removeAll()
            ledger = MailLedger()
            unreadable = []
            era += 1
            version += 1
            abandon()
        }

        mutating func close() {
            isClosed = true
            era += 1
            abandon()
        }

        func fetches(in epoch: Int) -> Bool { self.epoch == epoch && !isClosed && protection == .background }
    }

    static let addressLimit = 1_024
    private let state: Mutex<State>

    init(protection: Protection, policy: ImagePolicy, index: ImageIndex, limits: CacheLimits, at date: Date) {
        let delivered = ImagePolicy(recipients: Array(index.addresses))
        var ledger = index.mail
        ledger.reopen()
        state = Mutex(
            State(
                protection: protection, account: policy, delivered: delivered, policy: policy.union(delivered),
                addresses: index.addresses, cache: ImageCache(limits: limits, restoring: index.images, at: date),
                ledger: ledger))
    }

    var protection: Protection { state.withLock(\.protection) }
    var epoch: Int { state.withLock(\.epoch) }
    var era: Int { state.withLock(\.era) }
    var version: Int { state.withLock(\.version) }
    var policy: ImagePolicy { state.withLock(\.policy) }
    var rules: (policy: ImagePolicy, epoch: Int) { state.withLock { ($0.policy, $0.epoch) } }

    func accepts(_ epoch: Int) -> Bool { state.withLock { !$0.isClosed && $0.epoch == epoch } }

    var snapshot: (index: ImageIndex, version: Int) {
        state.withLock { state in
            (ImageIndex(images: state.cache.saved, mail: state.ledger, addresses: state.addresses), state.version)
        }
    }

    func learn(_ recipients: Set<String>) {
        if !learn(recipients, knowing: state.withLock(\.addresses)) { learn(recipients) }
    }

    private func learn(_ recipients: Set<String>, knowing known: Set<String>) -> Bool {
        let addresses = recipients.filter { $0.contains("@") }.subtracting(known).sorted()
            .prefix(max(0, Self.addressLimit - known.count))
        guard !addresses.isEmpty else { return true }
        let learned = ImagePolicy(recipients: Array(addresses))
        return state.withLock { state in
            guard !state.isClosed else { return true }
            guard state.addresses == known else { return false }
            state.addresses.formUnion(addresses)
            state.delivered.add(learned)
            state.version += 1
            if !state.policy.covers(learned) {
                state.policy.add(learned)
                state.abandon()
            }
            return true
        }
    }

    func expire(at date: Date) -> Int {
        state.withLock { state in
            if !state.isClosed { Self.expire(&state, at: date) }
            return state.epoch
        }
    }

    private static func expire(_ state: inout State, at date: Date) {
        let known = state.cache.arrivals.count
        state.cache.removeExpired(at: date)
        if known != state.cache.arrivals.count { state.version += 1 }
    }

    func due(_ mail: [MailLedger.Arrival], at date: Date, epoch: Int) -> Set<String> {
        state.withLock { state in
            guard state.fetches(in: epoch) else { return [] }
            Self.expire(&state, at: date)
            if state.ledger.see(mail, at: date) { state.version += 1 }
            return Set(mail.filter { state.ledger.isDue($0, at: date) }.map(\.token))
        }
    }

    func skip(_ mail: [MailLedger.Arrival], since moment: Date, at date: Date) -> Int? {
        state.withLock { state in
            guard !state.isClosed else { return nil }
            state.ledger.start(after: mail, since: moment, at: date)
            state.version += 1
            state.abandon()
            return state.epoch
        }
    }

    func reserve(
        _ names: [String], for mail: MailLedger.Arrival?, at date: Date, limit: Int, epoch: Int
    ) -> Set<String> {
        state.withLock { state in
            guard state.fetches(in: epoch) else { return [] }
            let missing = names.filter { !state.cache.contains($0, at: date) }
            if let mail, state.ledger.admit(mail, wanting: missing, at: date) { state.version += 1 }
            let ready = missing.filter { name in
                state.ledger.isReady(name, at: date) && mail.map { state.ledger.wants(name, for: $0) } ?? true
            }
            let accepted = Set(ready.prefix(max(0, limit - state.ledger.pendingCount)))
            state.ledger.queue(accepted)
            return accepted
        }
    }

    func claim(_ names: Set<String>, at date: Date, epoch: Int) -> Bool {
        state.withLock { state in
            guard state.fetches(in: epoch) else { return false }
            state.ledger.claim(names, at: date)
            state.version += 1
            return true
        }
    }

    func unclaim(_ names: Set<String>, epoch: Int, era: Int) {
        state.withLock { state in
            guard state.era == era, !names.isEmpty else { return }
            state.ledger.unclaim(names)
            if state.epoch == epoch { state.ledger.queue(names) }
            state.version += 1
        }
    }

    func record(
        _ results: [(name: String, outcome: FetchOutcome)], at date: Date, retries: [Duration], era: Int
    ) -> Bool {
        state.withLock { state in
            guard state.era == era else { return false }
            for (name, outcome) in results {
                if case .stored(let bytes) = outcome {
                    state.cache.store(bytes, for: name, at: date)
                    state.unreadable.remove(name)
                }
                state.ledger.resolve(name, as: outcome, at: date, retries: retries)
            }
            state.version += 1
            return true
        }
    }

    func stored(_ names: Set<String>, at date: Date) -> (names: Set<String>, era: Int)? {
        state.withLock { state in
            guard state.protection == .background, !state.isClosed else { return nil }
            return (names.filter { state.cache.contains($0, at: date) }, state.era)
        }
    }

    func markUnreadable(_ name: String, era: Int) -> Bool {
        state.withLock { $0.era == era && $0.unreadable.insert(name).inserted }
    }

    func states(for names: [String], at date: Date) -> [ImageState] {
        state.withLock { state in
            names.map { name in
                if state.ledger.isPending(name) { return .waiting }
                return state.cache.contains(name, at: date) && !state.unreadable.contains(name) ? .ready : .missing
            }
        }
    }

    func canUse(_ mail: MailLedger.Arrival, at date: Date, limit: Int) -> Bool {
        state.withLock { state in
            guard state.ledger.standing(of: mail) == nil else { return state.ledger.pendingCount < limit }
            if state.ledger.hasRoom() { return true }
            if state.ledger.holdBack(mail, at: date) { state.version += 1 }
            return false
        }
    }

    func standing(of mail: MailLedger.Arrival) -> MailLedger.Standing? {
        state.withLock { $0.ledger.standing(of: mail) }
    }

    func recognize(_ policy: ImagePolicy) {
        state.withLock { state in
            guard !state.isClosed, state.account != policy else { return }
            state.account = policy
            state.policy = policy.union(state.delivered)
            state.abandon()
        }
    }

    func protect(_ protection: Protection) -> Bool {
        state.withLock { state in
            guard !state.isClosed, state.protection != protection else { return false }
            state.protection = protection
            state.erase()
            return true
        }
    }

    func erase() -> Bool {
        state.withLock { state in
            guard !state.isClosed else { return false }
            state.erase()
            return true
        }
    }

    func close() { state.withLock { $0.close() } }

    func retire() {
        state.withLock { state in
            state.protection = .strict
            state.erase()
            state.close()
        }
    }
}
