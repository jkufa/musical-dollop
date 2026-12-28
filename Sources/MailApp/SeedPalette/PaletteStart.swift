import SwiftUI

nonisolated struct PaletteStart {
    struct Value {
        let color: OKLCH
        let opacity: Double

        init(_ color: OKLCH, opacity: Double = 1) {
            self.color = color
            self.opacity = opacity
        }
    }

    private let seed: OKLCH
    private let system: [PaletteToken: PaletteColor]
    private let dark: Bool
    private let increased: Bool

    init(seed: OKLCH, system: [PaletteToken: PaletteColor], variant: PaletteVariant) {
        self.seed = seed
        self.system = system
        dark = variant.scheme == .dark
        increased = variant.contrast == .increased
    }

    func value(for token: PaletteToken) -> Value? {
        switch token {
        case .list, .window, .inactiveFill: Value(tinted(token, on: []))
        case .text, .detail, .secondaryText: Value(tinted(token, on: [.list]))
        case .inactiveOutline: Value(tinted(token, on: [.list, .inactiveFill]))
        case .separator: Value(tinted(.text, on: [.list]), opacity: system[token]?.opacity ?? 0)
        case .action, .cue, .navigationOutline:
            Value(seed, opacity: token == .navigationOutline && !increased ? 0 : 1)
        case .selectedRow, .selectedRowText, .selectedRowDetail: selectedRow(token)
        case .selectionFill:
            Value(wash(lightest: 0.82, darkest: 0.55, chromaScale: 1.6), opacity: increased ? 0.26 : 0.18)
        case .navigationFill: Value(wash(lightest: 0.62, darkest: 0.78, chromaScale: 0.7), opacity: 0.14)
        case .problem: system[token].map { Value(OKLCH($0.base)) }
        case .material, .category, .link, .toastAction: nil
        }
    }

    private func selectedRow(_ token: PaletteToken) -> Value {
        let selection = SolidSelection(accent: seed.srgb, dark: dark, increased: increased)
        return Value(
            OKLCH(token == .selectedRow ? selection.fill : selection.ink),
            opacity: token == .selectedRowDetail ? SolidSelection.detailOpacity(increased: increased) : 1)
    }

    private func wash(lightest: Double, darkest: Double, chromaScale: Double) -> OKLCH {
        OKLCH(
            lightness: dark ? max(seed.lightness, darkest) : min(seed.lightness, lightest),
            chroma: seed.chroma * chromaScale, hue: seed.hue)
    }

    private func tinted(_ token: PaletteToken, on surfaces: [PaletteToken]) -> OKLCH {
        let drawn = (surfaces + [token]).compactMap { system[$0] }
            .reduce(SRGB(gray: 0)) { $1.composited(over: $0) }
        return OKLCH(
            lightness: min(OKLCH(drawn).lightness, Self.lightestNeutral),
            chroma: min(seed.chroma * Self.neutralChromaScale, Self.largestNeutralChroma), hue: seed.hue)
    }

    private static let lightestNeutral = 0.985
    private static let neutralChromaScale = 0.15
    private static let largestNeutralChroma = 0.01
}
