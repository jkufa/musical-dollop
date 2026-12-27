package enum DesignMail: String, CaseIterable, Identifiable {
    case conversation, replies, categorized, long

    package var id: Self { self }

    package func thread(unread: Bool) -> MailThread {
        let index = Self.allCases.firstIndex(of: self) ?? 0
        let messages = (0..<messageCount).map { offset in
            MailMessage(
                id: index * 10 + offset, sender: sender, address: "studio@example.com", timestamp: timestamp,
                body: .plain(preview))
        }
        return MailThread(
            id: index, subject: subject, preview: preview, unread: unread, earlier: Array(messages.dropLast()),
            latest: messages[messageCount - 1])
    }

    package func focus(in thread: MailThread) -> FocusRow? {
        switch self {
        case .conversation, .long: nil
        case .replies:
            thread.messages.suffix(3).first.map { match in
                FocusRow(
                    message: match, preview: match.preview,
                    newerCount: thread.messages.reversed().prefix { $0.id != match.id }.count, inFocus: true,
                    category: nil)
            }
        case .categorized:
            FocusRow(message: thread.latest, preview: preview, newerCount: 0, inFocus: false, category: "Travel")
        }
    }

    private var messageCount: Int {
        switch self {
        case .conversation: 3
        case .replies: 4
        case .categorized, .long: 1
        }
    }

    private var sender: String {
        switch self {
        case .conversation: "Ari Bell"
        case .replies: "Mina Park"
        case .categorized: "Harbor Ferries"
        case .long: "Elena Rossi · Northside Community Printmaking Workshop"
        }
    }

    private var subject: String {
        switch self {
        case .conversation: "Friday’s studio walkthrough"
        case .replies: "Rooftop session"
        case .categorized: "Your Saturday crossing"
        case .long: "A change to the entrance for this weekend’s open studio and a note about collecting prints"
        }
    }

    private var preview: String {
        switch self {
        case .conversation:
            "Could you bring the new proofs? We’ll start in the gallery at ten and look at them in daylight."
        case .replies: "Can you send me the mix with the rain still in it? That’s my favorite part."
        case .categorized: "Boarding opens at 8:40 AM. Bring a jacket if you plan to sit on the upper deck."
        case .long:
            "Please come through the courtyard on Mercer Street this weekend. The front door will be closed while we "
                + "reinstall the glass."
        }
    }

    private var timestamp: String {
        switch self {
        case .conversation: "10:42 AM"
        case .replies: "9:54 AM"
        case .categorized: "Yesterday"
        case .long: "Dec 18"
        }
    }
}
