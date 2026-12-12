import SwiftUI

@main
struct DelightApp: App {
    @State private var workspace = Workspace()

    var body: some Scene {
        Window("Delight", id: "inbox") {
            MailWindow(workspace: workspace)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
        }
        .defaultSize(width: 1220, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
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
            Label("Personal", systemImage: "person.crop.circle")
                .font(.headline)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            ForEach(Mailbox.allCases) { folder in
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
                onOpen: { workspace.run(.open) }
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
            if let thread = workspace.inbox.selected {
                ThreadReader(thread: thread, reading: workspace.reading)
                    .id(thread.id)
            } else {
                ContentUnavailableView("No messages", systemImage: "tray")
            }
        }
    }
}

private struct ToolButton: View {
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
