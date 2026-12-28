import Foundation

extension Array where Element == MailThread {
    func keepingEarlierMessages(from cached: [MailThread], for choices: Set<Int>) -> [MailThread] {
        guard !choices.isEmpty else { return self }
        let history = Dictionary(
            cached.filter { choices.contains($0.id) }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        return map { thread in
            guard let previous = history[thread.id] else { return thread }
            return thread.includingEarlierMessages(from: previous)
        }
    }
}

extension MailThread {
    fileprivate func includingEarlierMessages(from previous: MailThread) -> MailThread {
        let current = Set(messages.map(\.id))
        let missing = previous.messages.filter { $0.remoteID != nil && !current.contains($0.id) }
        guard !missing.isEmpty else { return self }
        let earlier = (missing + messages.dropLast()).sorted { left, right in
            (left.order?.date ?? .distantPast) < (right.order?.date ?? .distantPast)
        }
        let retained = previous.unreadMessages?.intersection(missing.map(\.id)) ?? []
        return MailThread(
            id: id, subject: subject, preview: preview, unread: unread, earlier: earlier, latest: latest,
            unreadMessages: unreadMessages?.union(retained))
    }
}
