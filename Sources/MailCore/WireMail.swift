import CryptoKit
import Foundation

public enum WireMail {
    public static func threads(_ messages: [RemoteMessage], account: String, alias: String? = nil) -> [MailThread] {
        var seen: Set<String> = []
        let entries = messages.enumerated().compactMap { index, remote -> Entry? in
            guard !remote.id.isEmpty, seen.insert(remote.id).inserted else { return nil }
            return Entry(remote, account: account, alias: alias, order: index)
        }
        let roots = Dictionary(
            entries.compactMap { entry in
                entry.message.internetMessageID.map { ($0, entry.root) }
            }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: entries) { entry in
            if let thread = entry.message.providerThreadID { return "provider:" + thread }
            var root = entry.root
            var visited: Set<String> = []
            while let parent = roots[root], parent != root {
                guard visited.insert(root).inserted else { return "cycle:" + (visited.min() ?? root) }
                root = parent
            }
            return "message:" + root
        }
        return groups.compactMap { key, entries -> (Entry, MailThread)? in
            let sorted = entries.sorted(by: Entry.older)
            guard let latest = sorted.last else { return nil }
            let thread = MailThread(
                id: identifier(key, account: account), subject: latest.subject,
                preview: latest.message.preview, unread: entries.contains(where: \.unread),
                earlier: sorted.dropLast().map(\.message), latest: latest.message,
                unreadMessages: Set(entries.filter(\.unread).map(\.message.id)))
            return (latest, thread)
        }.sorted { Entry.older($1.0, $0.0) }.map(\.1)
    }

    private static func identifier(_ value: String, account: String) -> Int {
        let hash = SHA256.hash(data: Data((account.lowercased() + "\u{0}" + value).utf8))
        return hash.prefix(8).reduce(0) { ($0 << 8) | Int($1) } & Int.max
    }

    private struct Entry {
        let order: MailOrder
        let subject: String
        let unread: Bool
        let message: MailMessage

        var root: String {
            message.referenceIDs?.first ?? message.internetMessageID ?? "uid:\(message.id)"
        }

        static func older(_ lhs: Entry, _ rhs: Entry) -> Bool {
            lhs.order < rhs.order
        }

        private static func replyTarget(
            author: WireAddress?, replyTo: String?, primary: [String], own: String
        ) -> String {
            guard let author else { return "" }
            if let replyTo {
                guard WireAddress.split(replyTo).count == 1, let target = WireAddress(replyTo) else { return "" }
                if target.address.lowercased() != own { return target.address }
                guard author.address.lowercased() == own else { return "" }
            }
            if author.address.lowercased() != own { return author.address }
            return primary.first { $0.lowercased() != own } ?? ""
        }

        init(_ remote: RemoteMessage, account: String, alias: String?, order: Int) {
            unread = remote.unread
            let headers = try? WireHeaders(remote.raw)
            let value = headers?.values ?? [:]
            let rawSubject = WireHeaders.decoded(value["subject"] ?? "")
            subject = rawSubject.isEmpty ? "No subject" : rawSubject
            let author = WireAddress(value["from"] ?? "")
            let recipients = value["to"].map(WireAddress.split) ?? []
            let carbonCopies = value["cc"].map(WireAddress.split) ?? []
            let primary = recipients.compactMap(WireAddress.init).map(\.address)
            let copied = carbonCopies.compactMap(WireAddress.init).map(\.address)
            let own = account.lowercased()
            let recipient = Self.replyTarget(author: author, replyTo: value["reply-to"], primary: primary, own: own)
            var excluded = Set([own, recipient.lowercased()])
            let copies =
                recipient.isEmpty ? [] : (primary + copied).filter { excluded.insert($0.lowercased()).inserted }
            var references = WireHeaders.messageIDs(value["references"] ?? "")
            if references.isEmpty { references = WireHeaders.messageIDs(value["in-reply-to"] ?? "") }
            let date = remote.date ?? WireDate.parse(value["date"] ?? "")
            self.order = MailOrder(date: date, position: order)
            let content = headers.flatMap(MessageContent.decode)
            let address = author?.address ?? ""
            let identities = Set([own, alias?.lowercased()].compactMap(\.self))
            let fromSelf = identities.contains(address.lowercased())
            let outgoing =
                fromSelf && !primary.isEmpty
                && primary.count == recipients.count && copied.count == carbonCopies.count
                && value["delivered-to"] == nil && value["bcc"] == nil
                && (primary + copied).allSatisfy { !identities.contains($0.lowercased()) }
            message = MailMessage(
                id: identifier("uid:" + remote.id, account: account),
                sender: author.map { $0.name.isEmpty ? $0.address : $0.name } ?? "Unknown sender",
                address: address,
                timestamp: date.map(WireDate.display) ?? "",
                body: content?.body ?? .plain("This message couldn’t be displayed."), copies: copies,
                deliveredTo: WireAddress(value["delivered-to"] ?? "")?.address ?? account,
                replyAddress: recipient, remoteID: remote.id, providerThreadID: remote.threadID,
                internetMessageID: WireHeaders.messageIDs(value["message-id"] ?? "").first,
                referenceIDs: references, inlineImages: content?.inlineImages, bodyText: content?.bodyText,
                order: self.order, outgoing: outgoing, authored: fromSelf ? true : remote.sent,
                inProviderInbox: remote.inInbox, subject: rawSubject)
        }
    }
}

enum WireDate {
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func parse(_ value: String) -> Date? {
        var fields = value.split(whereSeparator: \.isWhitespace)
        if fields.first?.hasSuffix(",") == true { fields.removeFirst() }
        guard fields.count >= 5, let day = Int(fields[0]), (1...31).contains(day),
            let month = months.firstIndex(where: { $0.lowercased() == fields[1].lowercased() }),
            let year = Int(fields[2]), (1900...9999).contains(year),
            let zone = zone(fields[4])
        else { return nil }
        let parts = fields[3].split(separator: ":").compactMap { Int($0) }
        guard (2...3).contains(parts.count), (0...23).contains(parts[0]), (0...59).contains(parts[1]),
            (0...60).contains(parts.last ?? 0)
        else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        return calendar.date(
            from: DateComponents(
                timeZone: zone, year: year, month: month + 1, day: day, hour: parts[0], minute: parts[1],
                second: parts.count == 3 ? parts[2] : 0))
    }

    private static func zone(_ field: Substring) -> TimeZone? {
        if let named = TimeZone(abbreviation: String(field)) { return named }
        guard field.count == 5, field.first == "+" || field.first == "-",
            let hours = Int(field.dropFirst().prefix(2)), let minutes = Int(field.suffix(2)),
            (0...18).contains(hours), (0...59).contains(minutes)
        else { return nil }
        return TimeZone(secondsFromGMT: (hours * 3600 + minutes * 60) * (field.first == "-" ? -1 : 1))
    }

    static func display(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func header(_ date: Date) -> String {
        let fields = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: date)
        let time = [fields.hour, fields.minute, fields.second].map { String(("0" + String($0 ?? 0)).suffix(2)) }.joined(
            separator: ":")
        return "\(fields.day ?? 1) \(months[(fields.month ?? 1) - 1]) \(fields.year ?? 2000) \(time) +0000"
    }
}
