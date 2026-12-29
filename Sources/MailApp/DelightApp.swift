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
            CurrentAccount(accounts: accounts) { workspace in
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
            } empty: {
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
            CommandGroup(before: .undoRedo) { filingUndo }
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

    func menuItem(
        _ command: MailCommand, key: KeyEquivalent? = nil, modifiers: EventModifiers = []
    ) -> some View {
        Button(workspace?.title(for: command) ?? command.label) { workspace?.run(command) }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: modifiers) })
            .disabled(!available(command))
    }

    private func available(_ command: MailCommand) -> Bool {
        guard let workspace, !accounts.presented, !workspace.settingsSheetOpen else { return false }
        return workspace.enabled(command) && !workspace.palette && !workspace.guidePresented
    }

    var filingOwnsUndo: Bool { available(.undo) && workspace?.editingText == false }

    @ViewBuilder var filingUndo: some View {
        if filingOwnsUndo {
            Button(workspace?.title(for: .undo) ?? MailCommand.undo.label) {
                if workspace?.editingText == true {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else {
                    workspace?.run(.undo)
                }
            }
            .keyboardShortcut("z")
        } else {
            menuItem(.undo)
        }
    }
}

struct CurrentAccount<Content: View, Empty: View>: View {
    let accounts: AccountCenter
    @ViewBuilder let content: (Workspace) -> Content
    @ViewBuilder let empty: () -> Empty
    @State private var listWidth = MailWindow.openingListWidth

    var body: some View {
        if let workspace = accounts.current {
            content(workspace).environment(\.listWidth, listWidth)
        } else {
            empty()
        }
    }
}

struct MailWindow: View {
    private static let narrowestList: CGFloat = 285
    private static let widestList: CGFloat = 390
    private static let narrowestReader: CGFloat = 380
    private static let divider: CGFloat = 1
    static var openingListWidth: PaneWidth { PaneWidth(widestList, besideAtLeast: narrowestReader) }

    @Bindable var workspace: Workspace
    @Environment(\.listWidth) private var sharedListWidth
    @State private var ownListWidth = Self.openingListWidth

