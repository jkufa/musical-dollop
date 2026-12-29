import MailCore
import SwiftUI

package struct DesignFont: Identifiable {
    package enum Surface: CaseIterable { case inbox, reader }

    package let name: String
    package let surface: Surface
    package let usage: String
    package let font: Font

    package var id: String { name }
}

package struct DesignMeasure: Identifiable {
    package enum Kind { case spacing, width, height, lines, textSize }

    package let name: String
    package let usage: String
    package let value: CGFloat
    package let kind: Kind

    package var id: String { name }
}

package struct DesignColor: Identifiable {
    package enum Kind { case fill, outline, text, mark }

    package let name: String
    package let kind: Kind
    package let style: AnyShapeStyle
    package let color: (EnvironmentValues) -> Color?

    package var id: String { name }

    init(_ name: String, _ kind: Kind, _ style: ContrastStyle) {
        self.name = name
        self.kind = kind
        self.style = AnyShapeStyle(style)
        color = { style.resolve(in: $0) }
    }

    init(_ name: String, _ kind: Kind, _ style: SystemStyle<some ShapeStyle>, native: Color? = nil) {
        self.name = name
        self.kind = kind
        self.style = AnyShapeStyle(style)
        color = { style.replacement?.resolve(in: $0) ?? native }
    }
}

package struct DesignColorRole: Identifiable {
    package let name: String
    package let usage: String
    package let colors: [DesignColor]

    package var id: String { name }
}

