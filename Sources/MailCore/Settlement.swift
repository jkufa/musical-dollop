import Foundation

struct FilingSnapshot: Codable, Equatable, Sendable {
    private struct Serial: Codable, Equatable {
        let validity: UInt32
        let uid: UInt32

        init?(_ message: MailMessage) {
            let fields = (message.remoteID ?? "").split(separator: ":").map { UInt32($0) }
            guard fields.count == 2, let validity = fields[0], let uid = fields[1] else { return nil }
            self.validity = validity
            self.uid = uid
        }
    }

    var restored: Set<Int>?
    private let date: Date?
    private let serial: Serial?

    init(_ thread: MailThread) {
        let incoming = thread.messages.filter { $0.outgoing != true }
        date = incoming.compactMap { $0.order?.date }.max()
        serial = incoming.compactMap(Serial.init).max { ($0.validity, $0.uid) < ($1.validity, $1.uid) }
    }

    func follows(_ message: MailMessage) -> Bool {
        if let serial, let other = Serial(message) {
            return other.validity == serial.validity && other.uid < serial.uid
        }
        guard let date, let received = message.order?.date else { return false }
        return received < date
    }
}

extension Placement {
    func reconciled(with thread: MailThread) -> Placement {
        guard let snapshot else {
            guard destination != .inbox else { return self }
            return moved(to: destination, owner: owner, conversation: thread)
        }
        let known = finished ?? []
        let unknown = thread.messages.filter { !known.contains($0.id) && snapshot.restored?.contains($0.id) != true }
        let backfilled = Set(unknown.filter(snapshot.follows).map(\.id))
        guard destination == .inbox || unknown.contains(where: { !backfilled.contains($0.id) && $0.outgoing != true })
        else { return self }
        var reopened = Placement(thread: self.thread, destination: .inbox, owner: owner)
        reopened.finished = known.union(backfilled)
        reopened.legacyCategory = category
        reopened.snapshot = snapshot
        return reopened
    }
}

extension MailDatabase {
    func reconcileFiling(with threads: [MailThread], in space: MailSpace) throws
        -> (placements: [Placement], changed: Bool)
    {
        let conversations = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func reconciled(_ placement: Placement) -> Placement {
            guard let thread = conversations[placement.thread] else { return placement }
            return placement.reconciled(with: thread)
        }
        let current = try placements(in: space)
        guard current.contains(where: { reconciled($0) != $0 }) else { return (current, false) }
        let updated = try transaction {
            try placements(in: space).map { stored in
                let updated = reconciled(stored)
                if updated != stored { try save(updated, in: space) }
                return updated
            }
        }
        return (updated, true)
    }
}
