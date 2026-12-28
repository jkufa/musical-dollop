import MailCore
import SwiftUI

struct SearchScope: Hashable {
    let space: MailSpace
    let collection: Mailbox?
}

struct SearchBar: View {
    let workspace: Workspace
    @FocusState private var focus: SearchScope?
    @Environment(\.appearsActive) private var active
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            field(for: workspace.searchScope)
            if !workspace.mailbox.isCollection { RecipientFilter(workspace: workspace) }
            Button("Close search", systemImage: "xmark.circle.fill") {
                workspace.closeSearch(returningFocus: focus == workspace.searchScope)
            }
            .buttonStyle(ToolbarIconStyle())
            .help("Close search (Esc)")
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
    }

    private func query(in scope: SearchScope) -> Binding<String> {
        Binding(
            get: { workspace.searchText },
            set: { commit($0, from: scope) })
    }

    private func commit(_ text: String, from scope: SearchScope) {
        guard workspace.searchOpen, scope == workspace.searchScope else { return }
        workspace.search(for: text)
    }

    private var pending: Bool { !workspace.mailbox.isCollection && workspace.session.pendingSearch != nil }

    private func field(for scope: SearchScope) -> some View {
        HStack(spacing: 0) {
            SearchCue(pending: pending)
                .frame(width: theme.iconColumn)
                .frame(width: theme.textColumn - 6, height: theme.toolTarget)
                .overlay {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { focus = scope }
                        .pointerStyle(.horizontalText)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHidden(true)
                }
            TextField("Search this section", text: query(in: scope))
                .textFieldStyle(.plain)
                .accessibilityLabel("Search \(workspace.sectionTitle) in \(scope.space.rawValue)")
                .focused($focus, equals: scope)
                .modifier(
                    FieldFocus(
                        workspace: workspace, value: scope, trigger: .search(workspace.session.searchRequest),
                        resting: nil, focus: $focus)
                )
                .onSubmit { focus = nil }
                .onExitCommand { workspace.closeSearch(returningFocus: true) }
                .id(scope)
                .padding(.trailing, 6)
        }
        .overlay {
            if focus == scope && active {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(theme.colors.commandSelection.outline, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct RecipientFilter: View {
    let workspace: Workspace

    private var recipients: [String] {
        let senders = workspace.senderChoices
        return senders + workspace.session.mail.aliases.filter { !senders.contains($0) }
    }

    var body: some View {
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
