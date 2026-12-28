import MailCore
import SwiftUI

struct MailSearch: View {
    let workspace: Workspace

    private var query: Binding<String> {
        Binding(get: { workspace.session.searchText }, set: { workspace.filter($0) })
    }

    private var recipients: [String] {
        let senders = workspace.senderChoices
        return senders + workspace.session.mail.aliases.filter { !senders.contains($0) }
    }

    var body: some View {
        SearchBar(workspace: workspace, text: query, pending: workspace.session.pendingSearch != nil) {
            workspace.filter("")
            workspace.session.searching = false
        } filter: {
            Menu("Filter by recipient", systemImage: "line.3.horizontal.decrease.circle") {
                ForEach(recipients, id: \.self) { address in
                    Button(address) { workspace.filter("to:" + address) }
                }
            }
            .menuStyle(.button)
            .buttonStyle(ToolbarIconStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Filter by recipient")
        }
    }
}

struct SearchBar<Filter: View>: View {
    let workspace: Workspace
    @Binding var text: String
    var pending = false
    let close: () -> Void
    @ViewBuilder let filter: Filter
    @FocusState private var focused: Bool
    @Environment(\.appearsActive) private var active
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            field
            filter
            Button("Close search", systemImage: "xmark.circle.fill", action: close)
                .buttonStyle(ToolbarIconStyle())
                .help("Close search (Esc)")
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
    }

    private var field: some View {
        HStack(spacing: 0) {
            SearchCue(pending: pending)
                .frame(width: theme.iconColumn)
                .frame(width: theme.textColumn - 6, height: theme.toolTarget)
                .overlay {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { focused = true }
                        .pointerStyle(.horizontalText)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHidden(true)
                }
            TextField("Search this section", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .modifier(
                    FieldFocus(
                        workspace: workspace, value: true, trigger: .search(workspace.session.searchRequest),
                        resting: false, focus: $focused)
                )
                .onSubmit { focused = false }
                .onExitCommand(perform: close)
                .padding(.trailing, 6)
        }
        .overlay {
            if focused && active {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(theme.colors.commandSelection.outline, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension SearchBar where Filter == EmptyView {
    init(workspace: Workspace, text: Binding<String>, close: @escaping () -> Void) {
        self.init(workspace: workspace, text: text, close: close) { EmptyView() }
    }
}

struct SearchCue: View {
    static let delay = Duration.milliseconds(150)

    let pending: Bool
    @State private var overdue = false

    var body: some View {
        ZStack {
            if pending && overdue {
                ProgressView().controlSize(.small).accessibilityLabel("Searching")
            } else {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .task(id: pending) {
            overdue = false
            guard pending, (try? await Task.sleep(for: Self.delay)) != nil else { return }
            overdue = true
        }
    }
}
