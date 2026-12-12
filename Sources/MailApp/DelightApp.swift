import MailCore
import SwiftUI

private final class DraftTermination: NSObject, NSApplicationDelegate {
    weak var accounts: AccountCenter?

    private func canQuit(_ libraries: [DraftLibrary]) -> Bool {
        guard libraries.contains(where: { $0.warning != nil }) else { return true }
        let alert = NSAlert()
        alert.messageText = "Some drafts couldn’t be saved"
        alert.informativeText = "Quitting now may lose changes to those drafts."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let libraries = accounts?.workspaces.map(\.library) ?? []
        guard libraries.contains(where: { $0.editors.contains { $0.importTask != nil } }) else {
            for library in libraries { library.save() }
            return canQuit(libraries) ? .terminateNow : .terminateCancel
        }
        Task {
            for library in libraries { await library.finishImportsAndSave() }
            sender.reply(toApplicationShouldTerminate: canQuit(libraries))
        }
        return .terminateLater
    }
}

@main
struct DelightApp: App {
    @NSApplicationDelegateAdaptor(DraftTermination.self) private var termination
    @AppStorage("undoSendSeconds") private var undoDelay = 10
    @State private var accounts = AccountCenter()
    private var workspace: Workspace? { accounts.current }

    private static var draftURL: URL {
        let bundle = Bundle.main.bundleURL
        let local =
            bundle.pathExtension == "app"
            ? bundle.deletingLastPathComponent() : URL.currentDirectory().appending(path: ".local")
        return local.appending(path: "sample-drafts.json")
    }

    var body: some Scene {
        Window("Delight", id: "inbox") {
            if let workspace {
                MailWindow(workspace: workspace)
                    .id(ObjectIdentifier(workspace))
                    .sheet(isPresented: $accounts.presented) { AccountsView(accounts: accounts) }
                    .onChange(of: undoDelay, initial: true) { _, delay in accounts.undoDelay = delay }
                    .task {
                        while !Task.isCancelled {
                            accounts.process(now: Date())
                            do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        }
                    }
                    .onDisappear { workspace.library.save() }
                    .onAppear {
                        termination.accounts = accounts
                        NSApp.setActivationPolicy(.regular)
                        NSApp.activate()
                    }
            } else {
                ProgressView("Opening mail…")
                    .frame(minWidth: 910, maxWidth: .infinity, minHeight: 550, maxHeight: .infinity)
                    .task {
                        await accounts.open(sampleFile: DraftFile(url: Self.draftURL))
                    }
            }
        }
        .defaultSize(width: 1220, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                if let revision = Bundle.main.infoDictionary?["DelightRevision"] as? String {
                    Text("Build \(revision)")
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Accounts…") { accounts.presented = true }.keyboardShortcut(",")
                    .disabled(
                        workspace == nil || accounts.presented || workspace?.guidePresented == true
                            || workspace?.palette == true)
                Button("Refresh Mail") { workspace?.refreshMail() }.keyboardShortcut(
                    "r", modifiers: [.command, .option]
                )
                .disabled(workspace?.connection?.refreshing != false || accounts.presented)
            }
            CommandGroup(replacing: .newItem) {
                menuItem(.compose, key: "n", modifiers: .command)
            }
            CommandMenu("Message") {
                menuItem(.reply, key: "r", modifiers: .command)
                menuItem(.replyAll, key: "r", modifiers: [.command, .shift])
                menuItem(.schedule, key: "s", modifiers: [.command, .shift])
                menuItem(.undoSend, key: "u", modifiers: [.command, .option])
                Picker("Undo Send Delay", selection: $undoDelay) {
                    ForEach([5, 10, 20, 30], id: \.self) { seconds in
                        Text("\(seconds) seconds").tag(seconds)
                    }
                }.pickerStyle(.menu)
                Divider()
                menuItem(.space(.work), key: "1", modifiers: .command)
                menuItem(.space(.personal), key: "2", modifiers: .command)
            }
            CommandGroup(after: .help) {
                menuItem(.guide, key: "/", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("Commands…") { workspace?.togglePalette() }.disabled(
                    accounts.presented || workspace?.guidePresented != false
                )
                .keyboardShortcut("k")
                menuItem(.search, key: "f", modifiers: .command)
                menuItem(.jump, key: "j", modifiers: .command)
                menuItem(.nextSection, key: .tab, modifiers: .control)
                menuItem(.previousSection, key: .tab, modifiers: [.control, .shift])
                Divider()
                menuItem(.zen, key: "z", modifiers: [.command, .option])
                menuItem(.sidebar, key: "s", modifiers: [.command, .option])
                menuItem(.density, key: "d", modifiers: [.command, .shift])
                Divider()
                menuItem(.samples, key: "l", modifiers: [.command, .shift])
            }
        }
    }

    private func menuItem(_ command: MailCommand, key: KeyEquivalent, modifiers: EventModifiers) -> some View {
        Button(workspace?.title(for: command) ?? command.label) { workspace?.run(command) }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(
                accounts.presented
                    || (workspace.map { !$0.enabled(command) || $0.palette || $0.guidePresented } ?? true))
    }
}

struct MailWindow: View {
    @Bindable var workspace: Workspace

