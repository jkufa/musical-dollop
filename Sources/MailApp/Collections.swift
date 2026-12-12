import MailCore
import SwiftUI

enum CollectionItem: Identifiable {
    case draft(Draft)
    case delivery(Delivery)
    case reminder(Reminder)

    var id: String {
        switch self {
        case .draft(let draft): draft.id.uuidString
        case .delivery(let item): item.id.uuidString
        case .reminder(let item): item.id
        }
    }

    var subject: String {
        switch self {
        case .draft(let draft): draft.subject.isEmpty ? "New message" : draft.subject
        case .delivery(let item): item.subject.isEmpty ? "No subject" : item.subject
        case .reminder(let item): item.subject
        }
    }

    var title: String {
        switch self {
        case .draft(let draft): draft.recipient.isEmpty ? "No recipient" : draft.recipient
        case .delivery(let item):
            switch item.state {
            case .queued: "Queued on this Mac"
            case .failed: "Send failed"
            case .uncertain: "Delivery unconfirmed"
            }
        case .reminder(let item):
            if item.kind == .snooze {
                item.ready ? "Back in Inbox" : "Snoozed"
            } else {
                item.ready ? "Follow up now" : "Follow up"
            }
        }
    }

    var detail: String {
        switch self {
        case .draft(let draft): draft.body.isEmpty ? "Empty draft" : draft.body
        case .delivery(let item): item.due.mailTime
        case .reminder(let item): item.due.mailTime
        }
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

    var collectionItems: [CollectionItem] {
        let items: [CollectionItem]
        switch mailbox {
        case .drafts: items = drafts.map { .draft($0.draft) }
        case .outbox: items = session.outbox.map(CollectionItem.delivery)
        case .reminders: items = session.reminders.map(CollectionItem.reminder)
        default: return []
        }
        guard let query = session.collectionSearch, !query.isEmpty else { return items }
        return items.filter { item in
            [item.subject, item.title, item.detail].contains { $0.localizedStandardContains(query) }
        }
    }

    var rowCount: Int { mailbox.isCollection ? collectionItems.count : inbox.threads.count }

    var selectedIndex: Int? {
        guard mailbox.isCollection else { return inbox.selectedIndex }
        let items = collectionItems
        return items.firstIndex { $0.id == session.collectionSelections[mailbox] } ?? items.indices.first
    }

    var selectedItem: CollectionItem? {
        let items = collectionItems
        return items.first { $0.id == session.collectionSelections[mailbox] } ?? items.first
    }

    func moveSelection(by offset: Int) {
        if mailbox.isCollection {
            let index = (selectedIndex ?? 0) + offset
            let items = collectionItems
            guard items.indices.contains(index) else { return }
            session.collectionSelections[mailbox] = items[index].id
        } else {
            session.mail.move(by: offset)
        }
    }

    func startSearch() {
        session.zen = false
        session.searchRequest += 1
        if mailbox.isCollection {
            session.collectionSearch = session.collectionSearch ?? ""
        } else {
            session.searching = true
        }
    }
}

struct CollectionList: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme
    @FocusState private var searching: Bool

    private var selection: Binding<String?> {
        Binding(
            get: { workspace.selectedItem?.id },
            set: { value in
                if let value { workspace.session.collectionSelections[workspace.mailbox] = value }
            })
    }

    var body: some View {
        if workspace.session.collectionSearch != nil {
            HStack {
                TextField(
                    "Search this section",
                    text: Binding(
                        get: { workspace.session.collectionSearch ?? "" },
                        set: { workspace.session.collectionSearch = $0 })
                )
                .focused($searching)
                .textFieldStyle(.plain)
                .onSubmit { searching = false }
                .onExitCommand { workspace.session.collectionSearch = nil }
                Button("Close search", systemImage: "xmark.circle.fill") { workspace.session.collectionSearch = nil }
                    .buttonStyle(.borderless).labelStyle(.iconOnly)
            }
            .padding(12)
            .onChange(of: workspace.session.searchRequest, initial: true) { _, _ in searching = true }
            Divider()
        }
        ScrollViewReader { proxy in
            List(workspace.collectionItems, selection: selection) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title).font(theme.senderFont).lineLimit(1)
                    Text(verbatim: item.subject).font(theme.listSubjectFont).lineLimit(1)
                    Text(verbatim: item.detail).font(theme.previewFont)
                        .foregroundStyle(.secondary).lineLimit(theme.previewLines)
                }
                .padding(.vertical, theme.rowVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .tag(item.id)
            }
            .listStyle(.inset)
            .onChange(of: selection.wrappedValue, initial: true) { _, value in
                if let value { proxy.scrollTo(value) }
            }
        }
    }
}

struct CollectionReader: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        if let item = workspace.selectedItem {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: item.subject).font(theme.subjectFont).textSelection(.enabled)
                    switch item {
                    case .draft(let draft):
                        Button("Resume writing") { workspace.run(.resume(draft.id)) }.buttonStyle(.borderedProminent)
                        DraftPreview(draft: MessagePreview(draft))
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
                .padding(theme.readerInset)
                .frame(maxWidth: .infinity)
            }
            .id(item.id)
        } else if workspace.session.collectionSearch?.isEmpty == false {
            ContentUnavailableView("No matches", systemImage: "magnifyingglass")
        } else {
            ContentUnavailableView("\(workspace.mailbox.rawValue) is empty", systemImage: workspace.mailbox.symbol)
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
            switch item.state {
            case .queued:
                if item.immediate != true { Button("Undo Send") { workspace.recall(item) } }
                Menu("Reschedule") {
                    Button("In one hour") { workspace.reschedule(item, to: workspace.deliveryTime(.later)) }
                    Button("Tomorrow morning") { workspace.reschedule(item, to: workspace.deliveryTime(.tomorrow)) }
                }.fixedSize()
            case .failed:
                Button("Retry send") { workspace.retry(item) }
                Button("Return to drafts") { workspace.recall(item) }
            case .uncertain:
                Button("Check delivery") { workspace.retry(item) }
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

private struct QueuedPreview: View {
    let workspace: Workspace
    let item: Delivery
    @State private var draft: MessagePreview?
    @State private var failed = false

    var body: some View {
        Group {
            if let draft {
                DraftPreview(draft: draft)
            } else if failed {
                Text("Preview unavailable")
            } else {
                ProgressView()
            }
        }
        .task(id: item.due) {
            do {
                draft = try workspace.database?.preview(item, in: workspace.space)
            } catch {
                failed = true
            }
        }
    }
}

private struct DraftPreview: View {
    let draft: MessagePreview
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("From  \(draft.space.address)")
            Text("To  \(draft.recipient)")
            if !draft.copies.isEmpty { Text("Cc  \(draft.copies)") }
            if !draft.blindCopies.isEmpty { Text("Bcc  \(draft.blindCopies)") }
            ForEach(Array(draft.attachmentNames.enumerated()), id: \.offset) { _, name in
                Label(name, systemImage: "paperclip")
            }
            Divider().padding(.vertical, 8)
            Text(verbatim: draft.body).font(theme.messageFont)
        }.textSelection(.enabled)
    }
}