package struct DesignCatalog {
    private let theme: MailTheme

    package init(density: Density, palette: SeedPalette? = nil) {
        theme = MailTheme(density: density, palette: palette)
    }

    package var fonts: [DesignFont] {
        [
            DesignFont(name: "senderFont", surface: .inbox, usage: "Sender in an inbox row", font: theme.senderFont),
            DesignFont(
                name: "listSubjectFont", surface: .inbox, usage: "Subject in an inbox row",
                font: theme.listSubjectFont),
            DesignFont(
                name: "previewFont", surface: .inbox, usage: "Body preview in an inbox row", font: theme.previewFont),
            DesignFont(
                name: "metadataFont", surface: .inbox, usage: "Time, counts and category names",
                font: theme.metadataFont),
            DesignFont(
                name: "subjectFont", surface: .reader, usage: "Subject above a conversation", font: theme.subjectFont),
            DesignFont(
                name: "messageFont", surface: .reader, usage: "Message text in the reader", font: theme.messageFont),
            DesignFont(
                name: "editorFont", surface: .reader, usage: "Reply and draft editor", font: Font(theme.editorFont)),
        ]
    }

    package var measures: [DesignMeasure] {
        [
            DesignMeasure(
                name: "previewLines", usage: "Preview lines each inbox row reserves",
                value: CGFloat(theme.previewLines),
                kind: .lines),
            DesignMeasure(
                name: "rowVerticalPadding", usage: "Above and below an inbox row", value: theme.rowVerticalPadding,
                kind: .spacing),
            DesignMeasure(
                name: "rowInset", usage: "Leading and trailing edge of an inbox row", value: theme.rowInset,
                kind: .spacing),
            DesignMeasure(
                name: "textColumn", usage: "Leading edge of list text", value: theme.textColumn, kind: .spacing),
            DesignMeasure(
                name: "iconColumn", usage: "Sidebar icon column", value: theme.iconColumn, kind: .width),
            DesignMeasure(
                name: "iconGap", usage: "Sidebar icon to label spacing", value: theme.iconGap, kind: .spacing),
            DesignMeasure(
                name: "toolTarget", usage: "Side of a toolbar button", value: theme.toolTarget, kind: .height),
            DesignMeasure(
                name: "categoryWidth", usage: "Widest reader category", value: theme.categoryWidth, kind: .width),
            DesignMeasure(
                name: "readerInset", usage: "Edge of the reader", value: theme.readerInset, kind: .spacing),
            DesignMeasure(
                name: "pageMargin", usage: "Extra room around light mail in dark mode", value: theme.pageMargin,
                kind: .spacing),
            DesignMeasure(
                name: "toastBottomInset", usage: "Below a toast, clear of the composer", value: theme.toastBottomInset,
                kind: .spacing),
            DesignMeasure(
                name: "toolbarHeight", usage: "Toolbar above the list and reader", value: theme.toolbarHeight,
                kind: .height),
            DesignMeasure(name: "readerWidth", usage: "Longest message line", value: theme.readerWidth, kind: .width),
            DesignMeasure(name: "composerWidth", usage: "Composer", value: theme.composerWidth, kind: .width),
            DesignMeasure(name: "toastWidth", usage: "Widest toast", value: theme.toastWidth, kind: .width),
            DesignMeasure(
                name: "messagePointSize", usage: "Base text size for HTML mail", value: theme.messagePointSize,
                kind: .textSize),
        ]
    }

    package var colors: [DesignColorRole] {
        let command = theme.colors.commandSelection
        let floating = theme.colors.floating
        let navigation = theme.colors.navigationSelection
        return RowSelection.allCases.map(inboxRole) + [
            DesignColorRole(
                name: "commandSelection", usage: "The command Return will run",
                colors: [
                    DesignColor("fill", .fill, command.fill), DesignColor("outline", .outline, command.outline),
                    DesignColor("detail", .text, command.detail),
                ]),
            DesignColorRole(
                name: "floating", usage: "Commands and toasts over mail",
                colors: [
                    DesignColor("backing", .fill, floating.backing), DesignColor("detail", .text, floating.detail),
                    DesignColor("action", .text, floating.action), DesignColor("hover", .fill, floating.hover),
                    DesignColor("pressed", .fill, floating.pressed),
                ]),
            DesignColorRole(
                name: "navigationSelection", usage: "The open mailbox or category",
                colors: [
                    DesignColor("fill", .fill, navigation.fill), DesignColor("outline", .outline, navigation.outline),
                ]),
            DesignColorRole(
                name: "problemSymbol", usage: "The symbol beside an error",
                colors: [DesignColor("symbol", .mark, theme.colors.problemSymbol)]),
            DesignColorRole(
                name: "listBackground", usage: "Behind the conversation list and reader",
                colors: [DesignColor("fill", .fill, theme.colors.listBackground)]),
            DesignColorRole(
                name: "text", usage: "Senders, subjects, titles and messages",
                colors: [DesignColor("text", .text, theme.colors.text, native: .primary)]),
            DesignColorRole(
                name: "secondaryText", usage: "Sidebar icons and quiet controls",
                colors: [DesignColor("text", .text, theme.colors.secondaryText, native: .secondary)]),
            DesignColorRole(
                name: "action", usage: "Links, toast actions and the tint of native controls",
                colors: [DesignColor("text", .text, theme.colors.action, native: .accentColor)]),
            DesignColorRole(
                name: "separator", usage: "Row dividers and the edges of toasts",
                colors: [
                    DesignColor(
                        "line", .outline, theme.colors.separator, native: Color(nsColor: .separatorColor))
                ]),
        ]
    }

    package var categories: DesignColorRole {
        DesignColorRole(
            name: "CategoryColor.label", usage: "A category’s name in the reader and command palette",
            colors: CategoryColor.allCases.map { DesignColor($0.rawValue, .text, $0.label) })
    }

    package func inboxRole(_ selection: RowSelection) -> DesignColorRole {
        let colors = theme.colors.inboxRow(selection)
        let usage =
            switch selection {
            case .ordinary: "An unselected conversation"
            case .emphasized: "The selected conversation while the list has focus"
            case .unemphasized: "The selected conversation after focus moves"
            }
        return DesignColorRole(
            name: "inboxRow(.\(selection))", usage: usage,
            colors: [
                DesignColor("fill", .fill, colors.fill), DesignColor("outline", .outline, colors.outline),
                DesignColor("text", .text, colors.text, native: .primary),
                DesignColor("detail", .text, colors.detail), DesignColor("unread", .mark, colors.unread),
            ])
    }
}

package struct DesignInboxRow: View {
    let mail: DesignMail
    let density: Density
    let selection: RowSelection
    let unread: Bool
    @Environment(\.mailTheme) private var theme

    package init(_ mail: DesignMail, density: Density, selection: RowSelection, unread: Bool) {
        self.mail = mail
        self.density = density
        self.selection = selection
        self.unread = unread
    }

    package var body: some View {
        let thread = mail.thread(unread: unread)
        InboxRow(
            thread: thread, theme: MailTheme(density: density, palette: theme.palette), selection: selection,
            focus: mail.focus(in: thread), showsCategory: mail == .categorized)
    }
}

