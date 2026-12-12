import Foundation
import MailCore

@Observable
final class SpaceSession {
    var mail: AccountMail
    var searching = false
    var searchRequest = 0
    @ObservationIgnored var sampleTask: Task<Void, Never>?
    var pendingSearch: String?
    var searchText: String { pendingSearch ?? mail.search }
    @ObservationIgnored var searchTask: Task<Void, Never>?
    var collection: Mailbox? {
        didSet { collectionSnapshot = nil }
    }
    @ObservationIgnored var collectionSnapshot: CollectionSnapshot?
    private(set) var collectionRevision = 0
    var collectionSelections: [Mailbox: String] = [:]
    var collectionSearch: String?
    var zen = false
    var editor: DraftEditor? {
        didSet {
            if editor != nil { cancelSearch() }
        }
    }
    var submitting: UUID?
    var notice: MailNotice?
    var outbox: [Delivery] = [] {
        didSet { collectionRevision &+= 1 }
    }
    var reminders: [Reminder] = [] {
        didSet { collectionRevision &+= 1 }
    }

    func cancelSearch() {
        sampleTask?.cancel()
        sampleTask = nil
        searchTask?.cancel()
        searchTask = nil
        pendingSearch = nil
    }

    init(_ prepared: PreparedSpace) {
        mail = prepared.mail
        outbox = prepared.outbox
        reminders = prepared.reminders
    }
}

@Observable
final class Workspace {
    let work: SpaceSession
    let personal: SpaceSession
    let database: MailDatabase?
    let connection: ConnectedMailbox?
    weak var accounts: AccountCenter?
    let previewReader = PreviewReader()
    var storageWarning: String?
    let library: DraftLibrary
    private(set) var space = MailSpace.work
    var session: SpaceSession { space == .work ? work : personal }
    var guidePresented = false
    var undoDelay = 10
    var inbox: Inbox { session.collection == nil ? session.mail.inbox : Inbox(threads: []) }
    var mailbox: Mailbox { session.collection ?? session.mail.mailbox }
    var largeSample: Bool { session.mail.largeSample }
    var zen: Bool { session.zen }
    var editor: DraftEditor? { session.editor }
    var drafts: [DraftEditor] { library.drafts(in: space) }
    var reply: DraftEditor? {
        guard let selected = inbox.selected else { return nil }
        return library.firstDraft(in: space, thread: selected.id)
    }
    var folded: DraftEditor? {
        reply ?? library.firstDraft(in: space, thread: nil)
    }
    var showsConversation: Bool {
        guard let editor else { return true }
        guard let source = editor.threadID else { return false }
        return inbox.selected?.id == source
    }
    var composingNew: Bool { editor != nil && editor?.threadID == nil }
    private(set) var sidebar = true
    private(set) var density = Density.comfortable
    private(set) var palette = false {
        didSet {
            if palette { session.cancelSearch() }
        }
    }
    var step: MailCommand?
    var query = "" {
        didSet {
            if query != oldValue { highlight = 0 }
        }
    }
    var highlight = 0

