import SwiftUI

package nonisolated enum ContrastExample: String, CaseIterable, Sendable {
    case conversations, secondaryText, commands, sidebar, categoryLabel, problem, actions, toasts
}

package nonisolated struct ContrastPair: Identifiable, Hashable, Sendable {
    package enum Use: Sendable {
        case text, cue

        package var minimum: Double { self == .text ? 4.5 : 3 }

        var enhanced: Double { self == .text ? 7 : 4.5 }
    }

    package enum Section: String, CaseIterable, Sendable {
        case inbox = "Inbox"
        case commands = "Commands"
        case sidebar = "Sidebar"
        case feedback = "Actions & feedback"
        case categories = "Categories"
    }

    package let id: String
    package let section: Section
    package let title: String
    package let use: Use
    package private(set) var foreground: PaletteToken
    package let background: [PaletteToken]
    package let example: ContrastExample
    package let advisory: String?
    package let contrasts: [ColorSchemeContrast]
    let paintedOn: [PaletteToken]

    init(
        _ section: Section, _ id: String, _ title: String, _ use: Use, _ foreground: PaletteToken,
        on background: [PaletteToken], paintedOn: [PaletteToken]? = nil, _ example: ContrastExample,
        advisory: String? = nil, contrasts: [ColorSchemeContrast] = [.standard, .increased]
    ) {
        self.id = id
        self.section = section
        self.title = title
        self.use = use
        self.foreground = foreground
        self.background = background
        self.example = example
        self.advisory = advisory
        self.contrasts = contrasts
        self.paintedOn = paintedOn ?? background
    }

    package static let all = inbox + commands + sidebar + feedback + categories

    private static let selectedRow: [PaletteToken] = [.list, .selectionFill]
    private static let inactiveRow: [PaletteToken] = [.list, .inactiveFill]
    private static let selectedCommand: [PaletteToken] = [.material, .selectionFill]

    private static let quietSelection =
        "A soft ring marks the row too, and the reader shows the open conversation. "
        + "Increase Contrast and Differentiate Without Color swap the ring for an outline."

    private static let inbox: [Self] = [
        Self(.inbox, "sender", "Sender and subject", .text, .text, on: [.list], .conversations),
        Self(
            .inbox, "sender-selected", "Sender and subject on a selected row", .text, .text, on: selectedRow,
            .conversations),
        Self(
            .inbox, "sender-inactive", "Sender and subject after focus moves", .text, .text, on: inactiveRow,
            .conversations),
        Self(.inbox, "detail", "Preview and time", .text, .detail, on: [.list], .conversations),
        Self(
            .inbox, "detail-selected", "Preview and time on a selected row", .text, .detail, on: selectedRow,
            .conversations),
        Self(
            .inbox, "detail-inactive", "Preview and time after focus moves", .text, .detail, on: inactiveRow,
            .conversations),
        Self(.inbox, "secondary", "Secondary text", .text, .secondaryText, on: [.list], .secondaryText),
        Self(.inbox, "unread", "Unread dot", .cue, .cue, on: [.list], .conversations),
        Self(.inbox, "unread-selected", "Unread dot on a selected row", .cue, .cue, on: selectedRow, .conversations),
        Self(.inbox, "unread-inactive", "Unread dot after focus moves", .cue, .cue, on: inactiveRow, .conversations),
        Self(
            .inbox, "selected-fill", "Selected row fill against the list", .cue, .selectionFill, on: [.list],
            .conversations, advisory: quietSelection, contrasts: [.standard]),
        Self(
            .inbox, "inactive-fill", "Row fill against the list after focus moves", .cue, .inactiveFill, on: [.list],
            .conversations, advisory: quietSelection, contrasts: [.standard]),
        Self(
            .inbox, "outline-inside", "Selected row outline against its fill", .cue, .cue, on: selectedRow,
            .conversations),
        Self(
            .inbox, "outline-outside", "Selected row outline against the list", .cue, .cue, on: [.list],
            paintedOn: selectedRow, .conversations),
        Self(
            .inbox, "inactive-outline-inside", "Outline against its fill after focus moves", .cue, .inactiveOutline,
            on: inactiveRow, .conversations),
        Self(
            .inbox, "inactive-outline-outside", "Outline against the list after focus moves", .cue, .inactiveOutline,
            on: [.list], paintedOn: inactiveRow, .conversations),
        Self(
            .inbox, "divider", "Divider between rows", .cue, .separator, on: [.list], .conversations,
            advisory: "Dividers are decoration. Spacing and bold senders also separate conversations."),
    ]

    private static let commands: [Self] = [
        Self(.commands, "command", "Command name", .text, .text, on: [.material], .commands),
        Self(.commands, "command-selected", "Selected command name", .text, .text, on: selectedCommand, .commands),
        Self(.commands, "shortcut", "Command shortcut", .text, .secondaryText, on: [.material], .commands),
        Self(
            .commands, "shortcut-selected", "Shortcut on the selected command", .text, .detail, on: selectedCommand,
            .commands),
        Self(
            .commands, "command-outline-inside", "Selected command outline against its fill", .cue, .cue,
            on: selectedCommand, .commands),
        Self(
            .commands, "command-outline-outside", "Selected command outline against the menu", .cue, .cue,
            on: [.material], paintedOn: selectedCommand, .commands),
    ]

    private static let sidebar: [Self] = [
        (surface: PaletteToken.material, id: "", place: "the sidebar", suffix: ""),
        (surface: .list, id: "-plain", place: "a plain background", suffix: " on a plain background"),
    ].flatMap { surface, id, place, suffix in
        let selected: [PaletteToken] = [surface, .navigationFill]
        return [
            Self(.sidebar, "mailbox" + id, "Open mailbox name" + suffix, .text, .text, on: selected, .sidebar),
            Self(
                .sidebar, "mailbox-fill" + id, "Open mailbox fill against \(place)", .cue, .navigationFill,
                on: [surface], .sidebar,
                advisory: "macOS keeps this highlight quiet. The inbox title also names the open mailbox, "
                    + "and Increase Contrast adds an outline.",
                contrasts: [.standard]),
            Self(
                .sidebar, "mailbox-outline-inside" + id, "Open mailbox outline against its fill" + suffix, .cue,
                .navigationOutline, on: selected, .sidebar, contrasts: [.increased]),
            Self(
                .sidebar, "mailbox-outline-outside" + id, "Open mailbox outline against \(place)", .cue,
                .navigationOutline, on: [surface], paintedOn: selected, .sidebar, contrasts: [.increased]),
        ]
    }

    private static let feedback: [Self] = [
        Self(.feedback, "link", "Link", .text, .link, on: [.list], .actions),
        Self(.feedback, "link-window", "Link in a window", .text, .link, on: [.window], .actions),
        Self(.feedback, "link-toast", "Action in a toast", .text, .action, on: [.material], .toasts),
        Self(.feedback, "text-window", "Text in a window", .text, .text, on: [.window], .problem),
        Self(
            .feedback, "text-window-secondary", "Secondary text in a window", .text, .secondaryText, on: [.window],
            .problem),
        Self(.feedback, "problem", "Problem symbol", .cue, .problem, on: [.list], .problem),
        Self(.feedback, "problem-window", "Problem symbol in a window", .cue, .problem, on: [.window], .problem),
        Self(.feedback, "problem-toast", "Problem symbol in a toast", .cue, .problem, on: [.material], .toasts),
    ]

    private static let categories: [Self] = CategoryColor.allCases.flatMap { color in
        let name = color.rawValue.capitalized
        return [
            Self(
                .categories, "category-\(color.rawValue)", "\(name) label in the reader", .text, .category(color),
                on: [.list], .categoryLabel),
            Self(
                .categories, "category-\(color.rawValue)-menu", "\(name) label in commands", .text, .category(color),
                on: [.material], .commands),
        ]
    }
}

