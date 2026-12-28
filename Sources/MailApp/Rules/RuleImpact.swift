import MailCore

struct RuleImpact {
    struct Sample: Identifiable {
        let id: MailTarget
        let sender: String
        let subject: String
        let timestamp: String
        let matched: Bool
        let effect: String?
    }

    let summary: String
    let samples: [Sample]

    init(_ preview: RulePreview, mail: AccountMail, draft: RuleDraft) {
        let changes = preview.categoryChanges
        let visibility = preview.unchangedVisibility
        let categories = Dictionary(
            uniqueKeysWithValues: changes.map { ($0.thread, $0.destination ?? "Uncategorized") })
        let groups = Dictionary(grouping: categories.values, by: { $0 })
        let kept = visibility.values.count { $0 }
        let focus = [
            Self.count(preview.leavingFocus.count, "leaves Focus", "leave Focus"),
            Self.count(preview.enteringFocus.count, "returns to Focus", "return to Focus"),
            Self.count(kept, "stays in Focus", "stay in Focus"),
            Self.count(visibility.count - kept, "loses its Focus rule", "lose their Focus rule"),
        ].compactMap(\.self)
        let filing = groups.keys.sorted().map { category in
            let count = groups[category]?.count ?? 0
            return count == 1 ? "1 conversation moves to " + category : "\(count) conversations move to " + category
        }
        summary = (focus + filing).joined(separator: " · ")
        var effects = visibility.mapValues { $0 ? "Stays in Focus" : "Stops automatic inclusion" }
        for target in preview.leavingFocus { effects[target] = "Leaves Focus" }
        for target in preview.enteringFocus { effects[target] = "Returns to Focus" }
        samples = Self.rows(
            preview, mail: mail, draft: draft, effects: effects, categories: categories)
    }

    private static func count(_ number: Int, _ one: String, _ many: String) -> String? {
        number == 0 ? nil : number == 1 ? "1 email " + one : "\(number) emails " + many
    }

    private static func rows(
        _ preview: RulePreview, mail: AccountMail, draft: RuleDraft, effects: [MailTarget: String],
        categories: [Int: String]
    ) -> [Sample] {
        let matches = Set(preview.matches)
        let senders = Set([.subject, .exactSubject].contains(draft.scope) ? mail.targets(from: draft.address) : [])
        let matchedThreads = Set(matches.map(\.thread))
        var affected: [Sample] = []
        var similar: [Sample] = []
        var others: [Sample] = []
        for thread in mail.cachedThreads {
            var category = categories[thread.id]
            for message in thread.messages.reversed() where mail.acceptsRules(message) {
                let target = MailTarget(thread: thread.id, message: message.id)
                let matched = matches.contains(target)
                var labels = [effects[target]].compactMap(\.self)
                if let destination = category, matched || !matchedThreads.contains(thread.id) {
                    labels.append("Moves to " + destination)
                    category = nil
                }
                guard !labels.isEmpty || matched || senders.contains(target) else { continue }
                if !matched && !labels.isEmpty { labels.insert("Previously matched", at: 0) }
                let row = Sample(
                    id: target, sender: message.sender, subject: thread.subject(of: message),
                    timestamp: message.timestamp, matched: matched,
                    effect: labels.isEmpty ? nil : labels.joined(separator: " · "))
                if !labels.isEmpty {
                    affected.append(row)
                } else if matched {
                    similar.append(row)
                } else {
                    others.append(row)
                }
            }
        }
        return affected + similar + others
    }
}