    convenience init(
        threads: [MailThread] = SampleMail.work(), file: DraftFile? = nil, database: MailDatabase? = nil,
        personalThreads: [MailThread] = SampleMail.inbox(count: 1)
    ) {
        self.init(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: threads),
                personal: AccountMail(space: .personal, threads: personalThreads),
                file: file, database: database ?? (file == nil ? try? MailDatabase() : nil)))
    }

    init(_ prepared: PreparedWorkspace, connection: ConnectedMailbox? = nil) {
        self.connection = connection
        space = connection?.identity.space ?? .work
        database = prepared.database
        database?.useInteractiveTimeout()
        personal = SpaceSession(prepared.personal)
        work = SpaceSession(prepared.work)
        library = DraftLibrary(prepared.drafts)
        storageWarning = prepared.warning
    }

    static func local(file: DraftFile) async -> Workspace {
        await Workspace(PreparedWorkspace.local(file: file))
    }

    func filter(_ text: String) {
        let session = session
        guard text != session.searchText else { return }
        session.cancelSearch()
        session.editor = nil
        clearNotice()
        guard text != session.mail.search else { return }
        guard !text.isEmpty, session.mail.threadCount > 256 else {
            session.mail.filter(text)
            return
        }
        session.pendingSearch = text
        session.searchTask = Task { [weak session, mail = session.mail] in
            guard let result = await mail.matching(text), !Task.isCancelled, let session else { return }
            session.pendingSearch = nil
            session.searchTask = nil
            guard session.mail.search == mail.search else { return }
            session.mail.apply(result)
        }
    }

    func choose(_ folder: Mailbox) {
        session.editor = nil
        session.zen = false
        session.collectionSearch = nil
        session.collection = folder.isCollection ? folder : nil
        if !folder.isCollection { session.mail.choose(folder) }
        clearNotice()
    }

    func select(_ identifier: Int) {
        guard identifier != inbox.selected?.id || composingNew else { return }
        prepareForSelection()
        session.mail.select(identifier)
    }

    private func prepareForSelection() {
        session.editor = nil
        if let notice = session.notice, !notice.undoFiling || session.mail.lastDestination != .settled {
            clearNotice()
        }
    }

    func clearNotice() {
        session.notice = nil
    }

    func title(for command: MailCommand) -> String {
        switch command {
        case .zen: zen ? "Exit Zen Mode" : "Enter Zen Mode"
        case .density: density == .comfortable ? "Use compact rows" : "Use comfortable rows"
        case .sidebar: sidebar && !zen ? "Hide sidebar" : "Show sidebar"
        case .samples: largeSample ? "Restore sample inbox" : "Load 10,000 threads"
        case .space(let target): "Switch to " + target.rawValue
        case .reply: reply == nil ? "Reply" : "Resume reply"
        case .recall(let id): session.undoableSends.first { $0.id == id }?.recallLabel ?? ""
        case .resume(let identifier): "Draft · " + (drafts.first { $0.id == identifier }?.draft.preview ?? "")
        case .tomorrow: "Tomorrow at " + deliveryTime(.tomorrow).formatted(date: .omitted, time: .shortened)
        default: command.label
        }
    }

    func enabled(_ command: MailCommand) -> Bool {
        switch command {
        case .zen: zen || selectedIndex != nil || editor != nil
        case .previous: !composingNew && (selectedIndex ?? 0) > 0
        case .next: !composingNew && (selectedIndex ?? 0) < rowCount - 1
        case .density: !zen
        case .section(let folder): space.sections.contains(folder)
        case .samples: connection == nil && !zen && !mailbox.isCollection && space == .work && editor == nil
        case .space(let target): target != space
        default: messageEnabled(command)
        }
    }

    private func messageEnabled(_ command: MailCommand) -> Bool {
        switch command {
        case .reply: inbox.selected != nil && !composingNew && editor == nil
        case .replyAll: enabled(.reply) && reply == nil && inbox.selected?.latest.copies.isEmpty == false
        case .settle: enabled(.move) && mailbox.folder == .inbox
        case .undo: !mailbox.isCollection && session.mail.lastDestination != nil && editor == nil
        case .move: inbox.selected != nil && editor == nil
        case .file(let folder): enabled(.move) && space.destinations.contains(folder) && folder != mailbox.folder
        case .fold: editor != nil
        case .resume(let identifier): drafts.contains { $0.id == identifier }
        default: timingEnabled(command)
        }
    }

    private func timingEnabled(_ command: MailCommand) -> Bool {
        switch command {
        case .undoSend: !session.undoableSends.isEmpty
        case .recall(let id): session.undoableSends.contains { $0.id == id }
        case .schedule: sendingAllowed && editor?.ready == true
        case .failure: connection == nil && editor?.ready == true
        case .later, .tomorrow: timeEnabled
        case .snooze: enabled(.settle)
        case .followUp: enabled(.move)
        default: true
        }
    }

    private var timeEnabled: Bool {
        switch step {
        case .snooze: enabled(.snooze)
        case .followUp: enabled(.followUp)
        default: enabled(.schedule)
        }
    }

    func run(_ command: MailCommand) {
        guard enabled(command) else { return }
        if [.move, .schedule, .jump, .snooze, .followUp].contains(command) {
            showPalette(step: command)
            return
        }
        if command == .undoSend {
            let items = session.undoableSends
            if items.count == 1, let item = items.first {
                run(.recall(item.id))
            } else {
                showPalette(step: .undoSend)
            }
            return
        }
        if command == .later || command == .tomorrow {
            chooseTime(command)
            return
        }
        if palette { togglePalette() }
        perform(command)
    }

    private func perform(_ command: MailCommand) {
        switch command {
        case .recall(let id):
            if let item = session.undoableSends.first(where: { $0.id == id }) { recall(item) }
        case .zen: session.zen.toggle()
        case .next, .previous:
            prepareForSelection()
            moveSelection(by: command == .next ? 1 : -1)
        case .density: density = density == .compact ? .comfortable : .compact
        case .sidebar:
            sidebar = zen || !sidebar
            session.zen = false
        case .samples: toggleSamples()
        case .space(let target):
            if connection != nil { accounts?.switchAccount(to: target) } else { space = target }
        default: performMessageAction(command)
        }
    }

    private func toggleSamples() {
        let account = session
        let loading = account.sampleTask != nil
        account.cancelSearch()
        guard !loading else { return }
        if account.mail.largeSample {
            account.mail.toggleSample()
            return
        }
        account.sampleTask = Task { [weak account, query = account.mail.search] in
            guard let prepared = await AccountMail.LargeSample.prepare(query: query),
                !Task.isCancelled, let account
            else { return }
            account.sampleTask = nil
            account.mail.expandSample(prepared)
        }
    }

    private func performMessageAction(_ command: MailCommand) {
        switch command {
        case .guide: guidePresented = true
        case .search: startSearch()
        case .section(let folder): choose(folder)
        case .nextSection, .previousSection:
            let sections = space.sections
            guard let index = sections.firstIndex(of: mailbox) else { return }
            let offset = command == .nextSection ? 1 : -1
            choose(sections[(index + offset + sections.count) % sections.count])
        case .settle: file(.settled)
        case .file(let folder): file(folder)
        case .undo:
            guard let thread = session.mail.lastFiled else { return }
            session.cancelSearch()
            var updated = session.mail
            updated.undo()
            clearNotice()
            persistFiling(updated, thread: thread)
        default: compose(command)
        }
    }

    private func file(_ folder: Mailbox) {
        guard let thread = inbox.selected?.id else { return }
        var updated = session.mail
        updated.file(in: folder)
        clearNotice()
        persistFiling(updated, thread: thread)
        guard session.mail.location(thread) == folder else { return }
        if inbox.selected == nil { session.zen = false }
        session.notice = MailNotice(folder == .settled ? "Settled" : "Moved to " + folder.rawValue, undoFiling: true)
    }

    private func compose(_ command: MailCommand) {
        clearNotice()
        switch command {
        case .compose:
            session.collection = nil
            session.editor = library.start(Draft(space: space))
        case .reply, .replyAll:
            session.editor =
                reply ?? library.start(Draft(space: space, replyingTo: inbox.selected, all: command == .replyAll))
        case .fold:
            session.editor = nil
            library.save()
        case .resume(let identifier):
            guard let saved = drafts.first(where: { $0.id == identifier }) else { return }
            session.collection = nil
            if let thread = saved.draft.threadID, thread != inbox.selected?.id { session.mail.reveal(thread) }
            session.editor = saved
        case .failure:
            session.notice = MailNotice("Couldn’t schedule. Try again.", isError: true)
            library.save()
        default: break
        }
    }

    var settlesOnSend: Bool {
        guard let draft = editor?.draft, let thread = draft.threadID else { return false }
        return draft.space == space && mailbox.folder == .inbox && thread == inbox.selected?.id
    }

    func send(now: Date = Date()) {
        guard editor?.ready == true else { return }
        let settle = settlesOnSend
        queue(
            due: now.addingTimeInterval(TimeInterval(undoDelay)), settle: settle, immediate: true,
            message: (settle ? "Queued and settled" : "Queued") + simulationSuffix)
    }

    func finishDraft(_ notice: MailNotice?) {
        guard let editor else { return }
        session.editor = nil
        library.remove(editor)
        session.notice = notice
    }

    private func chooseTime(_ command: MailCommand) {
        let action = step
        if palette { togglePalette() }
        let due = deliveryTime(command)
        if action == .snooze || action == .followUp {
            guard let thread = inbox.selected else { return }
            updateReminder(Reminder(thread, kind: action == .snooze ? .snooze : .followUp, due: due))
        } else {
            queue(due: due, settle: false, message: "Queued on this Mac · " + due.mailTime + simulationSuffix)
        }
    }

    func deliveryTime(_ command: MailCommand) -> Date {
        let now = Date()
        let calendar = Calendar.current
        let later = now.addingTimeInterval(3600)
        guard command == .tomorrow, let day = calendar.date(byAdding: .day, value: 1, to: now) else { return later }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? later
    }

    var results: [MailCommand] { paletteOptions.map(\.id) }

    var paletteOptions: [PaletteOption] {
        let available = availableOptions
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return available }
        let matches = available.filter { option in
            option.title.localizedCaseInsensitiveContains(term)
                || (option.id == .settle && "archive".localizedCaseInsensitiveContains(term))
        }
        guard let alias = MailCommand.letterCommand(for: term),
            let first = available.first(where: { $0.id == alias })
        else { return matches }
        return [first] + matches.filter { $0.id != alias }
    }

    private var availableOptions: [PaletteOption] {
        let commands: [MailCommand]
        switch step {
        case .jump: commands = space.sections.map(MailCommand.section)
        case .undoSend: return session.undoableSends.map { PaletteOption(id: .recall($0.id), title: $0.recallLabel) }
        case .move: commands = space.destinations.map(MailCommand.file)
        case .snooze, .followUp: commands = [.later, .tomorrow]
        case .schedule: commands = [.later, .tomorrow, .failure]
        default:
            commands =
                [
                    .jump, .search, .compose, .reply, .replyAll, .fold, .schedule, .undoSend, .settle, .undo, .move,
                    .next, .previous, .space(.work), .space(.personal), .zen, .density, .sidebar, .samples,
                    .nextSection, .previousSection, .snooze, .followUp, .guide,
                ]
                + space.sections.filter(\.isCollection).map(MailCommand.section)
        }
        let options = commands.filter { enabled($0) }.map { PaletteOption(id: $0, title: title(for: $0)) }
        guard step == nil else { return options }
        return options + drafts.map { PaletteOption(id: .resume($0.id), title: "Draft · " + $0.draft.preview) }
    }

    func showPalette(step: MailCommand? = nil) {
        palette = true
        self.step = step
        query = ""
        highlight = 0
    }

    func togglePalette() {
        palette.toggle()
        step = nil
        query = ""
        highlight = 0
    }

    func moveHighlight(by delta: Int) {
        highlight = max(0, min(highlight + delta, paletteOptions.count - 1))
    }

    func confirm() {
        guard palette else { return }
        let options = paletteOptions
        guard options.indices.contains(highlight) else { return }
        run(options[highlight].id)
    }
}
