import MailCore

struct ReadingPlaces {
    struct Conversation: Equatable {
        let thread: MailThread.ID
        let latest: MailMessage.ID
        let focusTarget: MailMessage.ID?
    }

    struct Saved {
        let conversation: Conversation
        let place: ReadingPlace
        let history: ThreadHistory
    }

    static let limit = 20
    private(set) var saved: [Saved] = []
    private var open: MailThread.ID?

    mutating func reopen(_ conversation: Conversation, replying: Bool) -> Saved? {
        let returning = replying || open == conversation.thread
        open = conversation.thread
        let known = saved.first { $0.conversation.thread == conversation.thread }
        saved.removeAll { $0.conversation.thread == conversation.thread }
        guard returning, let known, known.conversation.latest == conversation.latest,
            replying || known.conversation.focusTarget == conversation.focusTarget
        else { return nil }
        let reopened = Saved(conversation: conversation, place: known.place, history: known.history)
        save(reopened)
        return reopened
    }

    mutating func returning(to thread: MailThread.ID) { open = thread }

    mutating func save(_ place: Saved) {
        saved = saved.filter { $0.conversation.thread != place.conversation.thread }.suffix(Self.limit - 1) + [place]
    }
}
