import Foundation

public struct FocusChoice: Sendable {
    let match: MailRule.Match
    let keep: Bool
    let previous: MailRule?

    public init(_ sample: MailSample, keep: Bool) {
        match = sample.match
        self.keep = keep
        previous = sample.preference
    }
}

extension MailSample {
    public func saved(among rules: [MailRule]) -> MailSample {
        MailSample(
            match: match, target: target, sender: sender, subject: subject, timestamp: timestamp,
            preference: rules.first { $0.isPreference && $0.match.key == match.key })
    }
}

extension AccountMail {
    public mutating func prefer(_ rules: [MailRule]) {
        preferred = MailRuleSet(rules)
        if let original = ruleUndo?.edit?.previous,
            rules.contains(where: { $0.id != original.id && original.covers($0) })
        {
            ruleUndo = nil
        }
    }
}

extension MailDatabase {
    public func focusSetupSelection(in space: MailSpace) throws -> Bool? {
        try records(Bool.self, in: space, category: "focus-setup", key: "answered").first
    }

    public func answerFocusSetup(in space: MailSpace, included: Bool = true) throws {
        try put(included, in: space, category: "focus-setup", key: "answered")
    }

    public func save(_ choices: [FocusChoice], in space: MailSpace, now: Date = .now) throws -> [MailRule] {
        try transaction {
            let current = try mailRules(in: space).rules
            var seen: Set<MailRule.Match> = []
            for choice in choices {
                let rule = MailRule(
                    id: choice.previous?.id ?? UUID(), match: choice.match, include: choice.keep, updated: now,
                    origin: .onboarding)
                guard let rule else { throw MailStoreError.invalidChange }
                guard seen.insert(rule.match.key).inserted else { throw MailRuleError.duplicate }
                guard current.first(where: rule.covers) == choice.previous else { throw MailRuleError.changed }
                if choice.previous?.include != choice.keep { try put(rule, in: space) }
            }
            try answerFocusSetup(in: space)
            return try mailRules(in: space).rules
        }
    }
}
