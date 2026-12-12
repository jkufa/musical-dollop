import Foundation
import MailCore

@Observable
final class SpaceSession {
    var mail: AccountMail
    var reading = false
    var editor: DraftEditor?
    var notice: String?
    var showUndo = false

    init(space: MailSpace, threads: [MailThread]) {
        mail = AccountMail(space: space, threads: threads)
    }
}

@Observable
final class Workspace {
    private let work: SpaceSession
    private let personal = SpaceSession(space: .personal, threads: SampleMail.inbox(count: 1))
    let library: DraftLibrary
    private(set) var space = MailSpace.work
    var session: SpaceSession { space == .work ? work : personal }
    var inbox: Inbox { session.mail.inbox }
    var mailbox: Mailbox { session.mail.mailbox }
    var largeSample: Bool { session.mail.largeSample }
    var reading: Bool { session.reading }
    var editor: DraftEditor? { session.editor }
    var drafts: [DraftEditor] { library.editors.filter { $0.draft.space == space } }
    var reply: DraftEditor? {
        guard let selected = inbox.selected else { return nil }
        return drafts.first { $0.draft.threadID == selected.id }
    }
    var folded: DraftEditor? {
        reply ?? drafts.first { $0.draft.threadID == nil }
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

    init(threads: [MailThread] = SampleMail.work(), file: DraftFile? = nil) {
        work = SpaceSession(space: .work, threads: threads)
        library = DraftLibrary(file: file)
    }

    func choose(_ folder: Mailbox) {
        session.editor = nil
        session.reading = false
        session.mail.choose(folder)
        clearNotice()
    }

    func select(_ identifier: Int) {
        guard identifier != inbox.selected?.id || composingNew else { return }
        session.editor = nil
        session.mail.select(identifier)
        clearNotice()
    }

    func clearNotice() {
        session.notice = nil
        session.showUndo = false
    }

    func title(for command: MailCommand) -> String {
        switch command {
        case .open: reading ? "Back to list" : "Open thread"
        case .density: density == .comfortable ? "Use compact rows" : "Use comfortable rows"
        case .sidebar: sidebar ? "Hide sidebar" : "Show sidebar"
        case .samples: largeSample ? "Restore sample inbox" : "Load 10,000 threads"
        case .space(let target): "Switch to " + target.rawValue
        case .reply: reply == nil ? "Reply" : "Resume reply"
        case .resume(let identifier): "Draft · " + (drafts.first { $0.id == identifier }?.draft.preview ?? "")
        case .tomorrow: "Tomorrow at " + deliveryTime(.tomorrow).formatted(date: .omitted, time: .shortened)
        default: command.label
        }
    }

    func enabled(_ command: MailCommand) -> Bool {
        switch command {
        case .open: inbox.selected != nil && !composingNew
        case .previous: !composingNew && (inbox.selectedIndex ?? 0) > 0
        case .next: !composingNew && (inbox.selectedIndex ?? 0) < inbox.threads.count - 1
        case .sidebar, .density: !reading
        case .samples: !reading && space == .work && editor == nil
        case .space(let target): target != space
        default: messageEnabled(command)
        }
    }

    private func messageEnabled(_ command: MailCommand) -> Bool {
        switch command {
        case .reply: inbox.selected != nil && !composingNew && editor == nil
        case .replyAll: enabled(.reply) && reply == nil && inbox.selected?.latest.copies.isEmpty == false
        case .archive: enabled(.move) && mailbox != .archive
        case .undo: session.mail.lastDestination != nil && editor == nil
        case .move: inbox.selected != nil && editor == nil
        case .file(let folder): enabled(.move) && space.destinations.contains(folder) && folder != mailbox.folder
        case .fold: editor != nil
        case .resume(let identifier): drafts.contains { $0.id == identifier }
        case .schedule, .later, .tomorrow, .failure: editor?.draft.ready == true
        default: true
        }
    }

    func run(_ command: MailCommand) {
        guard enabled(command) else { return }
        if command == .move || command == .schedule {
            showPalette(step: command)
            return
        }
        if palette { togglePalette() }
        switch command {
        case .open: session.reading.toggle()
        case .next, .previous:
            session.editor = nil
            clearNotice()
            session.mail.move(by: command == .next ? 1 : -1)
        case .density: density = density == .compact ? .comfortable : .compact
        case .sidebar: sidebar.toggle()
        case .samples: session.mail.toggleSample()
        case .space(let target): space = target
        default: performMessageAction(command)
        }
    }

    private func performMessageAction(_ command: MailCommand) {
        switch command {
        case .archive: file(.archive)
        case .file(let folder): file(folder)
        case .undo:
            session.mail.undo()
            clearNotice()
        default: compose(command)
        }
    }

    private func file(_ folder: Mailbox) {
        session.mail.file(in: folder)
        if inbox.selected == nil { session.reading = false }
        session.notice = folder == .archive ? "Archived" : "Moved to " + folder.rawValue
        session.showUndo = true
    }

    private func compose(_ command: MailCommand) {
        clearNotice()
        switch command {
        case .compose:
            session.editor = library.start(Draft(space: space))
        case .reply, .replyAll:
            session.editor =
                reply ?? library.start(Draft(space: space, replyingTo: inbox.selected, all: command == .replyAll))
        case .fold:
            session.editor = nil
            library.save()
        case .resume(let identifier):
            guard let saved = drafts.first(where: { $0.id == identifier }) else { return }
            if let thread = saved.draft.threadID, thread != inbox.selected?.id { session.mail.reveal(thread) }
            session.editor = saved
        case .failure:
            session.notice = "Couldn’t schedule. Try again."
            library.save()
        case .later, .tomorrow:
            let time = deliveryTime(command).formatted(.dateTime.month().day().hour().minute().timeZone())
            finishDraft("Scheduled for " + time + " · Simulation")
        default: break
        }
    }

    func send() {
        guard editor?.draft.ready == true else { return }
        finishDraft("Sent · Simulation")
    }

    func finishDraft(_ message: String?) {
        guard let editor else { return }
        session.editor = nil
        library.remove(editor)
        session.notice = message
    }

    private func deliveryTime(_ command: MailCommand) -> Date {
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
        case .move: options = space.destinations.map(MailCommand.file)
        case .schedule: options = [.later, .tomorrow, .failure]
        default:
            options =
                [
                    .open, .compose, .reply, .replyAll, .fold, .schedule, .archive, .undo, .move, .next,
                    .previous, .space(.work), .space(.personal), .density, .sidebar, .samples,
                ]
                + drafts.map { .resume($0.id) }
        }
        return options.filter { command in
            enabled(command) && (term.isEmpty || title(for: command).localizedCaseInsensitiveContains(term))
        }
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
        if !palette {
            run(.open)
        } else if results.indices.contains(highlight) {
            run(results[highlight])
        }
    }
}
