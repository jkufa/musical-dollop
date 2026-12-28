import SwiftUI

package nonisolated enum PaletteToken: Hashable, Sendable {
    case list, window, material
    case text, secondaryText, detail
    case action, link, toastAction, cue, selectionFill
    case selectedRow, selectedRowText, selectedRowDetail
    case inactiveFill, inactiveOutline
    case navigationFill, navigationOutline
    case separator, problem
    case category(CategoryColor)

    static let all: [Self] =
        [
            .list, .window, .material, .text, .secondaryText, .detail, .action, .link, .toastAction, .cue,
            .selectionFill, .selectedRow, .selectedRowText, .selectedRowDetail, .inactiveFill, .inactiveOutline,
            .navigationFill, .navigationOutline, .separator, .problem,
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
        system(reducesTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }

    @MainActor static func system(reducesTransparency: Bool) -> PaletteTable {
        let material = reducesTransparency ? MaterialEstimate.opaque : .translucent
        let colors = SystemColors()
        let variants = PaletteVariant.all.map { ($0, colors.resolved(for: $0, material: material)) }
        return PaletteTable(Dictionary(uniqueKeysWithValues: variants))
    }
}

private nonisolated struct MaterialEstimate: Sendable {
    private let grays: [PaletteVariant: UInt8]

    private init(light: UInt8, dark: UInt8, increasedLight: UInt8, increasedDark: UInt8) {
        grays = [
            PaletteVariant(.light, .standard): light, PaletteVariant(.dark, .standard): dark,
            PaletteVariant(.light, .increased): increasedLight, PaletteVariant(.dark, .increased): increasedDark,
        ]
    }

    static let translucent = Self(light: 241, dark: 36, increasedLight: 230, increasedDark: 20)
    static let opaque = Self(light: 234, dark: 44, increasedLight: 230, increasedDark: 20)

    func color(for variant: PaletteVariant) -> PaletteColor {
        grays[variant].map { PaletteColor(SRGB(gray: $0)) } ?? .clear
    }
}

private struct SystemColors {
    private let native: EnvironmentValues

    init() {
        var environment = EnvironmentValues()
        let swatch = NSHostingView(rootView: AccentSwatch { environment = $0 })
        _ = swatch.fittingSize
        native = environment
    }

    private struct AccentSwatch: View {
        @Environment(\.self) private var environment
        let measure: (EnvironmentValues) -> Void

        var body: some View {
            measure(environment)
            return Color.accentColor.frame(width: 1, height: 1)
        }
    }

    func resolved(
        for variant: PaletteVariant, material: MaterialEstimate
    ) -> [PaletteToken: PaletteColor] {
        var environment = native
        environment.colorScheme = variant.scheme
        environment._colorSchemeContrast = variant.contrast
        return Self.styles.mapValues { style in
            let color = style.color(for: variant.contrast).resolve(in: environment)
            let base = SRGB(red: Double(color.red), green: Double(color.green), blue: Double(color.blue))
            return PaletteColor(base.quantized, opacity: Double(color.opacity))
        }.merging(Self.estimates(for: variant, material: material)) { $1 }
    }

    private static func estimates(
        for variant: PaletteVariant, material: MaterialEstimate
    ) -> [PaletteToken: PaletteColor] {
        let surface = material.color(for: variant)
        guard variant.contrast == .increased else { return [.material: surface] }
        let dark = variant.scheme == .dark
        let stroke = PaletteColor(SRGB(gray: dark ? 255 : 0), opacity: dark ? 0.30 : 0.35)
        return [.material: surface, .navigationFill: stroke, .separator: stroke]
    }

    private static var styles: [PaletteToken: ContrastStyle] {
        let colors = MailColors()
        let selected = colors.inboxRow(.emphasized)
        let inactive = colors.inboxRow(.unemphasized)
        let command = colors.commandSelection
        let roles: [PaletteToken: ContrastStyle] = [
            .list: style(Color(nsColor: .controlBackgroundColor)),
            .window: style(Color(nsColor: .windowBackgroundColor)),
            .text: style(.primary), .secondaryText: style(.secondary), .detail: command.detail,
            .action: style(colors.accent), .link: style(Color(nsColor: .linkColor)),
            .toastAction: colors.floating.action, .cue: command.outline, .selectionFill: command.fill,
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
