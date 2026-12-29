import MailCore
import SwiftUI

private let nativeFocusRingWidth: CGFloat = 3.5

struct NavigationSelection: View {
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let colors = theme.colors.navigationSelection
        RoundedRectangle(cornerRadius: 6).fill(colors.fill).strokeBorder(colors.outline)
    }
}

enum SidebarItem: Hashable {
    case mailbox(Mailbox)
    case filters, newCategory
    case category(String)
    case hiddenSenders
}

private struct HiddenWhileCutOff: ViewModifier {
    @State private var whole = true

    func body(content: Content) -> some View {
        content
            .visualEffect { [whole] row, _ in row.opacity(whole ? 1 : 0) }
            .allowsHitTesting(whole)
            .onScrollVisibilityChange(threshold: 0.99) { whole = $0 }
    }
}

extension View {
    func sidebarItem(_ item: SidebarItem, focus: FocusState<SidebarItem?>.Binding) -> some View {
        self.focused(focus, equals: item).modifier(HiddenWhileCutOff()).id(item)
    }
}

struct NavigationLabel<Icon: View, Detail: View>: View {
    let title: String
    let selected: Bool
    @ViewBuilder let icon: Icon
    @ViewBuilder let detail: Detail
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            icon.frame(width: theme.iconColumn).accessibilityHidden(true)
                .padding(.trailing, theme.iconGap)
            Text(verbatim: title).lineLimit(1)
            Spacer(minLength: 6)
            detail
        }
        .padding(.horizontal, 10)
        .frame(height: 31)
        .background {
            if selected { NavigationSelection() }
        }
        .contentShape(.rect)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: nativeFocusRingWidth))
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
            NavigationLabel(title: title, selected: selected) {
                icon
            } detail: {
                detail
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct NavigationMenu<Items: View>: View {
    let title: String
    let symbol: String
    var selected = false
    @ViewBuilder let items: Items
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Menu {
            items
        } label: {
            NavigationLabel(title: title, selected: selected) {
                Image(systemName: symbol).accessibilityHidden(true)
                    .foregroundStyle(selected ? theme.colors.text : theme.colors.secondaryText)
            } detail: {
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(theme.colors.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 8)
    }
}

struct CategorySidebar: View {
    let workspace: Workspace
    let focus: FocusState<SidebarItem?>.Binding
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Categories").font(theme.metadataFont.bold()).foregroundStyle(.secondary)
                Spacer()
                Button("New Category", systemImage: "plus") {
                    workspace.session.categorySettings.present()
                }
                .buttonStyle(ToolbarIconStyle())
                .help("New category")
                .focused(focus, equals: .newCategory)
            }
            .padding(.leading, 18)
            .padding(.trailing, 9)
            .padding(.top, 6)
            .modifier(HiddenWhileCutOff())
            .id(SidebarItem.newCategory)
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
                .sidebarItem(.category(name), focus: focus)
            }
        }
    }
}

struct MailFilters: View {
    let workspace: Workspace

    var body: some View {
        let active = workspace.mailFilters.first { $0 == workspace.mailbox }
        NavigationMenu(
            title: active?.displayName ?? "Filters", symbol: "line.3.horizontal.decrease.circle",
            selected: active != nil
        ) {
            FilterChoices(workspace: workspace)
        }
        .accessibilityLabel("Filters")
        .accessibilityValue(active?.displayName ?? "")
    }
}

struct FilterChoices: View {
    let workspace: Workspace

    var body: some View {
        ForEach(workspace.mailFilters) { filter in
            let isOn = Binding {
                workspace.mailbox == filter
            } set: { _ in
                if workspace.mailbox != filter { workspace.choose(filter) }
            }
            Toggle(filter.displayName, systemImage: filter.symbol, isOn: isOn)
        }
    }
}

struct ReaderCategory: View {
    let workspace: Workspace
    let thread: MailThread
    @FocusState private var focused: Bool
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let name = workspace.session.mail.focusRow(for: thread).category
        let editing = workspace.editor != nil
        Menu {
            ReaderCategoryChoices(workspace: workspace, thread: thread.id, current: name)
        } label: {
            if let name {
                CategoryLabel(name: name, appearance: workspace.appearance(for: name))
                    .lineLimit(1)
            } else {
                Label("Category", systemImage: "tag").labelStyle(.iconOnly)
            }
        }
        .menuStyle(.button)
        .buttonStyle(ReaderCategoryStyle())
        .menuIndicator(.hidden)
        .focused($focused)
        .focusEffectDisabled()
        .disabled(editing)
        .accessibilityLabel("Category")
        .accessibilityValue(name ?? "Uncategorized")
        .help(help(name, editing: editing))
        .background {
            FittedFocusRing(focused: focused).padding(-FittedFocusRing.outset)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .frame(maxWidth: theme.categoryWidth, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func help(_ name: String?, editing: Bool) -> String {
        if editing { return "\(name ?? "Uncategorized"). Close the draft to change the category." }
        return name.map { "Change category from \($0) (V)" } ?? "Change category (V)"
    }
}

struct ReaderCategoryChoices: View {
    let workspace: Workspace
    let thread: Int
    let current: String?

    var body: some View {
        let selection = Binding {
            current
        } set: { category in
            workspace.categorize(thread: thread, as: category)
        }
        Picker("Category", selection: selection) {
            ForEach(workspace.categoryNames, id: \.self) { category in
                CategoryLabel(name: category, appearance: workspace.appearance(for: category))
                    .tag(Optional(category))
            }
            Divider()
            Text("Uncategorized").tag(String?.none)
        }
        .pickerStyle(.inline)
        .labelsHidden()
        if let current {
            Button("Edit Appearance…") { workspace.session.categorySettings.present(current) }
        }
        Button("New Category…") { workspace.session.categorySettings.present(for: thread) }
    }
}

private struct FittedFocusRing: NSViewRepresentable {
    static let outset = ReaderCategoryStyle.outset + nativeFocusRingWidth
    let focused: Bool

    func makeNSView(context _: Context) -> Ring { Ring() }

    func updateNSView(_ ring: Ring, context: Context) {
        ring.isHidden = !focused || context.environment.controlActiveState != .key
    }

    final class Ring: NSView {
        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func draw(_: NSRect) {
            let control = bounds.insetBy(dx: FittedFocusRing.outset, dy: FittedFocusRing.outset)
            let shape = RoundedRectangle(cornerRadius: 6)
                .inset(by: -ReaderCategoryStyle.outset - nativeFocusRingWidth / 2)
            let outline = NSBezierPath(cgPath: shape.path(in: control).cgPath)
            outline.lineWidth = nativeFocusRingWidth
            NSColor.keyboardFocusIndicatorColor.setStroke()
            outline.stroke()
        }
    }
}

private struct ReaderCategoryStyle: ButtonStyle {
    static let outset: CGFloat = 2
    @Environment(\.isEnabled) private var enabled
    @Environment(\.mailTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.label
            Image(systemName: "chevron.down")
                .font(theme.metadataFont.weight(.semibold))
                .imageScale(.small)
                .opacity(enabled ? 1 : 0)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .frame(minHeight: theme.toolTarget)
        .contentShape(.rect)
        .modifier(ToolFeedback(pressed: configuration.isPressed, outset: Self.outset))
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
