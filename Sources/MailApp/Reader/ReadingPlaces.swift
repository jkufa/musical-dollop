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
        if let place = saved.first(where: { $0.conversation == conversation }), returning { return place }
        saved.removeAll { $0.conversation.thread == conversation.thread }
        return nil
    }

    mutating func returning(to thread: MailThread.ID) { open = thread }

    mutating func save(_ place: Saved) {
        saved = saved.filter { $0.conversation.thread != place.conversation.thread }.suffix(Self.limit - 1) + [place]
    }
}
