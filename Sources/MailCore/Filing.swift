public enum MailSpace: String, Codable, CaseIterable, Sendable {
    case work = "Work"
    case personal = "Personal"

    public var address: String {
        self == .work ? "studio@example.com" : "me@example.com"
    }

    public var sections: [Mailbox] {
        Mailbox.allCases.filter { destinations.contains($0.folder) }
    }

    public var destinations: [Mailbox] {
        [.inbox, self == .work ? .projects : .receipts, .settled]
    }
}

public enum Mailbox: String, CaseIterable, Identifiable, Sendable {
    case inbox = "Inbox"
    case unread = "Unread"
    case conversations = "Conversations"
    case newsletters = "Newsletters"
    case projects = "Projects"
    case receipts = "Receipts"
    case settled = "Settled"

    public var id: Self { self }

    public var folder: Mailbox {
        switch self {
        case .unread, .conversations, .newsletters: .inbox
        default: self
        }
    }

    func includes(_ thread: MailThread) -> Bool {
        switch self {
        case .unread: thread.unread
        case .conversations: thread.messages.count > 1
        case .newsletters:
            if case .html = thread.latest.body { true } else { false }
        default: true
        }
    }
}

public struct AccountMail: Sendable {
    public let space: MailSpace
    public private(set) var inbox: Inbox
    public private(set) var mailbox = Mailbox.inbox
    public private(set) var largeSample = false
    private var threads: [MailThread]
    private var selections: [Mailbox: Int] = [:]
    private var locations: [Int: Mailbox] = [:]
    private struct Filing: Sendable {
        let id: Int
        let source: Mailbox
        let destination: Mailbox
    }
    private var history: [Filing] = []

    public init(space: MailSpace, threads: [MailThread]) {
        self.space = space
        self.threads = threads
        inbox = Inbox(threads: threads)
    }

    public var lastDestination: Mailbox? { history.last?.destination }

    public mutating func choose(_ folder: Mailbox) {
        guard mailbox != folder, space.destinations.contains(folder.folder) else { return }
        selections[mailbox] = inbox.selected?.id
        mailbox = folder
        reload()
        if let selected = selections[mailbox] { select(selected) }
    }

    public mutating func select(_ identifier: Int) { inbox.select(id: identifier) }

    public mutating func move(by offset: Int) { inbox.move(by: offset) }

    public mutating func toggleSample() {
        guard space == .work else { return }
        let selected = inbox.selected?.id
        largeSample.toggle()
        threads = SampleMail.work(count: largeSample ? 10_000 : 12)
        reload()
        if let selected { select(selected) }
    }

    public mutating func reveal(_ identifier: Int) {
        if !threads.contains(where: { $0.id == identifier }), !largeSample, space == .work { toggleSample() }
        choose(locations[identifier] ?? .inbox)
        select(identifier)
    }

    public mutating func file(in destination: Mailbox) {
        guard let index = inbox.selectedIndex, let thread = inbox.selected,
            destination != mailbox.folder, space.destinations.contains(destination)
        else { return }
        history.append(Filing(id: thread.id, source: mailbox, destination: destination))
        locations[thread.id] = destination
        reload()
        inbox.move(by: index)
    }

    public mutating func undo() {
        guard let action = history.popLast() else { return }
        locations[action.id] = action.source.folder
        if action.id > 12 && !largeSample && space == .work { toggleSample() }
        mailbox = action.source
        reload()
        select(action.id)
    }

    private mutating func reload() {
        inbox = Inbox(
            threads: threads.filter { thread in
                (locations[thread.id] ?? .inbox) == mailbox.folder && mailbox.includes(thread)
            })
    }
}
