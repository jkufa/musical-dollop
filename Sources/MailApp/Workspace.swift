import Foundation
import MailCore

@Observable
final class SpaceSession {
    var mail: AccountMail {
        didSet { move = nil }
    }
    fileprivate(set) var move: FilingMove?
    var categorySettings = CategorySettings()
    var rules: [MailRule] = [] {
        didSet { mail.prefer(rules) }
    }
    var includedInFocusSetup: Bool?
    var answeredFocusSetup: Bool { includedInFocusSetup != nil }
    var ruleDraft: RuleDraft?
    var searching = false
    var searchRequest = 0 {
        didSet {
            openingField = .search(searchRequest)
            focusOnReturn = nil
        }
    }
    @ObservationIgnored var openingField: OpeningField?
    @ObservationIgnored var placeBeforeSearch: DraftPlace?
    @ObservationIgnored var focusOnReturn: WritingFocus?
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
    @ObservationIgnored var readingPlaces = ReadingPlaces()
    var editor: DraftEditor? {
        didSet {
            if editor !== oldValue {
                openingField = editor.map { .draft($0.id) }
                focusOnReturn = nil
            }
            if editor != nil { cancelSearch() }
        }
    }
    var submitting: UUID?
    var notice: MailNotice? {
        didSet { noticeExpired = false }
    }
    var noticeExpired = false
    var outbox: [Delivery] = [] {
        didSet { collectionRevision &+= 1 }
    }
    var reminders: [Reminder] = [] {
        didSet { collectionRevision &+= 1 }
    }

    func replaceMail(with updated: AccountMail, moving thread: Int) {
        let previous = mail
        mail = updated
        guard collection == nil, pendingSearch == nil else { return }
        move = FilingMove(thread, from: previous, to: updated)
    }

    func finishClearing() {
        move?.clearsFocus = false
    }

