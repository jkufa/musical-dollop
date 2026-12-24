import MailCore
import SwiftUI

struct FocusLab: View {
    @State private var work: FocusLabAccount
    @State private var personal: FocusLabAccount
    @State private var space = MailSpace.work

    init(url: URL? = nil) {
        _work = State(initialValue: FocusLabAccount(space: .work, url: url))
        _personal = State(initialValue: FocusLabAccount(space: .personal, url: url))
    }

    var body: some View {
        FocusLabContent(account: space == .work ? work : personal, space: $space)
            .task {
                await work.perform(.open)
                await personal.perform(.open)
            }
    }
}

struct FocusLabContent: View {
    let account: FocusLabAccount
    @Binding var space: MailSpace
    @Environment(\.mailTheme) private var theme
    @State private var resetting = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if account.inbox.items.isEmpty {
                if let problem = account.problem {
                    ContentUnavailableView {
                        Label("Couldn’t open sample mail", systemImage: "tray")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try Again") { account.run(.open) }
                        Button("Reset…") { resetting = true }
                    }
                } else {
                    ProgressView("Opening sample mail…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                if account.paused || account.inbox.offer != nil {
                    FocusRecovery(account: account)
                    Divider()
                }
                HStack(spacing: 0) {
                    FocusSidebar(account: account).frame(width: 200)
                    Divider()
                    HSplitView {
                        FocusList(account: account)
                            .id(space)
                            .frame(minWidth: 297, idealWidth: 350, maxWidth: 394)
                            .layoutPriority(1)
                        FocusLabReader(account: account).frame(minWidth: 432, maxWidth: .infinity)
                    }
                }
                Divider()
                footer
            }
        }
        .background(.background)
        .frame(minWidth: 1000, minHeight: 640)
        .alert("Reset \(space.rawValue) sample mail?", isPresented: $resetting) {
            Button("Cancel", role: .cancel) { resetting = false }
            Button("Reset", role: .destructive) { account.run(.reset) }
        } message: {
            Text("This replaces the sample messages, categories, corrections and rules in this Space only.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Picker("Space", selection: $space) {
                ForEach(MailSpace.allCases, id: \.self) { space in
                    Text(space.rawValue).tag(space)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 174)
            Divider().frame(height: 20)
            Label("Sample mail", systemImage: "tray.full").font(.headline)
            Spacer()
            HStack(spacing: 10) {
                arrivals
                if !account.paused {
                    Button("Simulate Outage", systemImage: "wifi.slash") { account.run(.outage) }
                        .help("Pause the sample sorter and deliver four messages.")
                        .disabled(account.inbox.offer != nil)
                }
                Divider().frame(height: 16)
                Button("Undo", systemImage: "arrow.uturn.backward") { account.run(.change(.undo)) }
                    .keyboardShortcut("z")
                    .help("Undo your last edit in this Space")
                    .disabled(!account.inbox.canUndo)
                Button("Reset…", systemImage: "arrow.counterclockwise") { resetting = true }
                    .help("Restore the original sample mail in this Space")
            }
            .disabled(account.busy || account.inbox.items.isEmpty)
        }
        .padding(.horizontal, 13)
        .frame(height: theme.toolbarHeight)
        .background(.bar)
    }

    private var arrivals: some View {
        Menu("Add Mail", systemImage: "plus") {
            Section("Fieldwork Jobs") {
                deliver(.digest)
                deliver(.interview)
            }
            Section("Coast Air") {
                deliver(.ticket)
                deliver(.change)
            }
            if space == .work {
                Section("Forge") {
                    deliver(.request)
                    deliver(.merged)
                }
            }
            Section("Other mail") {
                deliver(.issue)
                deliver(space == .work ? .proof : .family)
                deliver(.question)
            }
            if let message = account.selected?.match.message {
                Divider()
                Button("Urgent Reply to This Conversation") { account.run(.reply(message)) }
                Button("Trigger Due Reminder") { account.run(.change(.remind(message.id))) }
            }
        }
        .fixedSize()
    }

    private func deliver(_ sample: FocusSample) -> some View {
        Button(sample.rawValue) { account.run(.deliver(sample)) }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if account.busy {
                ProgressView().controlSize(.small)
                Text("Updating sample mail…")
            } else if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                Button("Reload") { account.run(.open) }
            } else if let item = account.arrived {
                let destination = item.inFocus ? "In Focus" : "Outside Focus"
                Text(
                    "\(item.message.kind ?? "New mail") arrived · \(destination) · \(item.category ?? "Uncategorized")")
                Button("Show") { account.show(.all, thread: item.message.threadID) }
            } else if let notice = account.notice {
                Text(notice).lineLimit(1)
            } else {
                Label("Local sample sorter", systemImage: "desktopcomputer")
                Text("No account or network access").foregroundStyle(.secondary)
            }
            Spacer()
            Text(account.space.address).foregroundStyle(.secondary)
        }
        .buttonStyle(.link)
        .font(theme.metadataFont)
        .padding(.horizontal, theme.rowInset)
        .frame(height: 32)
        .background(.bar)
    }
}

