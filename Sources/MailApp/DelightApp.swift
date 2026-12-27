import MailCore
import SwiftUI

package func runDelight() {
    if Launch.isFocusLab(
        arguments: CommandLine.arguments, identifier: Bundle.main.bundleIdentifier,
        bundleName: Bundle.main.bundleURL.lastPathComponent,
        marked: Bundle.main.object(forInfoDictionaryKey: "DelightFocusLab") as? Bool == true)
    {
        FocusLabApp.main()
    } else {
        withExtendedLifetime(DelightIcon.followAppearance()) {
            DelightApp.main()
        }
    }
}

@Observable
public final class DraftTermination: NSObject, NSApplicationDelegate {
    @ObservationIgnored fileprivate weak var accounts: AccountCenter?
    @ObservationIgnored public var beforeQuit: (() async -> Void)?

    private func canQuit(_ libraries: [DraftLibrary]) -> Bool {
        guard libraries.contains(where: { $0.warning != nil }) else { return true }
        let alert = NSAlert()
        alert.messageText = "Some drafts couldn’t be saved"
        alert.informativeText = "Quitting now may lose changes to those drafts."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let libraries = accounts?.workspaces.map(\.library) ?? []
        guard libraries.contains(where: { $0.editors.contains { $0.importTask != nil } }) else {
            for library in libraries { library.save() }
            guard canQuit(libraries) else { return .terminateCancel }
            guard let beforeQuit else { return .terminateNow }
            Task {
                await beforeQuit()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        Task {
            for library in libraries { await library.finishImportsAndSave() }
            let quits = canQuit(libraries)
            if quits { await beforeQuit?() }
            sender.reply(toApplicationShouldTerminate: quits)
        }
        return .terminateLater
    }
}

enum Launch {
    static func isFocusLab(arguments: [String], identifier: String?, bundleName: String, marked: Bool) -> Bool {
        marked || arguments.contains("--focus-lab") || identifier == "com.jkufa.FocusLab.development"
            || bundleName == "Focus Lab.app"
    }

    static var localDirectory: URL {
        localDirectory(
            bundle: Bundle.main.bundleURL,
            root: Bundle.main.object(forInfoDictionaryKey: "DelightLocalRoot") as? String)
    }

    static func localDirectory(bundle: URL, root: String?) -> URL {
        if let root { return URL(filePath: root, directoryHint: .isDirectory) }
        return bundle.pathExtension == "app"
            ? bundle.deletingLastPathComponent() : URL.currentDirectory().appending(path: ".local")
    }
}

struct FocusLabApp: App {
    var body: some Scene {
        Window("Focus Lab", id: "focus-lab") {
            FocusLab(url: Launch.localDirectory.appending(path: "focus-lab.sqlite"))
                .frame(minWidth: 1000, minHeight: 640)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
        }
        .defaultSize(width: 1220, height: 780)
    }
}

struct DelightApp: App {
    @NSApplicationDelegateAdaptor(DraftTermination.self) private var termination
    @State private var session = MailSession()

    var body: some Scene {
        MailScene(session).environment(termination)
    }
}

@MainActor
@Observable
public final class MailSession {
    let accounts: AccountCenter
    let draftURL: URL

    public init() {
        accounts = AccountCenter()
        draftURL = Launch.localDirectory.appending(path: "sample-drafts.json")
    }

    public init(preview: MailPreview) {
        accounts = AccountCenter(preview: preview)
        draftURL = preview.root.appending(path: "sample-drafts.json")
    }

    public func refresh() {
        for workspace in accounts.connected.values { workspace.refreshMail() }
    }

    func open() async {
        await accounts.open(sampleFile: DraftFile(url: draftURL))
    }
}

public struct MailScene: Scene {
    @Environment(DraftTermination.self) private var termination
    @AppStorage private var undoDelay: Int
    private let session: MailSession
    private var accounts: AccountCenter { session.accounts }
    private var workspace: Workspace? { accounts.current }

    public init(_ session: MailSession) {
        self.session = session
        _undoDelay = AppStorage(wrappedValue: 10, "undoSendSeconds", store: session.accounts.defaults)
    }

    public var body: some Scene {
        @Bindable var accounts = accounts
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
                        await session.open()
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
                Group {
                    Button("Accounts…") { accounts.show(.accounts) }.keyboardShortcut(",")
                    Button("Rules…") { accounts.show(.rules) }
                }
                .disabled(
                    workspace == nil || accounts.presented || workspace?.guidePresented == true
                        || workspace?.palette == true || workspace?.settingsSheetOpen == true)
                Button("Refresh Mail") { workspace?.refreshMail() }.keyboardShortcut(
                    "r", modifiers: [.command, .option]
                )
                .disabled(
                    workspace?.connection?.refreshing != false || accounts.presented
                        || workspace?.settingsSheetOpen == true)
            }
            CommandGroup(replacing: .newItem) {
                menuItem(.compose, key: "n", modifiers: .command)
            }
            CommandMenu("Message") {
                menuItem(.reply, key: "r", modifiers: .command)
                menuItem(.replyAll, key: "r", modifiers: [.command, .shift])
                menuItem(.suggestions, key: "a", modifiers: [.command, .shift])
                menuItem(.toggleFocus, key: "f", modifiers: [.command, .shift])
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
                    accounts.presented || workspace?.guidePresented != false || workspace?.settingsSheetOpen == true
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
                accounts.presented || workspace?.settingsSheetOpen == true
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
        .sheet(isPresented: $workspace.focusSheetOpen) { CategorySettingsSheet(workspace: workspace) }
        .sheet(item: $workspace.ruleDraft) { draft in
            RuleEditor(workspace: workspace, draft: draft) { workspace.ruleDraft = nil }
                .frame(width: 500, height: 500)
        }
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
                Button("Accounts…") { workspace.accounts?.show(.accounts) }
                Button("Rules…") { workspace.accounts?.show(.rules) }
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
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(workspace.mailSections) { folder in
                        let selected = workspace.mailbox == folder
                        NavigationRow(title: folder.displayName, selected: selected) {
                            workspace.choose(folder)
                        } icon: {
                            Image(systemName: folder.symbol)
                                .accessibilityHidden(true)
                                .foregroundStyle(selected ? theme.colors.text : theme.colors.secondaryText)
                        } detail: {
                            if let count = workspace.collectionCount(folder), count > 0 {
                                let due = folder == .reminders ? workspace.session.reminders.count(where: \.ready) : 0
                                Text(due > 0 ? "\(due) due" : count.formatted()).font(theme.metadataFont)
                                    .foregroundStyle(due > 0 ? theme.colors.text : theme.colors.secondaryText)
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    MailFilters(workspace: workspace)
                    CategorySidebar(workspace: workspace)
                    SenderRules(workspace: workspace)
                }
            }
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

    private var correction: ((Int, Int) -> Void)? {
        guard workspace.editor == nil else { return nil }
        let source = workspace.space
        let snapshot = workspace.session.mail
        return { thread, message in
            guard workspace.space == source, let current = workspace.session.mail.thread(thread),
                let prior = snapshot.thread(thread),
                workspace.session.mail.focusRow(for: current) == snapshot.focusRow(for: prior)
            else { return }
            workspace.correctFocus(thread: thread, message: message)
        }
    }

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
                        Text(verbatim: workspace.sectionTitle).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .help("Jump to section (⌘J)")
                if workspace.mailbox == .inbox || workspace.mailbox.isCollection {
                    Text(workspace.rowCount, format: .number)
                        .font(theme.metadataFont)
                        .foregroundStyle(.secondary)
                }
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
            if workspace.mailbox == .inbox && workspace.offersFocusSetup {
                FocusSetupOffer(workspace: workspace)
                Divider()
            }
            if workspace.session.searching && !workspace.mailbox.isCollection {
                MailSearch(workspace: workspace).id(workspace.space)
                Divider()
            }
            ZStack {
                InboxList(
                    threads: workspace.session.mail.inbox.threads,
                    selectedIndex: workspace.session.mail.inbox.selectedIndex,
                    onSelect: workspace.select,
                    space: workspace.space, mail: workspace.session.mail,
                    onCorrect: correction, workspace: workspace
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
    @State private var asks = 0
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
                        AskDelightButton(workspace: workspace) { asks += 1 }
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
        .modifier(ViewedAfterPause(workspace: workspace))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder private var readingSurface: some View {
        if workspace.mailbox.isCollection {
            CollectionReader(workspace: workspace)
        } else {
            if let thread = workspace.inbox.selected {
                ThreadReader(
                    thread: thread, reading: workspace.zen && workspace.editor == nil,
                    replying: workspace.editor != nil, workspace: workspace, asks: asks
                )
                .id(thread.id)
            } else if !workspace.session.mail.search.isEmpty {
                ContentUnavailableView("No matches", systemImage: "magnifyingglass")
            } else if workspace.mailbox == .inbox {
                ContentUnavailableView(
                    "Focus is clear in \(workspace.space.rawValue)", systemImage: "checkmark.circle")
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
