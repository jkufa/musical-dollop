import SwiftUI

struct CompactButtonStyle<Appearance: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let appearance: Appearance
    let focusRingRoom: CGFloat
    @Environment(\.mailTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .padding(.horizontal, focusRingRoom)
                .padding(.vertical, focusRingRoom / 2)
        }
        .buttonStyle(appearance)
        .frame(minHeight: theme.toolTarget)
        .background {
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: configuration.trigger)
        }
        .contentShape(.accessibility, .rect)
        .padding(.horizontal, -focusRingRoom)
    }
}

extension PrimitiveButtonStyle where Self == CompactButtonStyle<DefaultButtonStyle> {
    static var compact: Self { Self(appearance: .automatic, focusRingRoom: 0) }
}

extension PrimitiveButtonStyle where Self == CompactButtonStyle<BorderlessButtonStyle> {
    static var compactBorderless: Self { Self(appearance: .borderless, focusRingRoom: 4) }
}
