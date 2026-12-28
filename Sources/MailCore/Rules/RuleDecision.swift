import Foundation

struct RuleDecision: Codable, Equatable, Sendable {
    struct Category: Codable, Equatable, Sendable {
        let name: String
        let rule: UUID
    }

    struct Focus: Codable, Equatable, Sendable {
        let include: Bool
        let rule: UUID
        var exception: Bool?
    }

    let thread: Int
    var category: Category?
    var messages: [Int: Focus] = [:]

    var isEmpty: Bool { category == nil && messages.isEmpty }
}

extension RuleDecision.Category {
    init?(_ rule: MailRule?) {
        guard let rule, let name = rule.category else { return nil }
        self.init(name: name, rule: rule.id)
    }
}

extension RuleDecision.Focus {
    init?(_ rule: MailRule?) {
        guard let rule, let include = rule.include else { return nil }
        self.init(include: include, rule: rule.id)
    }
}

extension MailDatabase {
    func ruleDecision(for thread: Int, in space: MailSpace) throws -> RuleDecision? {
        do {
            let record = try records(RuleDecision.self, in: space, category: "rule-decision", key: String(thread)).first
            return record?.thread == thread ? record : nil
        } catch is DecodingError {
            return nil
        }
    }

    func save(_ decision: RuleDecision, in space: MailSpace) throws {
        let key = String(decision.thread)
        if decision.isEmpty {
            try remove(in: space, category: "rule-decision", key: key)
        } else {
            try put(decision, in: space, category: "rule-decision", key: key)
        }
    }

    func applyRules(
        to threads: [MailThread], after cached: [MailThread], for identity: MailIdentity, now: Date = .now
    ) throws {
        let space = identity.space
        let clockTolerance: TimeInterval = 600
        try transaction {
            let recorded = try arrivalBoundary(for: identity)
            let boundary = (recorded ?? ArrivalBoundary()).including(cached, now: now)
            let isUpgrade = recorded == nil && !cached.isEmpty
            let updated = isUpgrade ? boundary.excludingHistory(before: now) : boundary
            if updated != recorded { try save(updated, for: identity) }
            let arrivals = MailArrivals(
                after: cached, boundary: boundary, now: now.addingTimeInterval(clockTolerance))
            let received = threads.compactMap { thread -> (MailThread, [MailMessage])? in
                let messages = thread.messages.filter { arrivals.includes($0, since: .distantPast) }
                return messages.isEmpty ? nil : (thread, messages)
            }
            guard !received.isEmpty else { return }
            let saved = try mailRules(in: space)
            guard !saved.rules.isEmpty else { return }
            let rules = MailRuleSet(saved.rules)
            let blocked = Set(try self.rules(in: space).map(\.address))
            let reminded = Set(try reminders(in: space).map(\.thread))
            for (thread, messages) in received {
                let matches = messages.compactMap { message -> (MailMessage, FocusEffects<MailRule>)? in
                    let eligible = rules.matches(message, in: thread).filter { rule in
                        recorded?.predates(rule) == true || arrivals.includes(message, since: rule.updated)
                    }
                    return eligible.isEmpty ? nil : (message, FocusEffects(eligible))
                }
                guard !matches.isEmpty, let choices = try manualChoices(for: thread.id, in: space) else { continue }
                let previous = try ruleDecision(for: thread.id, in: space)
                var decision = previous ?? RuleDecision(thread: thread.id)
                if !choices.category, decision.category == nil {
                    decision.category = matches.lazy.compactMap { RuleDecision.Category($0.1.category) }.first
                }
                for (message, effects) in matches where decision.messages[message.id] == nil {
                    guard let focus = RuleDecision.Focus(effects.focus), focus.include || !saved.damaged,
                        !choices.messages.contains(message.id),
                        !blocked.contains(message.address.lowercased()), focus.include || !reminded.contains(thread.id)
                    else { continue }
                    decision.messages[message.id] = focus
                }
                if decision != previous ?? RuleDecision(thread: thread.id) { try save(decision, in: space) }
            }
        }
    }

    func bringBack(_ thread: Int, in space: MailSpace) throws {
        guard var decision = try ruleDecision(for: thread, in: space),
            decision.messages.values.contains(where: { !$0.include })
        else { return }
        decision.messages = decision.messages.mapValues { focus in
            focus.include ? focus : RuleDecision.Focus(include: true, rule: focus.rule)
        }
        try save(decision, in: space)
    }

    func manualChoices(for thread: Int, in space: MailSpace) throws -> (category: Bool, messages: Set<Int>)? {
        do {
            let record = try focusRecord(for: thread, in: space)
            let filed = try placement(thread, in: space)?.category != nil
            return (record?.category != nil || filed, Set(record?.messages.keys.map(\.self) ?? []))
        } catch is DecodingError {
            return nil
        } catch MailStoreError.malformed {
            return nil
        }
    }
}

extension AccountMail {
    public mutating func restoreRules(from database: MailDatabase) throws {
        let cached = Set(cachedThreads.map(\.id))
        let saved = try database.recordKeys(in: space, category: "rule-decision").compactMap(Int.init)
            .filter(cached.contains)
            .compactMap { try database.ruleDecision(for: $0, in: space) }
        let restored = Dictionary(saved.map { ($0.thread, $0) }, uniquingKeysWith: { first, _ in first })
        guard restored != automatic else { return }
        automatic = restored
        reloadAfterEdit()
    }

    public func rules(matching target: MailTarget, from rules: [MailRule]) -> [MailRule] {
        guard let thread = thread(target.thread),
            let message = thread.messages.first(where: { $0.id == target.message }), acceptsRules(message)
        else { return [] }
        return MailRuleSet(rules).matches(message, in: thread)
    }

    public func acceptsRules(_ message: MailMessage) -> Bool {
        if message.remoteID != nil { return message.isIncoming }
        return message.outgoing != true && !message.address.isEmpty && message.address.lowercased() != space.address
    }
}

extension AccountMail {
    public func targets(from address: String) -> [MailTarget] {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cachedThreads.flatMap { thread in
            thread.messages.filter { $0.address.lowercased() == address && acceptsRules($0) }
                .map { MailTarget(thread: thread.id, message: $0.id) }
        }
    }

    public func suggestedPhrase(for message: MailMessage, in thread: MailThread) -> String {
        let others = targets(from: message.address).filter { $0.message != message.id }.prefix(20)
            .compactMap { target -> String? in
                guard let thread = self.thread(target.thread) else { return nil }
                return thread.messages.first { $0.id == target.message }.map(thread.subject)
            }
        return SubjectText.suggestedPhrase(for: thread.subject(of: message), comparedTo: others)
    }
}
