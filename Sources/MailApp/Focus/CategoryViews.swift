import MailCore
import SwiftUI

struct NavigationSelection: View {
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let colors = theme.colors.navigationSelection
        RoundedRectangle(cornerRadius: 6).fill(colors.fill).strokeBorder(colors.outline)
    }
}

struct NavigationRow<Icon: View, Detail: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let detail: Detail

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon.frame(width: 17).accessibilityHidden(true)
                Text(verbatim: title).lineLimit(1)
                Spacer(minLength: 0)
                detail
            }
            .padding(.horizontal, 10)
            .frame(height: 31)
            .background {
                if selected { NavigationSelection() }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CategorySidebar: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Categories").font(theme.metadataFont.bold()).foregroundStyle(.secondary)
                Spacer()
                Button("New Category", systemImage: "plus") {
                    workspace.session.categorySettings.present()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("New category")
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 5)
            ForEach(workspace.categoryNames, id: \.self) { name in
                let selected = workspace.mailbox == .category && workspace.session.mail.selectedCategory == name
                NavigationRow(title: name, selected: selected) {
                    workspace.chooseCategory(name)
                } icon: {
                    Text(verbatim: workspace.appearance(for: name).emoji)
                } detail: {
                    EmptyView()
                }
                .help(name)
                .contextMenu {
                    Button("Edit Appearance…") { workspace.session.categorySettings.present(name) }
                }
                .padding(.horizontal, 8)
            }
        }
    }
}

struct MailFilters: View {
    let workspace: Workspace

    var body: some View {
        Menu {
            ForEach(workspace.mailFilters) { filter in
                Button(filter.displayName, systemImage: filter.symbol) { workspace.choose(filter) }
            }
        } label: {
            Label(
                workspace.mailFilters.contains(workspace.mailbox) ? workspace.sectionTitle : "Filters",
                systemImage: "line.3.horizontal.decrease.circle"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .frame(height: 31)
        .padding(.horizontal, 18)
    }
}

struct ReaderCategory: View {
    let workspace: Workspace
    let thread: MailThread

    var body: some View {
        let name = workspace.session.mail.focusRow(for: thread).category
        if workspace.editor == nil {
            categoryMenu(name)
        } else if let name {
            CategoryLabel(name: name, appearance: workspace.appearance(for: name))
                .lineLimit(1).frame(maxWidth: 132, alignment: .trailing)
        }
    }

    private func categoryMenu(_ name: String?) -> some View {
        Menu {
            ForEach(workspace.categoryNames, id: \.self) { category in
                Button {
                    workspace.categorize(thread: thread.id, as: category)
                } label: {
                    CategoryLabel(name: category, appearance: workspace.appearance(for: category))
                }
                .disabled(name == category)
            }
            Divider()
            Button("Uncategorized") { workspace.categorize(thread: thread.id, as: nil) }
                .disabled(name == nil)
            if let name {
                Button("Edit Appearance…") { workspace.session.categorySettings.present(name) }
            }
            Button("New Category…") { workspace.session.categorySettings.present(for: thread.id) }
        } label: {
            if let name {
                CategoryLabel(name: name, appearance: workspace.appearance(for: name))
                    .lineLimit(1)
            } else {
                Image(systemName: "tag").accessibilityLabel("Choose a category")
            }
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: name == nil ? 36 : 132, alignment: .trailing)
        .help(name.map { "Change category from \($0) (V)" } ?? "Change category (V)")
    }
}

struct MessageFocusAction: View {
    let workspace: Workspace
    let threadID: Int
    let messageID: Int

    var body: some View {
        let space = workspace.space
        let included = workspace.session.mail.isInFocus(thread: threadID, message: messageID)
        Button(included ? "Remove from Focus" : "Add to Focus") {
            guard workspace.space == space, workspace.inbox.selected?.id == threadID,
                workspace.session.mail.isInFocus(thread: threadID, message: messageID) == included
            else { return }
            workspace.correctFocus(thread: threadID, message: messageID)
        }
        .disabled(workspace.editor != nil)
    }
}
