import Foundation

public struct MailRule: Codable, Equatable, Identifiable, Sendable {
    public enum Match: Codable, Hashable, Sendable {
        case kind(MailKind)
        case sender(String)
        case subject([String], from: String)
        case exactSubject(String, from: String)
    }

    public enum Origin: String, Codable, Sendable {
        case onboarding
    }

    public let id: UUID
    public let match: Match
    public let category: String?
    public let include: Bool?
    public let updated: Date
    public let origin: Origin?

    public init?(
        id: UUID = UUID(), match: Match, category: String? = nil, include: Bool? = nil, updated: Date = .now,
        origin: Origin? = nil
    ) {
        self.id = id
        self.match = match.normalized
        self.category = category
        self.include = include
        self.updated = updated
        self.origin = origin
        guard isValid else { return nil }
    }

    public static func validAddress(_ address: String) -> Bool {
        WireAddress.valid(address.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func preset(_ kind: MailKind) -> MailRule? {
        MailRule(
            match: .kind(kind), category: kind == .linkedInMessages ? nil : "Jobs", include: kind != .linkedInJobs)
    }

    public var isPreference: Bool { origin == .onboarding }

    public func covers(_ other: MailRule) -> Bool { origin == other.origin && match.key == other.match.key }

    var isValid: Bool {
        guard category != nil || include != nil, category.map({ MailFocus.categoryName($0) == $0 }) ?? true
        else { return false }
        if isPreference {
            guard include != nil, category == nil else { return false }
            switch match {
            case .sender, .subject: return false
            case .exactSubject, .kind: break
            }
        }
        switch match {
        case .kind: return true
        case .sender(let address): return WireAddress.valid(address)
        case .subject(let phrases, let address):
            return WireAddress.valid(address) && (1...20).contains(phrases.count)
                && phrases.allSatisfy { (2...200).contains(SubjectText.folded($0).count) }
        case .exactSubject(let subject, let address):
            return WireAddress.valid(address) && (2...200).contains(SubjectText.folded(subject).count)
        }
    }
}

extension MailRule: FocusEffect {}

extension MailRule.Match {
    fileprivate var normalized: Self {
        func normalized(_ address: String) -> String {
            address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func collapsed(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        switch self {
        case .kind: return self
        case .exactSubject(let subject, let address):
            return .exactSubject(collapsed(subject), from: normalized(address))
        case .sender(let address): return .sender(normalized(address))
        case .subject(let subjects, let address):
            let phrases = subjects.map(collapsed)
            var seen: Set<String> = []
            return .subject(
                phrases.filter { !$0.isEmpty && seen.insert(SubjectText.folded($0)).inserted },
                from: normalized(address))
        }
    }

    var key: Self {
        switch self {
        case .kind, .sender: self
        case .subject(let phrases, let address):
            .subject(phrases.map(SubjectText.folded).sorted(), from: address)
        case .exactSubject(let subject, let address): .exactSubject(SubjectText.folded(subject), from: address)
        }
    }
}

public enum MailRuleError: Error {
    case duplicate, changed, stalePreview, damaged
}

extension MailDatabase {
    public func mailRules(in space: MailSpace) throws -> (rules: [MailRule], damaged: Bool) {
        let keys = try recordKeys(in: space, category: "mail-rule")
        let rules = try keys.compactMap { try mailRule($0, in: space) }
        return (rules.sorted(by: MailRule.newer), rules.count != keys.count)
    }

    func mailRule(_ key: String, in space: MailSpace) throws -> MailRule? {
        do {
            let rule = try records(MailRule.self, in: space, category: "mail-rule", key: key).first
            return rule.flatMap { $0.isValid && $0.id.uuidString == key ? $0 : nil }
        } catch is DecodingError {
            return nil
        }
    }

    func put(_ rule: MailRule, in space: MailSpace) throws {
        try put(rule, in: space, category: "mail-rule", key: rule.id.uuidString)
    }

    func removeRule(_ id: UUID, in space: MailSpace) throws {
        try remove(in: space, category: "mail-rule", key: id.uuidString)
    }

    public func delete(_ rule: MailRule, in space: MailSpace) throws {
        try transaction {
            guard try mailRule(rule.id.uuidString, in: space) == rule else { throw MailRuleError.changed }
            try removeRule(rule.id, in: space)
        }
    }
}

extension MailRule {
    static func newer(_ left: MailRule, _ right: MailRule) -> Bool {
        (left.updated, left.id.uuidString) > (right.updated, right.id.uuidString)
    }
}
