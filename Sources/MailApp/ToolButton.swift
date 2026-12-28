import MailCore
import SwiftUI

struct ToolbarIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverIcon(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct HoverIcon<Content: View>: View {
    let label: Content
    let pressed: Bool
    @State private var hovering = false

    var body: some View {
        ToolbarIcon(label: label, pressed: pressed, hovering: hovering).onHover { hovering = $0 }
    }
}

struct ToolbarIcon<Content: View>: View {
    let label: Content
    let pressed: Bool
    let hovering: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.mailTheme) private var theme

    private var fill: AnyShapeStyle {
        guard enabled, pressed || hovering else { return AnyShapeStyle(.clear) }
        return pressed ? AnyShapeStyle(.tertiary.opacity(0.65)) : AnyShapeStyle(.quaternary)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        label
            .labelStyle(.iconOnly)
            .foregroundStyle(enabled ? AnyShapeStyle(theme.colors.secondaryText) : AnyShapeStyle(.tertiary))
            .frame(width: theme.toolTarget, height: theme.toolTarget)
            .background { shape.fill(fill) }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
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
        Button(name, systemImage: symbol) { workspace.run(command) }
            .buttonStyle(ToolbarIconStyle())
            .accessibilityRemoveTraits(.isSelected)
            .disabled(!workspace.enabled(command))
            .help("\(name) (\(command.shortcut))")
    }
}
