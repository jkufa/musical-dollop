import Foundation
import MailCore

@Observable
final class SpaceSession {
    var mail: AccountMail
    var searching = false
    var searchRequest = 0
    var collection: Mailbox?
    var collectionSelections: [Mailbox: String] = [:]
    var collectionSearch: String?
    var zen = false
    var editor: DraftEditor?
    var notice: MailNotice?
    var outbox: [Delivery] = []
    var reminders: [Reminder] = []

    init(space: MailSpace, threads: [MailThread]) {
        mail = AccountMail(space: space, threads: threads)
    }
}

@Observable
final class Workspace {
    let work: SpaceSession
    let personal: SpaceSession
    let database: MailDatabase?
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
    var drafts: [DraftEditor] { library.editors.filter { $0.draft.space == space } }
    var reply: DraftEditor? {
        guard let selected = inbox.selected else { return nil }
        return drafts.first { $0.draft.threadID == selected.id }
    }
    var folded: DraftEditor? {
        reply ?? drafts.first { $0.draft.threadID == nil }
    }
    var showsConversation: Bool {
        guard let editor else { return true }
        guard let source = editor.draft.threadID else { return false }
        return inbox.selected?.id == source
    }
    var composingNew: Bool { editor != nil && editor?.draft.threadID == nil }
    private(set) var sidebar = true
    private(set) var density = Density.comfortable
    private(set) var palette = false
    var step: MailCommand?
    var query = "" {
        didSet { highlight = 0 }
    }
    var highlight = 0

    init(
        threads: [MailThread] = SampleMail.work(), file: DraftFile? = nil, database: MailDatabase? = nil,
        personalThreads: [MailThread] = SampleMail.inbox(count: 1)
    ) {
        self.database = database ?? (file == nil ? try? MailDatabase() : nil)
        personal = SpaceSession(space: .personal, threads: personalThreads)
        work = SpaceSession(space: .work, threads: threads)
        library = DraftLibrary(file: file)
        do {
            try restore(work)
            try restore(personal)
        } catch {
            storageWarning = "Couldn’t load local filing and delivery settings."
        }
    }

    static func local(file: DraftFile) -> Workspace {
        do {
            let url = file.url.deletingLastPathComponent().appending(path: "sample.sqlite")
            let store = try MailDatabase(url: url)
            let source = SampleSource()
            for account in MailSpace.allCases {
                try store.sync(source, in: account)
            }
            return try Workspace(
                threads: store.threads(in: .work), file: file, database: store,
                personalThreads: store.threads(in: .personal))
        } catch {
            let fallback = Workspace(file: file)
            fallback.storageWarning = "Can’t open the local cache. Showing sample mail."
            return fallback
        }
    }

    func filter(_ text: String) {
        guard text != session.mail.search else { return }
        session.editor = nil
        session.mail.filter(text)
        clearNotice()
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
        case .samples: !zen && !mailbox.isCollection && space == .work && editor == nil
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
        case .schedule, .failure: editor?.draft.ready == true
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
        case .samples: session.mail.toggleSample()
        case .space(let target): space = target
        default: performMessageAction(command)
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
        guard editor?.draft.ready == true else { return }
        let settle = settlesOnSend
        queue(
            due: now.addingTimeInterval(TimeInterval(undoDelay)), settle: settle, immediate: true,
            message: settle ? "Queued and settled · Simulation" : "Queued · Simulation")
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
            queue(due: due, settle: false, message: "Queued on this Mac · " + due.mailTime + " · Simulation")
        }
    }

    func deliveryTime(_ command: MailCommand) -> Date {
        let now = Date()
        let calendar = Calendar.current
        let later = now.addingTimeInterval(3600)
        guard command == .tomorrow, let day = calendar.date(byAdding: .day, value: 1, to: now) else { return later }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? later
    }

    var results: [MailCommand] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: [MailCommand]
        switch step {
        case .jump:
            options = space.sections.map(MailCommand.section)
        case .undoSend: options = session.undoableSends.map { .recall($0.id) }
        case .move: options = space.destinations.map(MailCommand.file)
        case .snooze, .followUp: options = [.later, .tomorrow]
        case .schedule: options = [.later, .tomorrow, .failure]
        default:
            options =
                [
                    .jump, .search, .compose, .reply, .replyAll, .fold, .schedule, .undoSend, .settle, .undo, .move,
                    .next,
                    .previous, .space(.work), .space(.personal), .zen, .density, .sidebar, .samples,
                    .nextSection, .previousSection, .snooze, .followUp, .guide,
                ]
                + space.sections.filter(\.isCollection).map(MailCommand.section)
                + drafts.map { .resume($0.id) }
        }
        let available = options.filter { enabled($0) }
        guard !term.isEmpty else { return available }
        let matches = available.filter { command in
            title(for: command).localizedCaseInsensitiveContains(term)
                || (command == .settle && "archive".localizedCaseInsensitiveContains(term))
        }
        guard let alias = MailCommand.letterCommand(for: term), available.contains(alias) else { return matches }
        return [alias] + matches.filter { $0 != alias }
    }

    func showPalette(step: MailCommand? = nil) {
        palette = true
        self.step = step
        query = ""
    }

    func togglePalette() {
        palette.toggle()
        step = nil
        query = ""
    }

    func moveHighlight(by delta: Int) {
        highlight = max(0, min(highlight + delta, results.count - 1))
    }

    func confirm() {
        if palette, results.indices.contains(highlight) {
            run(results[highlight])
        }
    }
}
