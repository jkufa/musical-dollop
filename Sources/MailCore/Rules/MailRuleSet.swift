protocol FocusEffect {
    var category: String? { get }
    var include: Bool? { get }
}

struct FocusEffects<Rule: FocusEffect> {
    let category: Rule?
    let focus: Rule?

    init(_ ordered: some Sequence<Rule>) {
        category = ordered.first { $0.category != nil }
        focus = ordered.first { $0.include != nil }
    }
}

struct MailRuleSet: Sendable {
    private enum Condition: Sendable {
        case any
        case phrases([String])
        case exactly(String)

        var tier: Int {
            switch self {
            case .any: 0
            case .phrases: 2
            case .exactly: 3
            }
        }

        func matchedLength(in subject: String) -> Int? {
            switch self {
            case .any: 0
            case .phrases(let phrases): phrases.filter { SubjectText.contains($0, in: subject) }.map(\.count).max()
            case .exactly(let expected): expected == subject ? expected.count : nil
            }
        }
    }

    private struct Entry: Sendable {
        let rule: MailRule
        let condition: Condition
    }

    private struct Specificity: Comparable {
        let authority: Int
        let tier: Int
        let length: Int

        init(_ rule: MailRule, tier: Int, length: Int = 0) {
            authority = rule.isPreference ? 0 : 1
            self.tier = tier
            self.length = length
        }

        static func < (left: Self, right: Self) -> Bool {
            (left.authority, left.tier, left.length) < (right.authority, right.tier, right.length)
        }
    }

    private let senders: [String: [Entry]]
    private let kinds: [MailKind: [MailRule]]

    init(_ rules: [MailRule]) {
        let ordered = rules.sorted(by: MailRule.newer)
        senders = ordered.reduce(into: [:]) { result, rule in
            switch rule.match {
            case .kind: return
            case .sender(let address): result[address, default: []].append(Entry(rule: rule, condition: .any))
            case .subject(let phrases, let address):
                let folded = phrases.map(SubjectText.folded)
                result[address, default: []].append(Entry(rule: rule, condition: .phrases(folded)))
            case .exactSubject(let subject, let address):
                let folded = SubjectText.folded(subject)
                result[address, default: []].append(Entry(rule: rule, condition: .exactly(folded)))
            }
        }
        kinds = ordered.reduce(into: [:]) { result, rule in
            guard case .kind(let kind) = rule.match else { return }
            result[kind, default: []].append(rule)
        }
    }

    func matches(address: String, subject: String) -> [MailRule] {
        let entries = senders[address.lowercased()] ?? []
        guard !entries.isEmpty || !kinds.isEmpty else { return [] }
        let text = entries.contains { $0.condition.tier > 0 } ? SubjectText.folded(subject) : ""
        let bySender = entries.compactMap { entry -> (MailRule, Specificity)? in
            entry.condition.matchedLength(in: text).map { length in
                (entry.rule, Specificity(entry.rule, tier: entry.condition.tier, length: length))
            }
        }
        let kind = kinds.isEmpty ? nil : MailKind.recognize(address: address, subject: subject)
        let byKind = (kind.flatMap { kinds[$0] } ?? []).filter { rule in
            !rule.isPreference || rule.include != false || kind?.isRoutine(subject: subject, from: address) == true
        }
        return (bySender + byKind.map { ($0, Specificity($0, tier: 1)) })
            .sorted { $0.1 == $1.1 ? MailRule.newer($0.0, $1.0) : $0.1 > $1.1 }
            .map(\.0)
    }

    func isOverridden(_ preference: MailRule) -> Bool {
        let explicit: [MailRule]
        switch preference.match {
        case .kind(let kind): explicit = kinds[kind] ?? []
        case .exactSubject(let subject, let address): explicit = matches(address: address, subject: subject)
        case .sender(let address), .subject(_, let address): explicit = (senders[address] ?? []).map(\.rule)
        }
        return explicit.contains { !$0.isPreference && $0.include != nil }
    }

    func matches(_ message: MailMessage, in thread: MailThread) -> [MailRule] {
        matches(address: message.address, subject: thread.subject(of: message))
    }
}

extension MailThread {
    public func subject(of message: MailMessage) -> String {
        message.subject ?? (message.id == latest.id ? subject : "")
    }
}