    var body: some View {
        HStack(spacing: 0) {
            let showSidebar = workspace.sidebar && !workspace.zen
            HStack(spacing: 0) {
                Sidebar(workspace: workspace)
                    .frame(width: 188)
                Divider()
            }
            .frame(width: showSidebar ? nil : 0)
            .clipped()
            .disabled(!showSidebar)
            .allowsHitTesting(showSidebar)
            .accessibilityHidden(!showSidebar)
            HSplitView {
                ConversationList(workspace: workspace)
                    .frame(
                        minWidth: workspace.zen ? 0 : 285,
                        idealWidth: workspace.zen ? 0 : 350, maxWidth: workspace.zen ? 0 : 390
                    )
                    .clipped()
                    .accessibilityHidden(workspace.zen)
                    .disabled(workspace.zen)
                    .layoutPriority(1)
                    .ignoresSafeArea()
                ReaderPane(workspace: workspace)
                    .frame(minWidth: 380, maxWidth: .infinity)
                    .ignoresSafeArea()
            }
        }
        .frame(minWidth: 910, minHeight: 550)
        .background(.background)
        .overlay(alignment: .bottom) {
            MailToasts(workspace: workspace)
        }
        .sheet(isPresented: $workspace.guidePresented) { CommandGuide() }
        .background(WindowKeys(workspace: workspace))
        .accessibilityHidden(workspace.palette)
        .overlay {
            if workspace.palette {
                Palette(workspace: workspace)
            }
        }
        .environment(\.mailTheme, MailTheme(density: workspace.density))
        .ignoresSafeArea()
    }
}

private struct Sidebar: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                ToolButton(.sidebar, workspace: workspace)
            }
            .padding(.trailing, 9)
            .frame(height: theme.toolbarHeight)
            Menu {
                ForEach(MailSpace.allCases, id: \.self) { space in
                    Button(space.rawValue, systemImage: space.symbol) { workspace.run(.space(space)) }
                        .disabled(space == workspace.space)
                }
                Divider()
                Button("Accounts…") { workspace.accounts?.presented = true }
            } label: {
                Label(workspace.space.rawValue, systemImage: workspace.space.symbol)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            if let mailbox = workspace.connection {
                MailboxStatus(workspace: workspace, mailbox: mailbox)
            } else {
                Button("Connect an account…") { workspace.accounts?.presented = true }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.bottom, 10)
            }
            ForEach(workspace.space.sections) { folder in
                let selected = workspace.mailbox == folder
                Button {
                    workspace.choose(folder)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: folder.symbol)
                            .accessibilityHidden(true)
                            .frame(width: 17)
                            .foregroundStyle(selected ? .primary : .secondary)
                        Text(folder.rawValue)
                        Spacer()
                        if let count = workspace.collectionCount(folder), count > 0 {
                            let due = folder == .reminders ? workspace.session.reminders.count(where: \.ready) : 0
                            Text(due > 0 ? "\(due) due" : count.formatted()).font(theme.metadataFont)
                                .foregroundStyle(due > 0 ? .primary : .secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 31)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .padding(.horizontal, 8)
            }
            SenderRules(workspace: workspace)
            Spacer()
            Button {
                workspace.run(.guide)
            } label: {
                HStack {
                    Label(MailCommand.guide.label, systemImage: MailCommand.guide.symbol)
                    Spacer()
                    Text(MailCommand.guide.shortcut).font(theme.metadataFont)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }.buttonStyle(.plain)
            Button {
                workspace.togglePalette()
            } label: {
                HStack {
                    Label("Commands", systemImage: "command")
                    Spacer()
                    Text("⌘K")
                        .font(theme.metadataFont)
                }
                .foregroundStyle(.secondary)
                .padding(16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .background(.regularMaterial)
    }
}

private struct ConversationList: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if !workspace.sidebar {
                    ToolButton(.sidebar, workspace: workspace)
                }
                Button {
                    workspace.run(.jump)
                } label: {
                    HStack(spacing: 4) {
                        Text(workspace.mailbox.rawValue).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .help("Jump to section (⌘J)")
                Text(workspace.rowCount, format: .number)
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ToolButton(.search, workspace: workspace)
                ToolButton(.compose, workspace: workspace)
                ToolButton(.density, workspace: workspace, symbol: "rectangle.compress.vertical")
            }
            .padding(.leading, workspace.sidebar ? theme.rowInset + 12 : 80)
            .padding(.trailing, 12)
            .frame(height: theme.toolbarHeight)
            .background(.background)
            Divider()
            if workspace.session.searching && !workspace.mailbox.isCollection {
                MailSearch(workspace: workspace).id(workspace.space)
                Divider()
            }
            ZStack {
                InboxList(
                    threads: workspace.session.mail.inbox.threads,
                    selectedIndex: workspace.session.mail.inbox.selectedIndex,
                    onSelect: workspace.select,
                    space: workspace.space
                )
                .opacity(workspace.mailbox.isCollection ? 0 : 1)
                .disabled(workspace.mailbox.isCollection)
                .allowsHitTesting(!workspace.mailbox.isCollection)
                .accessibilityHidden(workspace.mailbox.isCollection)
                if workspace.mailbox.isCollection {
                    VStack(spacing: 0) {
                        CollectionList(workspace: workspace).id(workspace.mailbox)
                    }.id(workspace.space)
                }
            }
        }
    }
}

