import SwiftUI

package nonisolated enum PaletteToken: Hashable, Sendable {
    case list, window, material
    case text, secondaryText, detail
    case action, link, cue, selectionFill
    case selectedRow, selectedRowText, selectedRowDetail
    case inactiveFill, inactiveOutline
    case navigationFill, navigationOutline
    case separator, problem
    case category(CategoryColor)

    static let all: [Self] =
        [
            .list, .window, .material, .text, .secondaryText, .detail, .action, .link, .cue, .selectionFill,
            .selectedRow, .selectedRowText, .selectedRowDetail, .inactiveFill, .inactiveOutline, .navigationFill,
            .navigationOutline, .separator, .problem,
        ] + CategoryColor.allCases.map(Self.category)
}

package nonisolated struct PaletteVariant: Hashable, Sendable {
    package let scheme: ColorScheme
    package let contrast: ColorSchemeContrast

    package init(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) {
        self.scheme = scheme
        self.contrast = contrast
    }

    package static let all = [ColorScheme.light, .dark].flatMap { scheme in
        [ColorSchemeContrast.standard, .increased].map { Self(scheme, $0) }
    }
}

package nonisolated struct PaletteTable: Hashable, Sendable {
    private let values: [PaletteVariant: [PaletteToken: PaletteColor]]

    init(_ values: [PaletteVariant: [PaletteToken: PaletteColor]]) {
        self.values = values
    }

    package subscript(token: PaletteToken, variant: PaletteVariant) -> PaletteColor {
        values[variant]?[token] ?? .clear
    }

    @MainActor package static func system() -> PaletteTable {
        PaletteTable(Dictionary(uniqueKeysWithValues: PaletteVariant.all.map { ($0, SystemColors.resolved(for: $0)) }))
    }
}

private enum SystemColors {
    static func resolved(for variant: PaletteVariant) -> [PaletteToken: PaletteColor] {
        var environment = EnvironmentValues()
        environment.colorScheme = variant.scheme
        environment._colorSchemeContrast = variant.contrast
        return styles.mapValues { style in
            let color = style.color(for: variant.contrast).resolve(in: environment)
            let base = SRGB(red: Double(color.red), green: Double(color.green), blue: Double(color.blue))
            return PaletteColor(base.quantized, opacity: Double(color.opacity))
        }.merging(estimates(for: variant)) { $1 }
    }

    private static func estimates(for variant: PaletteVariant) -> [PaletteToken: PaletteColor] {
        let dark = variant.scheme == .dark
        guard variant.contrast == .increased else {
            return [.material: PaletteColor(SRGB(gray: dark ? 36 : 241))]
        }
        let stroke = PaletteColor(SRGB(gray: dark ? 255 : 0), opacity: dark ? 0.30 : 0.35)
        return [.material: PaletteColor(SRGB(gray: dark ? 20 : 230)), .navigationFill: stroke, .separator: stroke]
    }

    private static var styles: [PaletteToken: ContrastStyle] {
        let colors = MailColors(accent: Color(nsColor: .controlAccentColor))
        let selected = colors.inboxRow(.emphasized)
        let inactive = colors.inboxRow(.unemphasized)
        let command = colors.commandSelection
        let roles: [PaletteToken: ContrastStyle] = [
            .list: style(Color(nsColor: .controlBackgroundColor)),
            .window: style(Color(nsColor: .windowBackgroundColor)),
            .text: style(.primary), .secondaryText: style(.secondary), .detail: command.detail,
            .action: style(colors.accent), .link: style(Color(nsColor: .linkColor)),
            .cue: command.outline, .selectionFill: command.fill,
            .selectedRow: selected.fill, .selectedRowText: selected.unread, .selectedRowDetail: selected.detail,
            .inactiveFill: inactive.fill, .inactiveOutline: inactive.outline,
            .navigationFill: style(Color(nsColor: .quaternaryLabelColor)),
            .navigationOutline: colors.navigationSelection.outline,
            .separator: style(Color(nsColor: .separatorColor)), .problem: style(colors.problemSymbol),
        ]
        let categories = CategoryColor.allCases.map { (PaletteToken.category($0), $0.label) }
        return roles.merging(categories) { $1 }
    }

    private static func style(_ color: Color) -> ContrastStyle { ContrastStyle(color) }

    private static func style(_ style: ContrastStyle) -> ContrastStyle { style }
}