private struct FocusRecovery: View {
    let account: FocusLabAccount

    var body: some View {
        HStack(spacing: 12) {
            if account.paused {
                Label("Sorting is paused. New mail is appearing in Focus.", systemImage: "wifi.slash")
                Spacer()
                if account.folder != .focus { Button("Show Focus") { account.show(.focus) } }
                Button("Resume Sorting") { account.run(.recover) }.buttonStyle(.borderedProminent)
            } else if let offer = account.inbox.offer {
                let count = offer.threadIDs.count
                let noun = count == 1 ? "conversation" : "conversations"
                Label("Sorting is back. Move \(count) \(noun) out of Focus?", systemImage: "checkmark.circle")
                Spacer()
                let reviewing = account.folder == .review
                Button(reviewing ? "Done Reviewing" : "Review") { account.show(reviewing ? .focus : .review) }
                Button("Remove \(count) from Focus") { account.run(.change(.cleanup(offer))) }
                    .help("Leave these conversations in All Mail without changing future decisions.")
                Button("Dismiss") { account.run(.change(.dismiss(offer))) }
                    .help("Keep these conversations in Focus.")
            }
        }
        .disabled(account.busy)
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(.tint.opacity(0.07))
    }
}

private struct FocusSidebar: View {
    let account: FocusLabAccount
    @State private var adding = false
    @State private var rules = false
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    link(.focus)
                    link(.all)
                    HStack {
                        Text("Categories").font(theme.metadataFont.bold()).foregroundStyle(.secondary)
                        Spacer()
                        Button("New Category", systemImage: "plus") { adding = true }
                            .buttonStyle(.borderless)
                            .labelStyle(.iconOnly)
                            .help("New category")
                            .disabled(account.busy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 19)
                    .padding(.bottom, 4)
                    ForEach(account.inbox.categories, id: \.self) { name in link(.category(name)) }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }
            Divider()
            Button {
                rules = true
            } label: {
                HStack {
                    Label("Rules…", systemImage: "slider.horizontal.3")
                    Spacer()
                    Text(account.inbox.rules.count, format: .number).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .frame(height: 42)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .background(.regularMaterial)
        .sheet(isPresented: $rules) { FocusRules(account: account) }
        .sheet(isPresented: $adding) { FocusCategoryEditor(account: account) }
    }

    private func link(_ folder: FocusLabFolder) -> some View {
        let selected = folder == account.folder
        return Button {
            account.show(folder)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: folder.symbol)
                    .accessibilityHidden(true)
                    .foregroundStyle(.tint)
                    .frame(width: 18)
                Text(folder.title).lineLimit(1)
                Spacer(minLength: 2)
                if folder == .focus {
                    Text(account.count(folder), format: .number)
                        .font(theme.metadataFont)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 31)
            .background {
                if selected { RoundedRectangle(cornerRadius: 6).fill(.quaternary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(folder.title)
    }
}

private struct FocusList: View {
    let account: FocusLabAccount
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let rows = account.rows
        VStack(spacing: 0) {
            HStack {
                Text(account.folder.title).font(.headline).lineLimit(1)
                Text(rows.count, format: .number).font(theme.metadataFont).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, theme.rowInset)
            .frame(height: theme.toolbarHeight)
            Divider()
            ScrollViewReader { proxy in
                List(rows, selection: Binding(get: { account.selection }, set: { account.select($0) })) { row in
                    conversation(row).tag(row.id)
                }
                .listStyle(.plain)
                .accessibilityLabel("Conversations")
                .onChange(of: account.selection, initial: true) { _, selected in
                    if let selected { proxy.scrollTo(selected) }
                }
            }
        }
    }

    private func conversation(_ row: FocusConversation) -> some View {
        let message = row.match.message
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(message.sender).font(theme.senderFont).lineLimit(1)
                if row.items.count > 1 {
                    Text(row.items.count, format: .number).font(theme.metadataFont).foregroundStyle(.secondary)
                        .accessibilityLabel("\(row.items.count) messages")
                }
                Spacer(minLength: 0)
                if row.match.failure != nil {
                    Image(systemName: "wifi.slash").accessibilityLabel("Sorting unavailable")
                        .help("Sorting unavailable")
                } else if account.folder != .focus && row.inFocus {
                    Image(systemName: "scope").accessibilityLabel("Conversation in Focus")
                        .help("Conversation in Focus")
                }
                Text(FocusSample.timestamp(message)).font(theme.metadataFont).foregroundStyle(.secondary)
            }
            Text(message.subject).font(theme.listSubjectFont).lineLimit(1)
            Text(message.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                .font(theme.previewFont)
                .foregroundStyle(.secondary)
                .lineLimit(theme.previewLines, reservesSpace: true)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, theme.rowVerticalPadding - 4)
        .accessibilityElement(children: .combine)
    }
}