    private var listWidth: PaneWidth { sharedListWidth ?? ownListWidth }
    private var listWidths: ClosedRange<CGFloat> {
        workspace.zen ? listWidth.shown...listWidth.shown : Self.narrowestList...Self.widestList
    }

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
            .accessibilityHidden(!showSidebar || workspace.palette)
            HSplitView {
                ConversationList(workspace: workspace)
                    .passesTabToNeighbors()
                    .frame(
                        minWidth: listWidths.lowerBound,
                        idealWidth: listWidths.upperBound, maxWidth: listWidths.upperBound
                    )
                    .holdsWidth(listWidth)
                    .clipped()
                    .accessibilityHidden(workspace.zen)
                    .disabled(workspace.zen)
                    .ignoresSafeArea()
                ReaderPane(workspace: workspace)
                    .passesTabToNeighbors()
                    .frame(minWidth: Self.narrowestReader, maxWidth: .infinity)
                    .layoutPriority(1)
                    .ignoresSafeArea()
            }
            .padding(.leading, workspace.zen ? -(listWidth.shown + Self.divider) : 0)
            .accessibilityHidden(workspace.palette)
        }
        .frame(minWidth: 910, minHeight: 550)
        .background(.background)
        .overlay(alignment: .bottom) {
            MailToasts(workspace: workspace)
                .accessibilityHidden(workspace.palette)
        }
        .sheet(isPresented: $workspace.guidePresented) { CommandGuide() }
        .sheet(isPresented: $workspace.focusSheetOpen) { CategorySettingsSheet(workspace: workspace) }
        .sheet(item: $workspace.ruleDraft) { draft in
            RuleEditor(workspace: workspace, draft: draft) { workspace.ruleDraft = nil }
                .frame(width: 500, height: 500)
        }
        .background(WindowKeys(workspace: workspace))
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
    @FocusState private var focus: SidebarItem?
    @Environment(\.mailTheme) private var theme

    private var selection: SidebarItem {
        if workspace.mailFilters.contains(workspace.mailbox) { return .filters }
        return workspace.mailbox == .category ? .category(workspace.sectionTitle) : .mailbox(workspace.mailbox)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                ToolButton(.sidebar, workspace: workspace)
            }
            .padding(.trailing, 9)
            .frame(height: theme.toolbarHeight)
            NavigationMenu(title: workspace.space.rawValue, symbol: workspace.space.symbol) {
                SpaceChoices(workspace: workspace)
                Divider()
                Button("Accounts…") { workspace.accounts?.show(.accounts) }
                Button("Rules…") { workspace.accounts?.show(.rules) }
            }
            .font(.headline)
            .accessibilityLabel("Space")
            .accessibilityValue(workspace.space.rawValue)
            .padding(.top, 6)
            if let mailbox = workspace.connection {
                MailboxStatus(workspace: workspace, mailbox: mailbox)
            } else {
                Button {
                    workspace.accounts?.presented = true
                } label: {
                    Text("Connect an account…").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(TextButtonStyle())
                .padding(.horizontal, 18).padding(.bottom, 4)
            }
            ScrollViewReader { scroll in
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
                                    let due =
                                        folder == .reminders ? workspace.session.reminders.count(where: \.ready) : 0
                                    Text(due > 0 ? "\(due) due" : count.formatted()).font(theme.metadataFont)
                                        .foregroundStyle(due > 0 ? theme.colors.text : theme.colors.secondaryText)
                                }
                            }
                            .padding(.horizontal, 8)
                            .sidebarItem(.mailbox(folder), focus: $focus)
                        }
                        MailFilters(workspace: workspace).sidebarItem(.filters, focus: $focus)
                        CategorySidebar(workspace: workspace, focus: $focus)
                        SenderRules(workspace: workspace).sidebarItem(.hiddenSenders, focus: $focus)
                    }
                    .padding(.bottom, 6)
                }
                .focusSection()
                .onChange(of: focus) { _, item in item.map { scroll.scrollTo($0) } }
                .onChange(of: selection, initial: true) { _, item in scroll.scrollTo(item) }
            }
            Divider()
            VStack(spacing: 0) {
                footer(MailCommand.guide.label, symbol: MailCommand.guide.symbol, hint: MailCommand.guide.shortcut) {
                    workspace.run(.guide)
                }
                footer("Commands", symbol: "command", hint: "⌘K") { workspace.togglePalette() }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(.regularMaterial)
    }

    private func footer(
        _ title: String, symbol: String, hint: String, action: @escaping () -> Void
    ) -> some View {
        NavigationRow(title: title, selected: false, action: action) {
            Image(systemName: symbol).accessibilityHidden(true)
        } detail: {
            Text(hint).font(theme.metadataFont)
        }
        .foregroundStyle(.secondary)
    }
}

struct SpaceChoices: View {
    let workspace: Workspace

    var body: some View {
        ForEach(MailSpace.allCases, id: \.self) { space in
            let isOn = Binding {
                workspace.space == space
            } set: { _ in
                workspace.run(.space(space))
            }
            Toggle(space.rawValue, systemImage: space.symbol, isOn: isOn)
        }
    }
}

private struct ConversationList: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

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

    private func heading(count: Bool = false) -> some View {
        HStack(spacing: 0) {
            Button {
                workspace.run(.jump)
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: workspace.sectionTitle).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                .frame(height: theme.toolTarget)
                .contentShape(.rect)
                .padding(.leading, 5).padding(.trailing, 4)
                .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: 2))
                .padding(.leading, -5).padding(.trailing, -4)
            }
            .buttonStyle(.plain)
            .help("\(workspace.sectionTitle)\nJump to section (\(MailCommand.jump.shortcut))")
            if count, workspace.mailbox == .inbox || workspace.mailbox.isCollection, workspace.rowCount > 0 {
                Text(workspace.rowCount, format: .number)
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.leading, 9)
            }
            Spacer(minLength: 0)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if !workspace.sidebar {
                    ToolButton(.sidebar, workspace: workspace)
                }
                ViewThatFits(in: .horizontal) {
                    heading(count: true)
                    heading()
                }
                ToolButton(.density, workspace: workspace, symbol: "rectangle.compress.vertical")
                ToolButton(.search, workspace: workspace)
                ToolButton(.compose, workspace: workspace)
            }
            .padding(.leading, workspace.sidebar ? theme.textColumn : 72)
            .padding(.trailing, 10)
            .frame(height: theme.toolbarHeight)
            .background(theme.colors.listBackground)
            Divider()
            if workspace.mailbox == .inbox && workspace.offersFocusSetup {
                FocusSetupOffer(workspace: workspace)
                Divider()
            }
            if workspace.searchOpen {
                SearchBar(workspace: workspace)
                Divider()
            }
            ZStack {
                InboxList(
                    threads: workspace.session.mail.inbox.threads,
                    selectedIndex: workspace.session.mail.inbox.selectedIndex,
                    onSelect: workspace.select,
                    space: workspace.space, mail: workspace.session.mail,
                    onCorrect: correction, workspace: workspace, move: workspace.session.move
                )
                .environment(\._colorSchemeContrast, contrast)
                .opacity(workspace.mailbox.isCollection ? 0 : 1)
                .disabled(workspace.mailbox.isCollection)
                .allowsHitTesting(!workspace.mailbox.isCollection)
                .accessibilityHidden(workspace.mailbox.isCollection)
                if let title = workspace.emptyListTitle {
                    EmptyList(title: title)
                }
                if workspace.mailbox.isCollection {
                    CollectionList(workspace: workspace)
                        .environment(\._colorSchemeContrast, contrast)
                        .id(workspace.mailbox).id(workspace.space)
                }
            }
        }
    }
}

