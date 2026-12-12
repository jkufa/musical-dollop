public enum MailSpace: String, Codable, CaseIterable, Sendable {
    case work = "Work"
    case personal = "Personal"

    public var address: String {
        self == .work ? "studio@example.com" : "me@example.com"
    }

    public var sections: [Mailbox] {
        Mailbox.allCases.filter { $0.isCollection || destinations.contains($0.folder) }
    }

    public var destinations: [Mailbox] {
        [.inbox, self == .work ? .projects : .receipts, .settled]
    }
}

public enum Mailbox: String, Codable, CaseIterable, Identifiable, Sendable {
    case inbox = "Inbox"
    case unread = "Unread"
    case conversations = "Conversations"
    case newsletters = "Newsletters"
    case projects = "Projects"
    case receipts = "Receipts"
    case drafts = "Drafts"
    case outbox = "Outbox"
    case reminders = "Reminders"
    case settled = "Settled"

    public var id: Self { self }

    public var isCollection: Bool { self == .drafts || self == .outbox || self == .reminders }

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
    public var search: String { results?.query ?? "" }
    public var threadCount: Int { catalog.threads.count }
    private var results: SearchResults?

    public struct SearchResults: Sendable {
        fileprivate let catalog: MailCatalog
        fileprivate let query: String
        fileprivate let threads: [MailThread]
    }

    public var aliases: [String] {
        catalog.aliases
    }

    public mutating func filter(_ query: String) {
        apply(SearchResults(catalog: catalog, query: query, threads: catalog.matching(query, in: space)))
    }

    @concurrent
    public func matching(_ query: String) async -> SearchResults? {
        await Task.yield()
        let threads = catalog.matching(query, in: space, cancelled: { Task.isCancelled })
        guard !Task.isCancelled else { return nil }
        return SearchResults(catalog: catalog, query: query, threads: threads)
    }

    public mutating func apply(_ results: SearchResults) {
        guard results.catalog === catalog else { return }
        let selected = inbox.selected?.id
        self.results = results
        reload()
        if let selected { select(selected) }
    }

    public private(set) var rules: [SenderRule] = []

    public func location(_ id: Int) -> Mailbox { locations[id] ?? .inbox }

    public mutating func apply(_ placements: [Placement], rules: [SenderRule]) {
        let selected = inbox.selected?.id
        locations = Dictionary(uniqueKeysWithValues: placements.map { ($0.thread, $0.destination) })
        self.rules = rules
        history.removeAll { locations[$0.id] != $0.destination }
        reload()
        if let selected { select(selected) }
    }

    private var snoozed: Set<Int> = []

    public mutating func applyReminders(_ reminders: [Reminder]) {
        let updated = Set(reminders.filter { $0.kind == .snooze && !$0.ready }.map(\.thread))
        guard updated != snoozed else { return }
        let selected = inbox.selected?.id
        let index = inbox.selectedIndex ?? 0
        snoozed = updated
        reload()
        inbox.move(by: index)
        if let selected { select(selected) }
    }

    private let samplesAllowed: Bool

    public func thread(_ identifier: Int) -> MailThread? {
        catalog.threads.first { $0.id == identifier }
    }

    public mutating func updateInbox(from prepared: AccountMail) {
        guard !samplesAllowed, !prepared.samplesAllowed, prepared.space == space else { return }
        catalog = prepared.catalog
        filter(search)
    }

    private var catalog: MailCatalog
    private var selections: [Mailbox: Int] = [:]
    private var locations: [Int: Mailbox] = [:]
    private struct Filing: Sendable {
        let id: Int
        let search: String
        let source: Mailbox
        let destination: Mailbox
    }
    private var history: [Filing] = []

    public init(space: MailSpace, threads: [MailThread], samplesAllowed: Bool = true) {
        self.samplesAllowed = samplesAllowed
        self.space = space
        catalog = MailCatalog(threads)
        inbox = Inbox(threads: threads)
    }

    public var lastFiled: Int? { history.last?.id }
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

    public struct LargeSample: Sendable {
        fileprivate let results: SearchResults

        @concurrent
        public static func prepare(query: String) async -> Self? {
            guard !Task.isCancelled else { return nil }
            let sample = AccountMail(space: .work, threads: SampleMail.work(count: 10_000))
            guard let results = await sample.matching(query) else { return nil }
            return Self(results: results)
        }
    }

    public mutating func expandSample(_ prepared: LargeSample) {
        guard samplesAllowed, space == .work, !largeSample, prepared.results.query == search else { return }
        catalog = prepared.results.catalog
        largeSample = true
        apply(prepared.results)
    }

    public mutating func toggleSample() {
        guard samplesAllowed, space == .work else { return }
        largeSample.toggle()
        catalog = MailCatalog(SampleMail.work(count: largeSample ? 10_000 : 12))
        filter(search)
    }

    public mutating func reveal(_ identifier: Int) {
        if !catalog.threads.contains(where: { $0.id == identifier }), !largeSample, space == .work { toggleSample() }
        if !search.isEmpty { filter("") }
        choose(locations[identifier] ?? .inbox)
        select(identifier)
    }

    public mutating func file(in destination: Mailbox) {
        guard let index = inbox.selectedIndex, let thread = inbox.selected,
            destination != mailbox.folder, space.destinations.contains(destination)
        else { return }
        history.append(Filing(id: thread.id, search: search, source: mailbox, destination: destination))
        locations[thread.id] = destination
        reload()
        inbox.move(by: index)
    }

    public mutating func undo() {
        guard let action = history.popLast() else { return }
        locations[action.id] = action.source.folder
        if action.id > 12 && !largeSample && space == .work { toggleSample() }
        mailbox = action.source
        filter(action.search)
        select(action.id)
    }

    private mutating func reload() {
        let hidden = Set(rules.map(\.address))
        inbox = Inbox(
            threads: (results?.threads ?? catalog.threads).filter { thread in
                (locations[thread.id] ?? .inbox) == mailbox.folder && mailbox.includes(thread)
                    && (mailbox.folder != .inbox
                        || (!snoozed.contains(thread.id)
                            && (hidden.isEmpty || !hidden.contains(thread.latest.address.lowercased()))))
            })
    }
}
