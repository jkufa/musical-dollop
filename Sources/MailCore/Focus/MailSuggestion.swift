import Foundation

public struct MailTarget: Hashable, Sendable {
    public let thread: Int
    public let message: Int

    public init(thread: Int, message: Int) {
        self.thread = thread
        self.message = message
    }
}

public struct MailSuggestion: Equatable, Sendable {
    public let category: String?
    public let removeFromFocus: Bool

    public init(category: String?, removeFromFocus: Bool) {
        self.category = category
        self.removeFromFocus = removeFromFocus
    }
}

extension AccountMail {
    public func newSuggestionTargets(since date: Date, comparedTo previous: AccountMail) -> [MailTarget] {
        guard space == previous.space else { return [] }
        let arrivals = MailArrivals(after: previous.cachedThreads, now: .now)
        return cachedThreads.flatMap { thread in
            thread.messages.filter { arrivals.includes($0, since: date) }
                .map { MailTarget(thread: thread.id, message: $0.id) }
        }
    }

    public func suggestionRequest(
        for target: MailTarget, categories: [String], automaticSince date: Date? = nil
    ) -> FocusRequest? {
        candidate(for: target, categories: categories, automaticSince: date)?.request
    }

    public func suggestion(
        for target: MailTarget, request: FocusRequest, prediction: FocusPrediction, categories: [String]
    ) -> MailSuggestion? {
        guard request.context.isEmpty, request.examples.isEmpty,
            let candidate = candidate(for: target, categories: categories),
            candidate.request.message == request.message
        else { return nil }

        var item = FocusItem(message: request.message)
        item.resolve(.success(prediction), elapsedMS: 0, categories: request.categories)
        let category = item.category.flatMap { name in
            candidate.request.categories.contains(name) && MailFocus.categoryName(name) == name ? name : nil
        }
        let remove = candidate.canRemove && !item.inFocus
        guard category != nil || remove else { return nil }
        return MailSuggestion(category: category, removeFromFocus: remove)
    }

    private func candidate(for target: MailTarget, categories: [String], automaticSince date: Date? = nil)
        -> (request: FocusRequest, canRemove: Bool)?
    {
        guard let thread = thread(target.thread),
            let message = thread.messages.first(where: { $0.id == target.message }),
            message.isIncoming, location(thread.id) == .inbox,
            placements[thread.id]?.finished?.contains(message.id) != true,
            canChangeFocus(thread: thread.id, message: message)
        else { return nil }
        if let date, message.inboxArrival(since: date, through: .now) == nil { return nil }

        let latest = thread.latest.id == message.id
        let record = focus[thread.id]
        let canCategorize = latest && record?.category == nil && category(for: thread.id) == nil
        let decided = record?.messages[message.id] != nil || automatic[thread.id]?.messages[message.id] != nil
        let kept = FocusEffects(preferred.matches(message, in: thread)).focus?.include == true
        let canRemove = !decided && !kept && !reminded.contains(thread.id)
        let subject = message.subject ?? (latest ? thread.subject : "")
        guard canRemove || (canCategorize && !categories.isEmpty), let text = message.suggestionText(subject: subject)
        else { return nil }
        let input = FocusMessage(
            id: String(message.id), threadID: String(thread.id), sender: message.sender, address: message.address,
            subject: subject, text: text)
        return (FocusRequest(message: input, categories: canCategorize ? categories : []), canRemove)
    }
}

extension MailMessage {
    fileprivate func suggestionText(subject: String) -> String? {
        guard !needsHTMLText else { return nil }
        let text = readableText
        guard text.utf8.count + subject.utf8.count < 24 * 1024, !text.utf8.contains(0),
            text.unicodeScalars.contains(where: { scalar in
                !scalar.properties.isWhitespace && !scalar.properties.isDefaultIgnorableCodePoint
                    && !CharacterSet.controlCharacters.contains(scalar)
            })
        else { return nil }
        switch text {
        case "This message couldn’t be displayed.", "This message is large. Open Gmail to read it in full.",
            "Open this message in iCloud Mail to read the full content.":
            return nil
        default: return text
        }
    }
}
