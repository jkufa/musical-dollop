import SwiftUI

struct SelectionHighlight: View {
    let selection: RowSelection
    let colors: InboxRowColors
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        let outline = Self.outlineWidth(
            selection, contrast: contrast, differentiateWithoutColor: differentiateWithoutColor)
        RoundedRectangle(cornerRadius: 8)
            .fill(colors.fill)
            .strokeBorder(outline == nil ? .clear : colors.outline, lineWidth: outline ?? 0)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
    }

    static func outlineWidth(
        _ selection: RowSelection, contrast: ColorSchemeContrast, differentiateWithoutColor: Bool
    ) -> CGFloat? {
        if differentiateWithoutColor { return selection == .emphasized ? 2 : 1 }
        return contrast == .increased ? 1 : nil
    }
}
