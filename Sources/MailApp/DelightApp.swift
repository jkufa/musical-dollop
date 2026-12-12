import MailCore
import SwiftUI

@main
struct DelightApp: App {
    @State private var workspace = Workspace(file: DraftFile(url: draftURL))

    private static var draftURL: URL {
        let bundle = Bundle.main.bundleURL
        let local =
            bundle.pathExtension == "app"
            ? bundle.deletingLastPathComponent() : URL.currentDirectory().appending(path: ".local")
        return local.appending(path: "sample-drafts.json")
    }

    var body: some Scene {
        Window("Delight", id: "inbox") {
            MailWindow(workspace: workspace)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    workspace.library.save()
                }
                .onDisappear { workspace.library.save() }
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
        }
        .defaultSize(width: 1220, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                menuItem(.compose, key: "n", modifiers: .command)
            }
            CommandMenu("Message") {
                menuItem(.reply, key: "r", modifiers: .command)
                menuItem(.replyAll, key: "r", modifiers: [.command, .shift])
                menuItem(.schedule, key: "s", modifiers: [.command, .shift])
                Divider()
                menuItem(.space(.work), key: "1", modifiers: .command)
                menuItem(.space(.personal), key: "2", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("Commands…") { workspace.togglePalette() }
                    .keyboardShortcut("k")
                menuItem(.sidebar, key: "s", modifiers: [.command, .option])
                menuItem(.density, key: "d", modifiers: [.command, .shift])
                Divider()
                menuItem(.samples, key: "l", modifiers: [.command, .shift])
            }
        }
    }

    private func menuItem(_ command: MailCommand, key: KeyEquivalent, modifiers: EventModifiers) -> some View {
        Button(workspace.title(for: command)) { workspace.run(command) }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(!workspace.enabled(command) || workspace.palette)
    }
}

struct MailWindow: View {
    let workspace: Workspace

    var body: some View {
        HStack(spacing: 0) {
            if workspace.sidebar && !workspace.reading {
                Sidebar(workspace: workspace)
                    .frame(width: 188)
                Divider()
            }
            HSplitView {
                ConversationList(workspace: workspace)
                    .frame(
                        minWidth: workspace.reading ? 0 : 285,
                        idealWidth: workspace.reading ? 0 : 350, maxWidth: workspace.reading ? 0 : 390
                    )
                    .clipped()
                    .accessibilityHidden(workspace.reading)
                    .disabled(workspace.reading)
                    .layoutPriority(1)
                    .ignoresSafeArea()
                ReaderPane(workspace: workspace)
                    .frame(minWidth: 380, maxWidth: .infinity)
                    .ignoresSafeArea()
            }
        }
        .frame(minWidth: 910, minHeight: 550)
        .background(.background)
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
            } label: {
                Label(workspace.space.rawValue, systemImage: workspace.space.symbol)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            ForEach(Mailbox.allCases.filter { workspace.space.destinations.contains($0.folder) }) { folder in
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
            if !workspace.drafts.isEmpty {
                Menu {
                    ForEach(workspace.drafts) { editor in
                        Button(editor.draft.preview) { workspace.run(.resume(editor.id)) }
                    }
                } label: {
                    Label("Drafts (\(workspace.drafts.count))", systemImage: "pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }
            Spacer()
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
                Text(workspace.mailbox.rawValue)
                    .font(.headline)
                    .lineLimit(1)
                Text(workspace.inbox.threads.count, format: .number)
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ToolButton(.compose, workspace: workspace)
                ToolButton(.density, workspace: workspace, symbol: "rectangle.compress.vertical")
            }
            .padding(.leading, workspace.sidebar ? theme.rowInset + 12 : 80)
            .padding(.trailing, 12)
            .frame(height: theme.toolbarHeight)
            .background(.background)
            Divider()
            InboxList(
                threads: workspace.inbox.threads,
                selectedIndex: workspace.inbox.selectedIndex,
                onSelect: workspace.select,
                onOpen: { workspace.run(.open) },
                space: workspace.space
            )
        }
    }
}

private struct ReaderPane: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ToolButton(
                    .open, workspace: workspace,
                    symbol: workspace.reading ? "arrow.left" : "arrow.up.left.and.arrow.down.right")
                Spacer()
                if workspace.reading { ToolButton(.compose, workspace: workspace) }
                ToolButton(.reply, workspace: workspace)
                ToolButton(.replyAll, workspace: workspace)
                Divider().frame(height: 15).padding(.horizontal, 4)
                ToolButton(.archive, workspace: workspace)
                ToolButton(.move, workspace: workspace)
                Divider().frame(height: 15).padding(.horizontal, 4)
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
            .padding(.leading, workspace.reading ? 84 : 14)
            .padding(.trailing, 16)
            .frame(height: theme.toolbarHeight)
            .background(.background)
            Divider()
            if let warning = workspace.library.warning {
                Text(warning).padding(8).foregroundStyle(.red)
            }
            if let notice = workspace.session.notice {
                HStack {
                    Text(notice).lineLimit(2)
                    Spacer()
                    if workspace.session.showUndo {
                        Button("Undo") { workspace.run(.undo) }
                    }
                    Button("Dismiss", systemImage: "xmark") { workspace.clearNotice() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                .padding(12)
                .background(.quaternary)
            }
            content.id(workspace.space).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var content: some View {
        VStack(spacing: 0) {
            if !workspace.composingNew {
                if let thread = workspace.inbox.selected {
                    ThreadReader(
                        thread: thread, reading: workspace.reading && workspace.editor == nil,
                        replying: workspace.editor != nil
                    )
                    .id(thread.id)
                } else if workspace.mailbox == .inbox {
                    ContentUnavailableView(
                        "\(workspace.space.rawValue) inbox is clear", systemImage: "checkmark.circle")
                } else {
                    ContentUnavailableView("No messages", systemImage: workspace.mailbox.symbol)
                }
            }
            if let editor = workspace.editor {
                Composer(workspace: workspace, editor: editor)
                    .id(editor.id)
                    .layoutPriority(1)
                    .transition(.opacity)
            } else if let draft = workspace.folded {
                FoldedDraft(workspace: workspace, editor: draft)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: workspace.editor?.draft.threadID)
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