private struct ReaderPane: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if workspace.zen {
                    Button("Exit Zen Mode", systemImage: "viewfinder") { workspace.run(.zen) }
                        .buttonStyle(.borderless)
                        .help("Exit Zen Mode (⌥⌘Z)")
                    Spacer()
                    if !workspace.mailbox.isCollection {
                        ToolButton(.reply, workspace: workspace)
                        ToolButton(.replyAll, workspace: workspace)
                    }
                } else {
                    ToolButton(.zen, workspace: workspace)
                    Spacer()
                    if !workspace.mailbox.isCollection {
                        ToolButton(.reply, workspace: workspace)
                        ToolButton(.replyAll, workspace: workspace)
                        Divider().frame(height: 15).padding(.horizontal, 4)
                        ToolButton(.settle, workspace: workspace)
                        ToolButton(.move, workspace: workspace)
                        SenderMenu(workspace: workspace)
                        Divider().frame(height: 15).padding(.horizontal, 4)
                    }
                    Button {
                        workspace.togglePalette()
                    } label: {
                        Label("Commands", systemImage: "command").labelStyle(.iconOnly)
                            .frame(width: 23, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help("Commands (⌘K)")
                    Divider().frame(height: 15).padding(.horizontal, 6)
                    ToolButton(.previous, workspace: workspace)
                    ToolButton(.next, workspace: workspace)
                }
            }
            .padding(.leading, workspace.zen ? 84 : 14)
            .padding(.trailing, 16)
            .frame(height: theme.toolbarHeight)
            .background(.background)
            Divider()
            content.id(workspace.space).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder private var readingSurface: some View {
        if workspace.mailbox.isCollection {
            CollectionReader(workspace: workspace)
        } else {
            if let thread = workspace.inbox.selected {
                ThreadReader(
                    thread: thread, reading: workspace.zen && workspace.editor == nil,
                    replying: workspace.editor != nil
                )
                .id(thread.id)
            } else if !workspace.session.mail.search.isEmpty {
                ContentUnavailableView("No matches", systemImage: "magnifyingglass")
            } else if workspace.mailbox == .inbox {
                ContentUnavailableView(
                    "\(workspace.space.rawValue) inbox is clear", systemImage: "checkmark.circle")
            } else {
                ContentUnavailableView("No messages", systemImage: workspace.mailbox.symbol)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if workspace.mailbox.isCollection || workspace.showsConversation {
                readingSurface
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            draftSurface
                .id(workspace.editor?.threadID ?? workspace.inbox.selected?.id)
                .layoutPriority(1)
        }
    }

    private var draftSurface: some View {
        let motion = theme.motion(reduceMotion: reduceMotion)
        return VStack(spacing: 0) {
            if let editor = workspace.editor {
                Composer(workspace: workspace, editor: editor)
                    .id(editor.id)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 6)), removal: .identity))
            } else if !workspace.mailbox.isCollection, let draft = workspace.folded {
                FoldedDraft(workspace: workspace, editor: draft)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: -4)), removal: .identity))
            }
        }
        .animation(motion.arrival, value: workspace.editor?.id)
    }
}

struct ToolButton: View {
    let command: MailCommand
    let workspace: Workspace
    let symbol: String

    init(_ command: MailCommand, workspace: Workspace, symbol: String? = nil) {
        self.command = command
        self.workspace = workspace
        self.symbol = symbol ?? command.symbol
    }

    var body: some View {
        let name = workspace.title(for: command)
        Button {
            workspace.run(command)
        } label: {
            Label(name, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(width: 23, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(!workspace.enabled(command))
        .help("\(name) (\(command.shortcut))")
    }
}
