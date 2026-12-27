import Foundation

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
    case allMail = "All Mail"
    case category = "Category"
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

    func includes(_ thread: MailThread, matching message: MailMessage) -> Bool {
        switch self {
        case .conversations: thread.messages.count > 1
        case .newsletters:
            if case .html = message.body { true } else { false }
        default: true
        }
    }
}

public struct AccountMail: Sendable {
    public let space: MailSpace
    public private(set) var inbox: Inbox
    public var mailbox: Mailbox { section.mailbox }
    public var selectedCategory: String? { section.category }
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

    public func location(_ id: Int) -> Mailbox { placements[id]?.destination ?? .inbox }

    public mutating func apply(_ placements: [Placement], rules: [SenderRule]) {
        let selected = inbox.selected?.id
        self.placements = Dictionary(uniqueKeysWithValues: placements.map { ($0.thread, $0) })
        self.rules = rules
        history.removeAll { self.placements[$0.id] != $0.applied }
        reload()
        if let selected { select(selected) }
    }

    public mutating func restoreFiling(
        from database: MailDatabase, for identity: MailIdentity? = nil
    ) throws {
        let placements =
            if let identity, identity.space == space {
                try database.reconcileFiling(with: catalog.threads, in: space).placements
            } else {
                try database.placements(in: space)
            }
        apply(placements, rules: try database.rules(in: space))
        guard history.contains(where: { $0.applied.owner != nil }) else { return }
        let pending = try database.pending(in: space)
        for index in history.indices {
            let action = history[index]
            guard let owner = action.applied.owner,
                let delivery = pending.first(where: { $0.id == owner && $0.settledThread == action.id }),
                let saved = delivery.previousLocation, saved.thread == action.id
            else { continue }
            history[index].previous = saved
        }
    }

    public func saveLocation(thread id: Int, to database: MailDatabase, replacing prior: AccountMail? = nil) throws {
        try database.transaction {
            if let prior {
                guard prior.space == space, try database.placement(id, in: space) == prior.placements[id] else {
                    throw MailStoreError.conflict
                }
            }
            if let placement = placements[id] {
                try database.save(placement, in: space)
            } else {
                try database.remove(in: space, category: "location", key: String(id))
            }
        }
    }

    private(set) var snoozed: Set<Int> = []
    private(set) var reminded: Set<Int> = []

    public mutating func applyReminders(_ reminders: [Reminder]) {
        reminded = Set(reminders.map(\.thread))
        ruleUndo?.awakened.formUnion(reminders.lazy.filter(\.ready).map(\.thread))
        let updated = Set(reminders.filter { $0.kind == .snooze && !$0.ready }.map(\.thread))
        guard updated != snoozed else { return }
        snoozed = updated
        reloadAfterEdit()
    }

    private let samplesAllowed: Bool

    public var cachedThreads: [MailThread] { catalog.threads }

    public func thread(_ identifier: Int) -> MailThread? {
        catalog.threads.first { $0.id == identifier }
    }

    public mutating func updateInbox(from prepared: AccountMail) {
        guard !samplesAllowed, !prepared.samplesAllowed, prepared.space == space else { return }
        catalog = prepared.catalog
        filter(search)
    }

    struct Section: Hashable, Sendable {
        let mailbox: Mailbox
        var category: String?
    }

    struct Selection: Sendable {
        let section: Section
        let query: String
        let thread: Int?
    }

    var selection: Selection { Selection(section: section, query: search, thread: inbox.selected?.id) }

    private var catalog: MailCatalog
    private var section = Section(mailbox: .inbox)
    private var selections: [Section: Int] = [:]
    var placements: [Int: Placement] = [:]
    var focus: [Int: MailFocus] = [:]
    var automatic: [Int: RuleDecision] = [:]
    var focusUndo: MailFocusUndo? {
        didSet { ruleUndo = nil }
    }
    var ruleUndo: RuleUndo?
    var preferred = MailRuleSet([])
    var previousPlacement: Placement?
    var viewed = ViewedMail()
    var unsavedViews: Set<Int> = []
    var keptInUnread: Set<Int> = []

    private struct Filing: Sendable {
        let id: Int
        let selection: Selection
        var previous: Placement?
        let applied: Placement
    }
    private var history: [Filing] = []

    public init(space: MailSpace, threads: [MailThread], samplesAllowed: Bool = true) {
        self.samplesAllowed = samplesAllowed
        self.space = space
        let ordered = threads.newestFirst { $0.latest.order }
        catalog = MailCatalog(ordered)
        inbox = Inbox(threads: ordered)
        if ordered.contains(where: { $0.latest.outgoing == true }) { reload() }
    }

    public var lastFiled: Int? { history.last?.id }
    public var lastDestination: Mailbox? { history.last?.applied.destination }

    public mutating func choose(_ folder: Mailbox) {
        guard folder == .allMail || space.destinations.contains(folder.folder) else { return }
        choose(Section(mailbox: folder))
    }

    public mutating func chooseCategory(_ name: String) {
        guard let category = MailFocus.categoryName(name) else { return }
        choose(Section(mailbox: .category, category: category))
    }

    private mutating func choose(_ target: Section) {
        guard section != target else { return }
        let current = inbox.selected?.id
        selections[section] = current
        section = target
        keptInUnread = []
        reload()
        if let selected = selections[section] ?? current { select(selected) }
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
        let folder = location(identifier)
        if folder == .inbox, let thread = thread(identifier), focusIndex(in: thread) == nil {
            choose(.allMail)
        } else {
            choose(folder)
        }
        select(identifier)
    }

    public mutating func file(in destination: Mailbox, owner: UUID? = nil) {
        guard let id = inbox.selected?.id, destination != location(id), space.destinations.contains(destination)
        else { return }
        discardFocusUndo()
        let previous = placements[id] ?? Placement(thread: id, destination: .inbox, owner: nil)
        let updated = previous.moved(to: destination, owner: owner, conversation: thread(id))
        history.append(Filing(id: id, selection: selection, previous: placements[id], applied: updated))
        placements[id] = updated
        reloadAfterEdit()
    }

    public mutating func undo() {
        guard let action = history.popLast() else { return }
        placements[action.id] = action.previous
        restore(action.selection)
    }

    mutating func restore(_ saved: Selection) {
        if let id = saved.thread, id > 12, !largeSample, space == .work, thread(id) == nil { toggleSample() }
        if section != saved.section { keptInUnread = [] }
        section = saved.section
        if section.mailbox == .unread, let id = saved.thread { keptInUnread.insert(id) }
        filter(saved.query)
        if let id = saved.thread { select(id) }
    }

    mutating func reloadAfterEdit() {
        let selected = inbox.selected?.id
        let index = inbox.selectedIndex ?? 0
        reload()
        inbox.move(by: index)
        if let selected { select(selected) }
    }

    private mutating func reload() {
        let threads = results?.threads ?? catalog.threads
        let visible = threads.filter { thread in
            switch mailbox.folder {
            case .allMail: true
            case .category: category(for: thread.id) == selectedCategory
            case .inbox where mailbox == .unread && !isUnread(thread) && !keptInUnread.contains(thread.id): false
            case .inbox:
                focusIndex(in: thread).map { mailbox.includes(thread, matching: thread.messages[$0]) } ?? false
            default: location(thread.id) == mailbox.folder
            }
        }
        if mailbox.folder == .inbox {
            inbox = Inbox(
                threads: visible.newestFirst { thread in
                    focusIndex(in: thread).flatMap { thread.messages[$0].order }
                })
        } else {
            inbox = Inbox(threads: visible)
        }
    }
}