extension ContrastPair {
    nonisolated var sharingActionTint: Self {
        var pair = self
        if foreground == .link { pair.foreground = .action }
        return pair
    }

    nonisolated var tokens: [PaletteToken] { [foreground] + background + paintedOn }

    package nonisolated var rowSelection: RowSelection {
        if tokens.contains(.selectionFill) { return .emphasized }
        return tokens.contains(.inactiveFill) ? .unemphasized : .ordinary
    }

    package nonisolated var showsRowOutline: Bool {
        example == .conversations && id.contains("outline")
    }

    package nonisolated var isSelected: Bool {
        !Set(tokens).isDisjoint(with: [.selectionFill, .navigationFill])
    }

    package nonisolated var category: CategoryColor? {
        guard case .category(let color) = foreground else { return nil }
        return color
    }

    nonisolated func isRequired(in contrast: ColorSchemeContrast) -> Bool {
        advisory == nil && contrasts.contains(contrast)
    }

    nonisolated func colors(in color: (PaletteToken) -> PaletteColor) -> (foreground: SRGB, background: SRGB) {
        let backdrop = Self.composite(background, in: color)
        let surface = paintedOn == background ? backdrop : Self.composite(paintedOn, in: color)
        return (color(foreground).composited(over: surface), backdrop)
    }

    nonisolated func ratio(
        varying token: PaletteToken, in color: @escaping (PaletteToken) -> PaletteColor
    ) -> (PaletteColor) -> Double {
        guard foreground == token, !(background + paintedOn).contains(token) else {
            return { candidate in
                let sample = colors { $0 == token ? candidate : color($0) }
                return sample.foreground.contrast(with: sample.background)
            }
        }
        let surface = Self.composite(paintedOn, in: color)
        let luminance = Self.composite(background, in: color).luminance
        return { $0.composited(over: surface).contrast(withLuminance: luminance) }
    }

    private nonisolated static func composite(
        _ layers: [PaletteToken], in color: (PaletteToken) -> PaletteColor
    ) -> SRGB {
        layers.reduce(SRGB(gray: 0)) { color($1).composited(over: $0) }
    }
}