    func foldReplyWithoutItsSource() {
        if editor?.threadID != mail.inbox.selected?.id { editor = nil }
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
        self.categorySettings = CategorySettings(styles: prepared.categoryStyles)
        rules = prepared.rules
        mail.prefer(prepared.rules)
        includedInFocusSetup = prepared.includedInFocusSetup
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
    let jev: JevReview?
    let privacy: MailPrivacy
    weak var accounts: AccountCenter?
    let previewReader = PreviewReader()
    var storageWarning: String?
    let library: DraftLibrary
    private(set) var space = MailSpace.work
    var session: SpaceSession { space == .work ? work : personal }
    var guidePresented = false
    var undoDelay = 10
    var editingText = false
    var inbox: Inbox { session.collection == nil ? session.mail.inbox : Inbox(threads: []) }
    var mailbox: Mailbox { session.collection ?? session.mail.mailbox }
    var largeSample: Bool { session.mail.largeSample }
    var zen: Bool { session.zen }
    var reading: Bool { zen && editor == nil }
    var editor: DraftEditor? { session.editor }
    var drafts: [DraftEditor] { library.drafts(in: space) }
    var reply: DraftEditor? {
        guard let selected = inbox.selected else { return nil }
        return replyDraft(for: selected.latest, in: selected)
    }
    var folded: DraftEditor? {
        inbox.selected.flatMap { library.firstDraft(in: space, thread: $0.id) }
            ?? library.firstDraft(in: space, thread: nil)
    }
    var showsConversation: Bool {
        guard let editor else { return true }
        guard let source = editor.threadID else { return false }
        return inbox.selected?.id == source
    }
    var composingNew: Bool { editor != nil && editor?.threadID == nil }
    private(set) var sidebar = true
    private(set) var density = Density.comfortable
    @ObservationIgnored private(set) var focusBeforePalette: WritingFocus?
    private(set) var palette = false {
        willSet { if newValue && !palette { focusBeforePalette = writingFocus } }
        didSet {
            if palette { session.cancelSearch() }
            suggestionMenu = palette ? SuggestionPreview(self).map { (UUID(), $0) } : nil
        }
    }
    var step: MailCommand?
    private var categoryTarget: (space: MailSpace, thread: Int)?
    private var suggestionMenu: (id: UUID, preview: SuggestionPreview)?
    var query = "" {
        didSet {
            if query != oldValue { highlight = initialHighlight }
        }
    }
    @ObservationIgnored private var highlightedMainCommand: MailCommand?
    var highlight = 0 {
        didSet {
            guard step == nil, suggestionMenu != nil else {
                highlightedMainCommand = nil
                return
            }
            let options = paletteOptions
            highlightedMainCommand = options.indices.contains(highlight) ? options[highlight].id : nil
        }
    }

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

    init(
        _ prepared: PreparedWorkspace, connection: ConnectedMailbox? = nil, jev: JevReview? = nil,
        privacy: MailPrivacy = MailPrivacy()
    ) {
        self.connection = connection
        self.privacy = privacy
        self.jev = jev
        space = connection?.identity.space ?? .work
        database = prepared.database
        database?.useInteractiveTimeout()
        personal = SpaceSession(prepared.personal)
        work = SpaceSession(prepared.work)
        library = DraftLibrary(prepared.drafts)
        storageWarning = prepared.warning
    }

    static func local(file: DraftFile, privacy: MailPrivacy = MailPrivacy()) async -> Workspace {
        await Workspace(PreparedWorkspace.local(file: file), privacy: privacy)
    }

    func filter(_ text: String) {
        let session = session
        guard text != session.searchText else { return }
        session.cancelSearch()
        if session.editor?.threadID == nil { session.editor = nil }
        clearNotice()
        guard text != session.mail.search else { return }
        guard !text.isEmpty, session.mail.threadCount > 256 else {
            session.mail.filter(text)
            session.foldReplyWithoutItsSource()
            return
        }
        session.pendingSearch = text
        session.searchTask = Task { [weak session, mail = session.mail] in
            guard let result = await mail.matching(text), !Task.isCancelled, let session else { return }
            session.pendingSearch = nil
            session.searchTask = nil
            guard session.mail.search == mail.search else { return }
            session.mail.apply(result)
            session.foldReplyWithoutItsSource()
        }
    }

    func choose(_ folder: Mailbox) {
        prepareForSection()
        session.collection = folder.isCollection ? folder : nil
        if folder.isCollection { session.mail.dropOpenedFromUnread() } else { session.mail.choose(folder) }
    }

    func chooseCategory(_ name: String) {
        guard categoryNames.contains(name) else { return }
        prepareForSection()
        session.collection = nil
        session.mail.chooseCategory(name)
    }

    private func prepareForSection() {
        session.editor = nil
        session.zen = false
        session.collectionSearch = nil
        clearNotice()
    }

    func select(_ identifier: Int) {
        defer { markViewed() }
        guard identifier != inbox.selected?.id || composingNew else { return }
        prepareForSelection()
        session.mail.select(identifier)
    }

    private func prepareForSelection() {
        session.editor = nil
        if let notice = session.notice,
            !notice.undoFiling || !session.mail.canUndoFocus && session.mail.lastDestination != .settled
        {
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
        default: messageTitle(for: command)
        }
    }

    private func messageTitle(for command: MailCommand) -> String {
        switch command {
        case .reply: reply == nil ? "Reply" : "Resume reply"
        case .toggleFocus: focusActionTitle
        case .rule: ruleActionTitle
        case .undo: undoTitle
        case .recall(let id): session.undoableSends.first { $0.id == id }?.recallLabel ?? ""
        case .resume(let identifier): "Draft · " + (drafts.first { $0.id == identifier }?.draft.preview ?? "")
        case .tomorrow: "Tomorrow at " + deliveryTime(.tomorrow).formatted(date: .omitted, time: .shortened)
        default: command.label
        }
    }

    private var undoTitle: String {
        if session.mail.canUndoFocus { return "Undo change" }
        return session.mail.lastDestination == .settled ? "Undo settle" : MailCommand.undo.label
    }

    func enabled(_ command: MailCommand) -> Bool {
        switch command {
        case .zen: zen || selectedIndex != nil || editor != nil
        case .previous: !composingNew && (selectedIndex ?? 0) > 0
        case .next: !composingNew && (selectedIndex ?? 0) < rowCount - 1
        case .density: !zen
        case .section(let folder): mailSections.contains(folder) || mailFilters.contains(folder)
        case .toggleFocus, .rule:
            enabled(.move) && (palette || !editingText)
                && (command == .rule ? previewedRuleOffer != nil : targetAllowsFocus)
        case .suggestions, .suggestion: suggestionEnabled(command)
        case .samples: connection == nil && !zen && !mailbox.isCollection && space == .work && editor == nil
        case .space(let target): target != space
        default: messageEnabled(command)
        }
    }

    private func suggestionEnabled(_ command: MailCommand) -> Bool {
        guard command == .suggestions else { return suggestionCommands.contains(command) }
        guard step == nil, palette || !editingText, let preview = SuggestionPreview(self) else { return false }
        return !palette || suggestionMenu?.preview == preview
    }

    var suggestionPreview: SuggestionPreview? {
        guard step == .suggestions, let preview = suggestionMenu?.preview,
            preview == SuggestionPreview(self, target: preview.target)
        else { return nil }
        return preview
    }

    var awaitingSuggestion: Bool { suggestionPreview?.state == .requesting }

    var suggestionSession: UUID? { step == .suggestions ? suggestionMenu?.id : nil }

    private func showSuggestions(_ preview: SuggestionPreview) {
        suggestionMenu = (UUID(), preview)
        query = ""
        highlight = initialHighlight
    }

    func suggestionResolved(_ request: UUID, for target: MailTarget) {
        guard let next = suggestionMenu?.preview.updated(after: request, for: target, in: self) else { return }
        if step == .suggestions {
            if !next.asksOnReturn { showSuggestions(next) }
        } else if step == nil {
            suggestionMenu = (UUID(), next)
        }
    }

    private var suggestionCommands: [MailCommand] {
        guard let suggestionPreview, let id = suggestionMenu?.id else { return [] }
        return suggestionPreview.actions.map { .suggestion($0, session: id) }
    }

    private func messageEnabled(_ command: MailCommand) -> Bool {
        switch command {
        case .reply: inbox.selected != nil && !composingNew && editor == nil
        case .replyAll: enabled(.reply) && reply == nil && inbox.selected.map { canReplyAll(to: $0.latest) } == true
        case .settle: enabled(.move) && mailbox.folder == .inbox
        case .undo:
            editor == nil && (session.mail.canUndoRule || !mailbox.isCollection)
                && (session.mail.canUndoFocus || session.mail.lastDestination != nil)
        case .move: inbox.selected != nil && editor == nil && !sheetPresented
        case .categorize:
            step == .move && categoryTarget?.space == space && categoryTarget?.thread == inbox.selected?.id
                && enabled(.move)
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
        case .schedule: canSendDraft && editor?.ready == true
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
        if [.move, .suggestions, .schedule, .jump, .snooze, .followUp].contains(command) {
            showPalette(step: command)
            return
        }
        if case .suggestion(let action, _) = command {
            if let next = reviewSuggestion(action) {
                showSuggestions(next)
            } else {
                togglePalette()
            }
            return
        }
        if case .categorize(let name) = command, let target = categoryTarget {
            togglePalette()
            categorize(thread: target.thread, as: name)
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
            markViewed()
        case .density: density = density == .compact ? .comfortable : .compact
        case .sidebar:
            sidebar = zen || !sidebar
            session.zen = false
        case .samples: toggleSamples()
        case .space(let target):
            session.move = nil
            if connection != nil {
                accounts?.switchAccount(to: target)
            } else {
                rememberFocus()
                space = target
                returnFocus()
            }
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
        case .category(let name): chooseCategory(name)
        case .nextSection, .previousSection: cycleSection(by: command == .nextSection ? 1 : -1)
        case .settle: file(.settled)
        case .file(let folder): file(folder)
        case .toggleFocus, .rule: sortPreviewed(with: command)
        case .undo: undoMailChange()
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
        session.notice = MailNotice(folder == .settled ? "Settled" : "Moved to " + folder.displayName, undoFiling: true)
    }

    private func compose(_ command: MailCommand) {
        clearNotice()
        switch command {
        case .compose:
            session.collection = nil
            session.editor = library.start(newDraft())
        case .reply, .replyAll:
            session.editor =
                reply ?? library.start(newDraft(replyingTo: inbox.selected, all: command == .replyAll))
        case .fold:
            session.editor = nil
            library.save()
        case .resume(let identifier):
            guard let saved = drafts.first(where: { $0.id == identifier }) else { return }
            session.collection = nil
            if let thread = saved.draft.threadID, thread != inbox.selected?.id { session.mail.reveal(thread) }
            session.editor = saved
        case .failure:
            session.notice = .failedAttempt("Couldn’t schedule. Try again.")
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
        if notice?.delivery != nil { session.mail.discardFocusUndo() }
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
                || (option.id == .move && "move".localizedCaseInsensitiveContains(term))
                || (option.id == .undo && option.id.label.localizedCaseInsensitiveContains(term))
                || (option.id == .suggestions && "Ask Delight".localizedCaseInsensitiveContains(term))
        }
        guard let alias = MailCommand.letterCommand(for: term),
            let first = available.first(where: { $0.id == alias })
        else { return matches }
        return [first] + matches.filter { $0.id != alias }
    }

    private var availableOptions: [PaletteOption] {
        let commands: [MailCommand]
        switch step {
        case .jump: commands = sectionCommands + mailFilters.map(MailCommand.section)
        case .undoSend: return session.undoableSends.map { PaletteOption(id: .recall($0.id), title: $0.recallLabel) }
        case .move: commands = categoryNames.map { .categorize($0) } + [.categorize(nil)]
        case .suggestions: return suggestionCommands.map { PaletteOption(id: $0, title: $0.label) }
        case .snooze, .followUp: commands = [.later, .tomorrow]
        case .schedule: commands = [.later, .tomorrow, .failure]
        default:
            commands =
                [
                    .jump, .search, .compose, .reply, .replyAll, .fold, .schedule, .undoSend, .settle, .undo, .move,
                    .toggleFocus, .suggestions, .rule, .next, .previous, .space(.work), .space(.personal), .zen,
                    .density,
                    .sidebar, .samples, .nextSection, .previousSection, .snooze, .followUp, .guide,
                ]
                + mailSections.filter(\.isCollection).map(MailCommand.section)
        }
        let options = commands.filter { enabled($0) }.map { PaletteOption(id: $0, title: title(for: $0)) }
        guard step == nil else { return options }
        return options + drafts.map { PaletteOption(id: .resume($0.id), title: "Draft · " + $0.draft.preview) }
    }

    var currentChoice: MailCommand? {
        guard step == .move, let target = categoryTarget, target.space == space,
            let thread = session.mail.thread(target.thread)
        else { return nil }
        return .categorize(session.mail.focusRow(for: thread).category)
    }

    private var initialHighlight: Int {
        guard step == .suggestions, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        return suggestionMenu?.preview.asksOnReturn == true ? 0 : -1
    }

    func showPalette(step: MailCommand? = nil) {
        palette = true
        self.step = step
        if step == .suggestions, let preview = suggestionMenu?.preview, preview.state == .requesting {
            jev?.join(preview.target)
        }
        categoryTarget = step == .move ? inbox.selected.map { (space, $0.id) } : nil
        query = ""
        highlight = initialHighlight
    }

    func togglePalette() {
        palette.toggle()
        step = nil
        categoryTarget = nil
        query = ""
        highlight = 0
    }

    func moveHighlight(by delta: Int) {
        let last = paletteOptions.count - 1
        guard last >= 0 else { return }
        highlight = highlight < 0 && delta < 0 ? last : max(0, min(highlight + delta, last))
    }

    func confirm() {
        guard palette else { return }
        let options = paletteOptions
        guard options.indices.contains(highlight) else { return }
        let command = options[highlight].id
        if let highlightedMainCommand, command != highlightedMainCommand { return }
        run(command)
    }
}
