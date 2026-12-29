import SwiftUI

struct TextActionStyle: PrimitiveButtonStyle {
    private static let focusRingRoom: CGFloat = 4
    @Environment(\.mailTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .padding(.horizontal, Self.focusRingRoom)
                .frame(minHeight: theme.toolTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, -Self.focusRingRoom)
    }
}

extension PrimitiveButtonStyle where Self == TextActionStyle {
    static var textAction: Self { Self() }
}