package enum DesignCommand: CaseIterable, Identifiable {
    case replyAll, settle, travel, guide

    package var id: Self { self }

    package var title: String { command.label }

    fileprivate var command: MailCommand {
        switch self {
        case .replyAll: .replyAll
        case .settle: .settle
        case .travel: .categorize("Travel")
        case .guide: .guide
        }
    }
}

package struct DesignCommandRow: View {
    let example: DesignCommand
    let selected: Bool
    let showsReturn: Bool
    let appearance: CategoryAppearance
    let action: () -> Void

    package init(
        _ example: DesignCommand, selected: Bool, showsReturn: Bool = false, appearance: CategoryAppearance,
        action: @escaping () -> Void
    ) {
        self.example = example
        self.selected = selected
        self.showsReturn = showsReturn
        self.appearance = appearance
        self.action = action
    }

    package var body: some View {
        CommandRow(
            command: example.command, title: example.title, selected: selected, showsReturn: selected && showsReturn,
            appearance: { _ in appearance }, action: action)
    }
}

package enum DesignSection: CaseIterable, Identifiable {
    case focus, allMail, reminders, travel

    package var id: Self { self }

    package var title: String { mailbox?.displayName ?? "Travel" }

    fileprivate var mailbox: Mailbox? {
        switch self {
        case .focus: .inbox
        case .allMail: .allMail
        case .reminders: .reminders
        case .travel: nil
        }
    }
}

package struct DesignSidebarRow: View {
    let section: DesignSection
    let selected: Bool
    let appearance: CategoryAppearance
    let action: () -> Void
    @Environment(\.mailTheme) private var theme

    package init(
        _ section: DesignSection, selected: Bool, appearance: CategoryAppearance, action: @escaping () -> Void
    ) {
        self.section = section
        self.selected = selected
        self.appearance = appearance
        self.action = action
    }

    package var body: some View {
        NavigationRow(title: section.title, selected: selected, action: action) {
            if let mailbox = section.mailbox {
                Image(systemName: mailbox.symbol).accessibilityHidden(true)
                    .foregroundStyle(selected ? theme.colors.text : theme.colors.secondaryText)
            } else {
                Text(verbatim: appearance.emoji)
            }
        } detail: {
            EmptyView()
        }
    }
}

package struct DesignCategoryLabel: View {
    let name: String
    let appearance: CategoryAppearance
    let highlighted: Bool

    package init(_ name: String, appearance: CategoryAppearance, highlighted: Bool = false) {
        self.name = name
        self.appearance = appearance
        self.highlighted = highlighted
    }

    package var body: some View {
        CategoryLabel(name: name, appearance: appearance, highlighted: highlighted)
    }
}

package struct DesignCategoryPicker: View {
    @Binding var appearance: CategoryAppearance

    package init(appearance: Binding<CategoryAppearance>) {
        _appearance = appearance
    }

    package var body: some View { CategoryAppearancePicker(appearance: $appearance) }
}

package struct DesignProblem: View {
    let message: String

    package init(_ message: String) {
        self.message = message
    }

    package var body: some View { ProblemLabel(message) }
}

package struct DesignToast: View {
    let text: String
    let isError: Bool
    let actionTitle: String?
    let dismiss: () -> Void

    package init(_ text: String, isError: Bool = false, action: String? = nil, dismiss: @escaping () -> Void) {
        self.text = text
        self.isError = isError
        actionTitle = action
        self.dismiss = dismiss
    }

    package var body: some View {
        NoticeToast(notice: MailNotice(text, isError: isError), dismiss: dismiss) {
            if let actionTitle { ToastAction(title: actionTitle, action: dismiss) }
        }
    }
}

package struct DesignActions: View {
    private let inert: () -> Void
    @Environment(\.mailTheme) private var theme

    package init() {
        inert = { () }
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Button(action: inert) { Text("See matching mail").replacingStyle(with: theme.colors.action) }
                    .buttonStyle(.link)
                Button(action: inert) { Text("Ask Again").replacingStyle(with: theme.colors.secondaryText) }
                    .buttonStyle(.borderless)
            }
            HStack(spacing: 16) {
                Button("Send", systemImage: "paperplane", action: inert).buttonStyle(.borderedProminent)
                Toggle("Sort new mail", isOn: .constant(true)).toggleStyle(.switch)
            }
        }
        .lineLimit(1)
    }
}
