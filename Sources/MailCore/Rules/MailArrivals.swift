import Foundation

struct MailArrivals {
    private let known: Set<Int>
    private let newest: Date?
    private let sequence: MailboxSequence?
    private let now: Date

    init(after cached: [MailThread], now: Date) {
        let messages = cached.lazy.flatMap(\.messages)
        known = Set(messages.map(\.id))
        newest = messages.compactMap { $0.order?.date }.filter { $0 <= now }.max()
        sequence = messages.compactMap(\.mailboxSequence).max()
        self.now = now
    }

    init(after cached: [MailThread], boundary: ArrivalBoundary, now: Date) {
        known = Set(cached.lazy.flatMap(\.messages).map(\.id)).union(boundary.seen)
        newest = boundary.newest
        sequence = boundary.sequence
        self.now = now
    }

    func includes(_ message: MailMessage, since date: Date) -> Bool {
        guard !known.contains(message.id), message.isIncoming,
            let received = message.inboxArrival(since: date, through: now)
        else { return false }
        if let sequence, let current = message.mailboxSequence {
            return current.validity == sequence.validity && current.uid > sequence.uid
                && !known.contains(message.fingerprint)
        }
        return received >= newest ?? date
    }
}

extension MailMessage {
    var isIncoming: Bool {
        authored == false && outgoing == false && remoteID?.isEmpty == false && !address.isEmpty
    }

    func inboxArrival(since date: Date, through now: Date) -> Date? {
        guard inProviderInbox == true, let received = order?.date, received > date, received <= now else { return nil }
        return received
    }
}