private struct ReaderPane: View {
    let workspace: Workspace
    @State private var asks = 0
    @State private var subjectHeight: CGFloat = 0
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if workspace.zen {
                    Button("Exit Zen Mode", systemImage: MailCommand.zen.symbol) { workspace.run(.zen) }
                        .buttonStyle(TextButtonStyle())
                        .help("Exit Zen Mode (\(MailCommand.zen.shortcut))")
                } else {
                    ToolButton(.zen, workspace: workspace)
                }
                Spacer(minLength: 8)
                HStack(spacing: 14) {
                    if !workspace.mailbox.isCollection { messageTools }
                    if !workspace.zen { windowTools }
                }
            }
            .padding(.leading, workspace.zen ? 84 : 11)
            .padding(.trailing, 13)
            .frame(height: theme.toolbarHeight)
            Divider()
            content.id(workspace.space).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .backgroundStyle(theme.colors.listBackground)
        .modifier(ViewedAfterPause(workspace: workspace))
    }

    @ViewBuilder private var messageTools: some View {
        HStack(spacing: 1) {
            ToolButton(.reply, workspace: workspace)
            ToolButton(.replyAll, workspace: workspace)
        }
        if !workspace.zen {
            HStack(spacing: 1) {
                ToolButton(.settle, workspace: workspace)
                ToolButton(.move, workspace: workspace)
                AskDelightButton(workspace: workspace) { asks += 1 }
                SenderMenu(workspace: workspace)
            }
        }
    }

    @ViewBuilder private var windowTools: some View {
        Button("Commands", systemImage: "command") { workspace.togglePalette() }
            .buttonStyle(ToolbarIconStyle())
            .help("Commands (⌘K)")
        HStack(spacing: 1) {
            ToolButton(.previous, workspace: workspace)
            ToolButton(.next, workspace: workspace)
        }
    }

    private func recordSubjectHeightUnlessLeaving(_ thread: MailThread.ID) -> (CGFloat) -> Void {
        { [space = workspace.space] height in
            let leaving = workspace.space != space || workspace.inbox.selected?.id != thread
            if !leaving { subjectHeight = height }
        }
    }

    @ViewBuilder private var readingSurface: some View {
        if workspace.mailbox.isCollection {
            CollectionReader(workspace: workspace)
        } else {
            if let thread = workspace.inbox.selected {
                ThreadReader(
                    thread: thread, reading: workspace.reading,
                    replying: workspace.editor != nil, workspace: workspace, asks: asks,
                    onSubjectHeight: recordSubjectHeightUnlessLeaving(thread.id)
                )
                .id(thread.id)
            } else if !workspace.session.mail.search.isEmpty {
                EmptyReader(title: "No matches", symbol: "magnifyingglass")
            } else if workspace.mailbox == .inbox {
                FocusClear(session: workspace.session)
            } else {
                EmptyReader(title: "No messages", symbol: workspace.mailbox.symbol)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if workspace.mailbox.isCollection || workspace.showsConversation {
                readingSurface
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            DraftSurface(workspace: workspace, extraSubjectHeight: max(0, subjectHeight - theme.toolTarget))
                .id(workspace.editor == nil ? workspace.inbox.selected?.id : workspace.editor?.threadID)
                .layoutPriority(1)
        }
    }
}
