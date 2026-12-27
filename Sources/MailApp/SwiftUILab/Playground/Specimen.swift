import MailApp
import SwiftUI

struct Specimen<Content: View>: View {
    let title: String
    let detail: String
    let increasedContrast: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(title: title, detail: detail)
            AppearancePair(increasedContrast: increasedContrast) { content }
        }
    }
}

struct SpecimenHeader: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func paneSecondary() -> some View { modifier(PaneSecondary()) }
}

private struct PaneSecondary: ViewModifier {
    @Environment(\.designPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(style)
    }

    private var style: AnyShapeStyle {
        guard let color = palette?.table[.secondaryText, PaletteVariant(scheme, contrast)] else {
            return AnyShapeStyle(.secondary)
        }
        return AnyShapeStyle(color.base.swatch.opacity(color.opacity))
    }
}
