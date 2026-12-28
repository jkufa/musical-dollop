import MailCore
import SwiftUI

enum CollectionItem: Identifiable {
    case draft(DraftEditor)
    case delivery(Delivery)
    case reminder(Reminder)

    var id: String {
        switch self {
        case .draft(let editor): editor.id.uuidString
        case .delivery(let item): item.id.uuidString
        case .reminder(let item): item.id
        }
    }

    var subject: String {
        switch self {
        case .draft(let editor): editor.draft.subject.isEmpty ? "New message" : editor.draft.subject
        case .delivery(let item): item.subject.isEmpty ? "No subject" : item.subject
        case .reminder(let item): item.subject
        }
    }

    var title: String {
        switch self {
        case .draft(let editor): editor.draft.recipient.isEmpty ? "No recipient" : editor.draft.recipient
        case .delivery(let item):
            switch item.state {
            case .queued: "Queued on this Mac"
            case .failed: "Send failed"
            case .uncertain: "Delivery unconfirmed"
            }
        case .reminder(let item):
            if item.kind == .snooze {
                item.ready ? "Back in Focus" : "Snoozed"
            } else {
                item.ready ? "Follow up now" : "Follow up"
            }
        }
    }

    var detail: String {
        switch self {
        case .draft(let editor): editor.draft.detail
        case .delivery(let item): item.due.mailTime
        case .reminder(let item): item.due.mailTime
        }
    }
}

struct CollectionSnapshot {
    struct Key: Equatable {
        let mailbox: Mailbox
        let revision: Int
        let query: String
        let locale: Locale
        let zone: TimeZone
    }

    let key: Key
    let items: [CollectionItem]
    private let indices: [String: Int]

    init(key: Key, items: [CollectionItem]) {
        self.key = key
        let term = key.query
        self.items =
            term.isEmpty
            ? items
            : items.filter { item in
                item.subject.localizedStandardContains(term) || item.title.localizedStandardContains(term)
                    || item.detail.localizedStandardContains(term)
            }
        indices = Dictionary(
            self.items.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    func index(for selection: String?) -> Int? {
        selection.flatMap { indices[$0] } ?? items.indices.first
    }
}

extension Workspace {
    func collectionCount(_ folder: Mailbox) -> Int? {
        switch folder {
        case .drafts: drafts.count
        case .outbox: session.outbox.count
        case .reminders: session.reminders.count
        default: nil
        }
    }

    private var collectionSnapshot: CollectionSnapshot {
        let folder = mailbox
        let account = session
        let revision = folder == .drafts ? library.collectionRevision : account.collectionRevision
        let key = CollectionSnapshot.Key(
            mailbox: folder, revision: revision, query: account.collectionSearch ?? "", locale: .current, zone: .current
        )
        if let snapshot = account.collectionSnapshot, snapshot.key == key { return snapshot }
        let items: [CollectionItem] =
            switch folder {
            case .drafts: drafts.map(CollectionItem.draft)
            case .outbox: account.outbox.map(CollectionItem.delivery)
            case .reminders: account.reminders.map(CollectionItem.reminder)
            default: []
            }
        let snapshot = CollectionSnapshot(key: key, items: items)
        account.collectionSnapshot = snapshot
        return snapshot
    }

    var collectionItems: [CollectionItem] { collectionSnapshot.items }

    var rowCount: Int { mailbox.isCollection ? collectionItems.count : inbox.threads.count }

    var selectedIndex: Int? {
        guard mailbox.isCollection else { return inbox.selectedIndex }
        return collectionSnapshot.index(for: session.collectionSelections[mailbox])
    }

    var selectedItem: CollectionItem? {
        guard mailbox.isCollection else { return nil }
        let snapshot = collectionSnapshot
        guard let index = snapshot.index(for: session.collectionSelections[mailbox]) else { return nil }
        return snapshot.items[index]
    }

    func moveSelection(by offset: Int) {
        if mailbox.isCollection {
            let snapshot = collectionSnapshot
            let index = (snapshot.index(for: session.collectionSelections[mailbox]) ?? 0) + offset
            guard snapshot.items.indices.contains(index) else { return }
            session.collectionSelections[mailbox] = snapshot.items[index].id
        } else {
            session.mail.move(by: offset)
        }
    }

    func startSearch() {
        rememberDraftBeforeSearch()
        session.zen = false
        session.searchRequest += 1
        if mailbox.isCollection {
            session.collectionSearch = session.collectionSearch ?? ""
        } else {
            session.searching = true
        }
    }

    var searchScope: SearchScope { SearchScope(space: space, collection: session.collection) }

    var searchOpen: Bool { mailbox.isCollection ? session.collectionSearch != nil : session.searching }

    var searchText: String { mailbox.isCollection ? session.collectionSearch ?? "" : session.searchText }

    func search(for text: String) {
        if mailbox.isCollection { session.collectionSearch = text } else { filter(text) }
    }

    private func rememberDraftBeforeSearch() {
        let body = session.editor?.bodyView
        let responder = body?.window?.firstResponder
        if let body, responder === body || body.awaitsFocus {
            session.draftBeforeSearch = session.editor
        } else if (responder as? NSTextView)?.isFieldEditor != true {
            session.draftBeforeSearch = nil
        }
    }

    func closeSearch(returningFocus: Bool) {
        defer { session.draftBeforeSearch = nil }
        if mailbox.isCollection {
            session.collectionSearch = nil
        } else {
            let editor = session.editor
            filter("")
            session.editor = editor
            session.searching = false
        }
        if returningFocus, let draft = session.draftBeforeSearch, draft === session.editor {
            draft.bodyView.window?.makeFirstResponder(draft.bodyView)
        }
    }
}

struct CollectionList: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    private static let nativeCellMargins = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 9)

