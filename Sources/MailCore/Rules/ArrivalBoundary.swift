import CryptoKit
import Foundation

struct MailboxSequence: Codable, Comparable, Sendable {
    let validity: UInt32
    let uid: UInt32

    static func < (left: Self, right: Self) -> Bool { (left.validity, left.uid) < (right.validity, right.uid) }
}

struct ArrivalBoundary: Codable, Equatable, Sendable {
    static let seenLimit = 2_000

    private(set) var newest: Date?
    private(set) var sequence: MailboxSequence?
    private(set) var firstDatedPage: Date?
    private(set) var seen: [Int] = []

    var hasBaseline: Bool { newest != nil || sequence != nil }

    func predates(_ rule: MailRule) -> Bool {
        guard sequence == nil else { return true }
        return hasBaseline && rule.updated > (firstDatedPage ?? .distantPast)
    }

    func including(_ threads: [MailThread], now: Date) -> Self {
        let messages = threads.reversed().flatMap(\.messages)
        let sequences = messages.compactMap(\.mailboxSequence).filter { current in
            sequence.map { $0.validity == current.validity } ?? true
        }
        let dates = messages.compactMap { $0.order?.date }.filter { $0 <= now }
        var next = self
        next.sequence = (sequences + [sequence].compactMap(\.self)).max()
        next.newest = (dates + [newest].compactMap(\.self)).max()
        var known = Set(seen)
        let added = messages.compactMap(next.mark).filter { known.insert($0).inserted }
        if !added.isEmpty { next.seen = (seen + added).suffix(Self.seenLimit) }
        return next
    }

    func observing(page: [MailThread], now: Date) -> Self {
        var base = self
        let current = page.lazy.flatMap(\.messages).compactMap(\.mailboxSequence).max()
        if let current, current.validity != sequence?.validity { base.sequence = nil }
        var next = base.including(page, now: now)
        if !hasBaseline && next.newest != nil { next.firstDatedPage = now }
        return next
    }

    func excludingHistory(before date: Date) -> Self {
        var next = self
        next.newest = max(newest ?? date, date)
        return next
    }

    private func mark(_ message: MailMessage) -> Int? {
        if message.mailboxSequence != nil { return message.fingerprint }
        guard let date = message.order?.date, date >= newest ?? .distantPast else { return nil }
        return message.id
    }
}

extension MailMessage {
    var mailboxSequence: MailboxSequence? {
        guard let parts = remoteID?.split(separator: ":", omittingEmptySubsequences: false), parts.count == 2,
            let validity = UInt32(parts[0]), let uid = UInt32(parts[1])
        else { return nil }
        return MailboxSequence(validity: validity, uid: uid)
    }

    var fingerprint: Int {
        let date = order?.date.map { String($0.timeIntervalSince1970) }
        let fields = [internetMessageID, address.lowercased(), subject, date].map { $0 ?? "" }
        let hash = SHA256.hash(data: Data(fields.joined(separator: "\u{0}").utf8))
        return hash.prefix(8).reduce(0) { ($0 << 8) | Int($1) } & Int.max
    }
}

extension MailDatabase {
    func arrivalBoundary(for identity: MailIdentity) throws -> ArrivalBoundary? {
        do {
            return try records(
                ArrivalBoundary.self, in: identity.space, category: "mail-arrivals", key: identity.address.lowercased()
            ).first
        } catch is DecodingError {
            return nil
        }
    }

    func save(_ boundary: ArrivalBoundary, for identity: MailIdentity) throws {
        try put(boundary, in: identity.space, category: "mail-arrivals", key: identity.address.lowercased())
    }

    func recordArrivals(_ page: [MailThread], for identity: MailIdentity, now: Date = .now) throws {
        try transaction {
            let saved = try arrivalBoundary(for: identity)
            let boundary = (saved ?? ArrivalBoundary()).observing(page: page, now: now)
            if boundary != saved { try save(boundary, for: identity) }
        }
    }
}
