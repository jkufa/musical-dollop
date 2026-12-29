import SwiftUI

struct ToolbarIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolbarIcon(label: configuration.label, feedback: ToolFeedback(pressed: configuration.isPressed))
    }
}

struct TextButtonStyle: ButtonStyle {
    @Environment(\.mailTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.isPressed ? .primary : .secondary)
            .frame(minHeight: theme.toolTarget)
            .padding(.horizontal, 6)
            .contentShape(.rect)
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: 2))
            .padding(.horizontal, -6)
    }
}

struct ToolFeedback: ViewModifier {
    let pressed: Bool
    let outset: CGFloat
    @State private var hovering: Bool
    @Environment(\.isEnabled) private var enabled

    init(pressed: Bool, outset: CGFloat = 0, hovering: Bool = false) {
        self.pressed = pressed
        self.outset = outset
        _hovering = State(initialValue: hovering)
    }

    private var fill: AnyShapeStyle {
        guard enabled, pressed || hovering else { return AnyShapeStyle(.clear) }
        return pressed ? AnyShapeStyle(.tertiary.opacity(0.65)) : AnyShapeStyle(.quaternary)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6).inset(by: -outset)
        content
            .background { shape.fill(fill) }
            .contentShape(.focusEffect, shape)
            .onHover { hovering = $0 }
    }
}

struct ToolbarIcon<Content: View>: View {
    let label: Content
    let feedback: ToolFeedback
    @Environment(\.isEnabled) private var enabled
    @Environment(\.mailTheme) private var theme

    var body: some View {
        label
            .labelStyle(.iconOnly)
            .foregroundStyle(enabled ? AnyShapeStyle(theme.colors.secondaryText) : AnyShapeStyle(.tertiary))
            .frame(width: theme.toolTarget, height: theme.toolTarget)
            .contentShape(.rect(cornerRadius: 6))
            .modifier(feedback)
    }
}

struct ToolButton: View {
    let command: MailCommand
    let workspace: Workspace
    let symbol: String
    private let help: String?

    init(_ command: MailCommand, workspace: Workspace, symbol: String? = nil, help: String? = nil) {
        self.command = command
        self.workspace = workspace
        self.symbol = symbol ?? command.symbol
        self.help = help
    }

    var body: some View {
        let name = workspace.title(for: command)
        Button(name, systemImage: symbol) { workspace.run(command) }
            .buttonStyle(ToolbarIconStyle())
            .accessibilityRemoveTraits(.isSelected)
            .disabled(!workspace.enabled(command))
            .help(help ?? "\(name) (\(command.shortcut))")
    }
}
