import Foundation

public struct MailSample: Identifiable, Sendable {
    public let match: MailRule.Match
    public let target: MailTarget?
    public let sender: String
    public let subject: String
    public let timestamp: String
    public let preference: MailRule?

    public var id: MailRule.Match { match }
}

extension AccountMail {
    static let recentMail: TimeInterval = 30 * 24 * 60 * 60

    private struct Candidate {
        let target: MailTarget
        let message: MailMessage
        let subject: String
        let date: Date
        let match: MailRule.Match
        let preference: MailRule?

        var isRecognized: Bool {
            if case .kind = match { return true }
            return false
        }

        var type: MailRule.Match {
            guard preference == nil, case .exactSubject(let subject, let address) = match else { return match.key }
            return .subject([SubjectText.type(of: subject)], from: address)
        }

        var sample: MailSample {
            MailSample(
                match: match, target: target, sender: message.sender, subject: subject,
                timestamp: WireDate.display(date), preference: preference)
        }

        static func newer(_ left: Self, _ right: Self) -> Bool {
            (left.date, left.message.id) > (right.date, right.message.id)
        }
    }

    private struct Group {
        let example: Candidate
        let repeats: Bool

        init?(_ candidates: [Candidate]) {
            let subjects = Dictionary(grouping: candidates, by: \.match.key)
            let newest = candidates.sorted(by: Candidate.newer)
            let most = subjects.values.map(\.count).max() ?? 0
            guard let example = newest.first(where: { subjects[$0.match.key]?.count == most }) else { return nil }
            self.example = example
            repeats = most > 1
        }

        static func ranked(_ left: Self, _ right: Self) -> Bool {
            left.repeats == right.repeats ? Candidate.newer(left.example, right.example) : left.repeats
        }
    }

    func recentArrival(_ message: MailMessage, now: Date) -> Date? {
        guard message.isIncoming else { return nil }
        return message.inboxArrival(since: now.addingTimeInterval(-Self.recentMail), through: now)
    }

    private func candidate(_ message: MailMessage, in thread: MailThread, rules: MailRuleSet, now: Date) -> Candidate? {
        guard let date = recentArrival(message, now: now), canChangeFocus(thread: thread.id, message: message),
            location(thread.id) == .inbox, !reminded.contains(thread.id),
            placements[thread.id]?.finished?.contains(message.id) != true,
            focus[thread.id]?.messages[message.id] == nil
        else { return nil }
        let subject = thread.subject(of: message)
        let winner = FocusEffects(rules.matches(message, in: thread)).focus
        guard winner?.isPreference != false,
            let match = winner?.match ?? MailRule.Match(recognizing: subject, from: message.address)
        else { return nil }
        if case .kind(let kind) = match, !kind.isRoutine(subject: subject, from: message.address) { return nil }
        return Candidate(
            target: MailTarget(thread: thread.id, message: message.id), message: message, subject: subject, date: date,
            match: match, preference: winner)
    }

    public func hasSamples(among rules: [MailRule], now: Date = .now) -> Bool {
        let rules = MailRuleSet(rules)
        return cachedThreads.contains { thread in
            thread.messages.contains { candidate($0, in: thread, rules: rules, now: now) != nil }
        }
    }

    public func samples(among rules: [MailRule], limit: Int = 8, now: Date = .now) -> [MailSample] {
        let set = MailRuleSet(rules)
        let candidates = cachedThreads.flatMap { thread in
            thread.messages.compactMap { candidate($0, in: thread, rules: set, now: now) }
        }
        let groups = Dictionary(grouping: candidates, by: \.type).values.compactMap(Group.init).sorted(by: Group.ranked)
        let expected = groups.filter { $0.example.isRecognized || $0.example.preference != nil }.map(\.example)
        let others = groups.filter { !$0.example.isRecognized && $0.example.preference == nil }.map(\.example)
        let varied = Self.varied(others, limit: max(2, limit - expected.count))
        let recent = (expected + varied).sorted(by: Candidate.newer).map(\.sample)
        let earlier = rules.filter { $0.isPreference && !set.isOverridden($0) }.sorted(by: MailRule.newer)
        var shown: Set<MailRule.Match> = []
        return (recent + earlier.map(MailSample.init)).filter { shown.insert($0.match.key).inserted }
    }

    private static func varied(_ candidates: [Candidate], limit: Int, perSender: Int = 2) -> [Candidate] {
        (1...perSender).reduce(into: []) { chosen, allowance in
            for candidate in candidates where chosen.count < limit {
                guard !chosen.contains(where: { $0.target == candidate.target }) else { continue }
                let related = chosen.count { other in
                    other.message.address.lowercased() == candidate.message.address.lowercased()
                        || other.message.sender.lowercased() == candidate.message.sender.lowercased()
                }
                if related < allowance { chosen.append(candidate) }
            }
        }
    }
}

extension MailSample {
    fileprivate init(_ preference: MailRule) {
        let (sender, subject) =
            switch preference.match {
            case .kind: ("", "")
            case .sender(let address): (address, "")
            case .subject(let phrases, let address): (address, phrases.first ?? "")
            case .exactSubject(let subject, let address): (address, subject)
            }
        self.init(
            match: preference.match, target: nil, sender: sender, subject: subject, timestamp: "",
            preference: preference)
    }
}

extension MailRule.Match {
    fileprivate init?(recognizing subject: String, from address: String) {
        if let kind = MailKind.recognize(address: address, subject: subject) {
            self = .kind(kind)
        } else {
            guard SubjectText.identifiesOneType(subject), WireAddress.valid(address) else { return nil }
            self = .exactSubject(subject, from: address.lowercased())
        }
    }
}
