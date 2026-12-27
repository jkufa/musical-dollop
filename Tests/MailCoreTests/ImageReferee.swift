import Foundation

struct ImageReferee: Sendable {
    enum Outcome: CaseIterable, Sendable { case stored, refused, lost, unsent }

    struct Want: Hashable, Sendable {
        let mail: String
        let image: String
    }

    struct Moment: Sendable {
        var clock: Date
        var elapsed: TimeInterval = 0

        mutating func step(_ interval: TimeInterval) {
            clock += interval
            elapsed += max(0, interval)
        }
    }

    private struct Memory: Sendable {
        var read: Set<String> = []
        var seen: [String: Moment] = [:]
        var over: Set<Want> = []
        var excused: Set<Want> = []
    }

    private struct Request: Sendable {
        let time: Moment
        let outcome: Outcome
        let unsent: Int
    }

    private static let waits: [TimeInterval] = [900, 3_600, 21_600]
    private static let day: TimeInterval = 86_400
    private let images: [String: [String]]
    private var memory = Memory()
    private var saved = Memory()
    private var claims: [String: Date] = [:]
    private var reopened: Moment?
    private var last: [String: Request] = [:]
    private(set) var problems: [String] = []

    init(images: [String: [String]]) { self.images = images }

    private var wants: [Want] { images.flatMap { mail, images in images.map { Want(mail: mail, image: $0) } } }

    mutating func see(_ present: Set<String>, at time: Moment) {
        let gone = memory.seen.filter { !present.contains($0.key) && time.elapsed - $0.value.elapsed > 2 * Self.day }
        for want in wants where gone[want.mail] != nil { memory.excused.insert(want) }
        for mail in present { memory.seen[mail] = time }
    }

    mutating func read(
        _ mail: String, hiding hidden: Set<String>, cached: Set<String> = [], at time: Moment
    ) {
        let isNew = memory.read.insert(mail).inserted
        for image in images[mail] ?? [] {
            let want = Want(mail: mail, image: image)
            let isBarred = isNew && (hidden.union(cached).contains(image) || wasRefused(image, at: time))
            if isBarred { memory.over.insert(want) }
            if isBarred || hidden.contains(image) || isNew && mayBeLeftOut(image, at: time) {
                memory.excused.insert(want)
            }
        }
    }

    private func wasRefused(_ image: String, at time: Moment) -> Bool {
        if let claim = claims[image], let reopened, isRecent(claim, at: time) {
            let age = time.elapsed - reopened.elapsed + max(0, reopened.clock.timeIntervalSince(claim))
            if age <= Self.day { return true }
        }
        guard let last = last[image], [.refused, .lost].contains(last.outcome) else { return false }
        return isRecent(last.time.clock, at: time) && time.elapsed - last.time.elapsed <= Self.day
    }

    private func isRecent(_ date: Date, at time: Moment) -> Bool {
        abs(time.clock.timeIntervalSince(date)) <= Self.day
    }

    private func mayBeLeftOut(_ image: String, at time: Moment) -> Bool {
        if claims[image].map({ isRecent($0, at: time) }) ?? false { return true }
        guard let last = last[image] else { return false }
        return switch last.outcome {
        case .stored: true
        case .refused, .lost: isRecent(last.time.clock, at: time)
        case .unsent: last.unsent == 0 && last.time.elapsed == time.elapsed
        }
    }

    mutating func request(_ image: String, outcome: Outcome, at time: Moment) {
        let askers = wants.filter { $0.image == image && memory.read.contains($0.mail) && !memory.over.contains($0) }
        let previous = last[image]
        if askers.isEmpty || previous.map({ time.elapsed - $0.time.elapsed < wait(after: $0) }) ?? false {
            problems.append("\(image) was requested too soon or again after \(previous.map { "\($0)" } ?? "nothing")")
        }
        let unsent = outcome == .unsent ? ((previous?.unsent ?? 0) + 1) % (Self.waits.count + 1) : 0
        last[image] = Request(time: time, outcome: outcome, unsent: unsent)
        if unsent == 0 { memory.over.formUnion(askers) }
    }

    private func wait(after request: Request) -> TimeInterval {
        switch request.outcome {
        case .stored: 0
        case .refused, .lost: Self.day
        case .unsent: request.unsent == 0 ? 0 : Self.waits[request.unsent - 1]
        }
    }

    func save(knowing mail: Set<String>) -> @Sendable (inout ImageReferee) -> Void {
        let seen = memory.seen
        return { referee in (referee.saved.read, referee.saved.seen) = (mail, seen) }
    }

    mutating func reopen(wanting wanted: Set<Want>, claimed: [String: Date], roundSize: Int, at time: Moment) {
        (claims, reopened) = (claimed, time)
        (memory.read, memory.seen) = (saved.read, saved.seen)
        memory.over = memory.over.filter { saved.read.contains($0.mail) }
        memory.excused = memory.excused.filter { saved.read.contains($0.mail) }
        let lost = wants.filter { memory.read.contains($0.mail) && !isSettled($0) && !wanted.contains($0) }
        memory.excused.formUnion(lost)
        memory.over.formUnion(lost)
        let images = Set(lost.map(\.image))
        if images.count > roundSize || !images.isSubset(of: claimed.keys) {
            problems.append("A crash lost \(images.sorted()) though only \(claimed.keys.sorted()) had been claimed")
        }
        for image in images where last[image]?.outcome == .unsent {
            last[image] = last[image].map { Request(time: $0.time, outcome: .lost, unsent: 0) }
        }
    }

    private func isSettled(_ want: Want) -> Bool { memory.over.contains(want) || memory.excused.contains(want) }

    var stranded: [String] { wants.filter { !isSettled($0) }.map { "\($0.image) never reached \($0.mail)" } }

    var strictness: (checked: Int, total: Int) {
        (wants.count { isSettled($0) && !memory.excused.contains($0) }, wants.count)
    }
}