    private var selection: Binding<String> {
        Binding(
            get: { workspace.selectedItem?.id ?? "" },
            set: { workspace.session.collectionSelections[workspace.mailbox] = $0 })
    }

    private var insets: EdgeInsets {
        EdgeInsets(
            top: 0, leading: theme.textColumn - Self.nativeCellMargins.leading,
            bottom: 0, trailing: theme.rowInset - Self.nativeCellMargins.trailing)
    }

    var body: some View {
        let selected = selection.wrappedValue
        ScrollViewReader { proxy in
            List(workspace.collectionItems, selection: selection) { item in
                VStack(spacing: 0) {
                    SelectionReader(selected: item.id == selected) { state in
                        CollectionRow(item: item, selection: state).environment(\._colorSchemeContrast, contrast)
                    }
                }
                .listRowInsets(insets)
                .listRowBackground(
                    Rectangle().fill(theme.colors.listBackground).overlay {
                        SelectionReader(selected: item.id == selected) { selection in
                            if selection != .ordinary {
                                SelectionHighlight(selection: selection, colors: theme.colors.inboxRow(selection))
                                    .environment(\.backgroundProminence, .standard)
                            }
                        }
                    }
                    .environment(\._colorSchemeContrast, contrast)
                )
                .tag(item.id)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.colors.listBackground)
            .background { ListName(name: workspace.mailbox.rawValue).frame(width: 0, height: 0) }
            .onChange(of: selected, initial: true) { _, value in proxy.scrollTo(value) }
            .task(id: selected) { proxy.scrollTo(selected) }
        }
    }
}

private struct SelectionReader<Content: View>: View {
    let selected: Bool
    @ViewBuilder let content: (RowSelection) -> Content
    @Environment(\.backgroundProminence) private var prominence

    private var selection: RowSelection {
        guard selected else { return .ordinary }
        return prominence == .increased ? .emphasized : .unemphasized
    }

    var body: some View { content(selection) }
}

private struct CollectionRow: View {
    let item: CollectionItem
    let selection: RowSelection
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let colors = theme.colors.inboxRow(selection)
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.title).font(theme.senderFont).replacingStyle(with: colors.text).lineLimit(1)
            Text(verbatim: item.subject).font(theme.listSubjectFont).replacingStyle(with: colors.text).lineLimit(1)
            Text(verbatim: item.detail).font(theme.previewFont).foregroundStyle(colors.detail)
                .lineLimit(theme.previewLines)
        }
        .padding(.vertical, theme.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CollectionReader: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        if let item = workspace.selectedItem {
            let focusMargin: CGFloat = workspace.zen ? FocusRing.clearance : 0
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: item.subject).font(theme.subjectFont).textSelection(.enabled)
                    switch item {
                    case .draft(let editor):
                        Button("Resume writing") { workspace.run(.resume(editor.id)) }.buttonStyle(.borderedProminent)
                        DraftPreview(sender: workspace.defaultSender, draft: MessagePreview(editor.draft))
                    case .delivery(let delivery):
                        status(item)
                        deliveryActions(delivery)
                        QueuedPreview(workspace: workspace, item: delivery)
                    case .reminder(let reminder):
                        status(item)
                        reminderActions(reminder)
                    }
                }
                .frame(maxWidth: theme.readerWidth, alignment: .leading)
                .padding(.horizontal, theme.readerInset)
                .padding(.vertical, theme.readerInset - focusMargin)
                .frame(maxWidth: .infinity)
                .background { ReadingFocus(reading: workspace.reading, workspace: workspace) }
            }
            .padding(.vertical, focusMargin)
            .id(item.id)
        } else if workspace.session.collectionSearch?.isEmpty == false {
            EmptyReader(title: "No matches", symbol: "magnifyingglass")
        } else {
            EmptyReader(title: "\(workspace.mailbox.rawValue) is empty", symbol: workspace.mailbox.symbol)
        }
    }

    private func status(_ item: CollectionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title).font(theme.senderFont)
            Text(item.detail).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func deliveryActions(_ item: Delivery) -> some View {
        HStack {
            if workspace.session.submitting == item.id {
                Text("Sending…")
            } else {
                switch item.state {
                case .queued:
                    if item.immediate != true || workspace.connection != nil {
                        Button(MailCommand.undoSend.label) { workspace.recall(item) }
                    }
                    Menu("Reschedule") {
                        Button("In one hour") { workspace.reschedule(item, to: workspace.deliveryTime(.later)) }
                        Button("Tomorrow morning") { workspace.reschedule(item, to: workspace.deliveryTime(.tomorrow)) }
                    }.fixedSize()
                case .failed:
                    Button("Retry send") { workspace.retry(item) }.disabled(
                        !workspace.sendingAllowed || workspace.session.submitting != nil)
                    Button("Return to drafts") { workspace.recall(item) }
                case .uncertain:
                    if workspace.connection == nil {
                        Button("Check delivery") { workspace.retry(item) }
                    } else {
                        Text("Check with your provider before resending. Delight won’t retry automatically.")
                    }
                }
            }
        }
    }

    private func reminderActions(_ reminder: Reminder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if reminder.ready {
                Button("Open conversation") { workspace.openReminder(reminder) }.buttonStyle(.borderedProminent)
            }
            HStack {
                Menu("Reschedule") {
                    Button("In one hour") {
                        workspace.updateReminder(reminder.rescheduled(to: workspace.deliveryTime(.later)))
                    }
                    Button("Tomorrow morning") {
                        workspace.updateReminder(reminder.rescheduled(to: workspace.deliveryTime(.tomorrow)))
                    }
                }.fixedSize()
                Button(reminder.ready ? "Dismiss" : "Cancel") { workspace.updateReminder(reminder, cancel: true) }
            }
        }
    }
}

actor PreviewReader {
    private var database: MailDatabase?

    func preview(_ item: Delivery, in space: MailSpace, url: URL) throws -> MessagePreview {
        try Task.checkCancellation()
        if database?.url != url { database = try MailDatabase(url: url) }
        guard let database else { throw MailStoreError.database }
        return try database.preview(item, in: space)
    }
}

extension Workspace {
    func queuedPreview(_ item: Delivery, in space: MailSpace) async throws -> MessagePreview {
        guard let database else { throw MailStoreError.database }
        if let url = database.url { return try await previewReader.preview(item, in: space, url: url) }
        return try database.preview(item, in: space)
    }
}

private struct QueuedPreview: View {
    let workspace: Workspace
    let item: Delivery
    @State private var draft: MessagePreview?
    @State private var failed = false

    var body: some View {
        Group {
            if let draft {
                DraftPreview(sender: workspace.sender, draft: draft)
            } else if failed {
                Text("Preview unavailable")
            } else {
                ProgressView()
            }
        }
        .task(id: item) { [space = workspace.space] in
            failed = false
            draft = nil
            do {
                let preview = try await workspace.queuedPreview(item, in: space)
                guard !Task.isCancelled, space == workspace.space else { return }
                draft = preview
            } catch {
                guard !Task.isCancelled, space == workspace.space else { return }
                failed = true
            }
        }
    }
}

private struct DraftPreview: View {
    let sender: String
    let draft: MessagePreview
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                field("From", draft.from ?? sender)
                field("To", draft.recipient)
                if !draft.copies.isEmpty { field("Cc", draft.copies) }
                if !draft.blindCopies.isEmpty { field("Bcc", draft.blindCopies) }
            }
            ForEach(Array(draft.attachmentNames.enumerated()), id: \.offset) { _, name in
                Label(name, systemImage: "paperclip")
            }
            Divider().padding(.vertical, 8)
            Text(verbatim: draft.body).font(theme.messageFont)
        }.textSelection(.enabled)
    }

    private func field(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(verbatim: value.isEmpty ? "No recipient" : value)
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
        }
    }
}

private struct ListName: NSViewRepresentable {
    let name: String

    func makeNSView(context _: Context) -> Mark { Mark() }

    func updateNSView(_ mark: Mark, context _: Context) { mark.name = name }

    final class Mark: NSView {
        var name = "" { didSet { if name != oldValue { nameListOnceInstalled() } } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            nameListOnceInstalled()
        }

        private func nameListOnceInstalled() {
            Task { [weak self] in
                guard let self, window != nil else { return }
                sequence(first: self as NSView, next: \.superview).lazy.compactMap(Self.list).first?
                    .setAccessibilityLabel(name)
            }
        }

        private static func list(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table is ConversationTable ? nil : table }
            return view.subviews.lazy.compactMap(list).first
        }
    }
}
