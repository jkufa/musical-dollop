import SwiftUI

nonisolated struct PaletteRecipe: Sendable {
    private struct Step {
        let token: PaletteToken
        let pairs: [ContrastPair]
    }

    private let steps: [Step]

    init(neutrals: NeutralStyle, pairs: [ContrastPair]) {
        let order = Self.order(for: neutrals)
        let constraints = pairs.map(\.sharingActionTint)
        steps = order.enumerated().map { index, token in
            let pending = Set(order[(index + 1)...])
            return Step(
                token: token,
                pairs: constraints.filter { $0.tokens.contains(token) && pending.isDisjoint(with: $0.tokens) })
        }
    }

    static func standard(for neutrals: NeutralStyle) -> Self { neutrals == .native ? native : tinted }

    static func order(for neutrals: NeutralStyle) -> [PaletteToken] {
        neutrals == .native ? accents : surfaces + ink + accents
    }

    func colors(seed: OKLCH, system: PaletteTable, in variant: PaletteVariant) -> [PaletteToken: PaletteColor] {
        let original = Dictionary(uniqueKeysWithValues: PaletteToken.all.map { ($0, system[$0, variant]) })
        let start = PaletteStart(seed: seed, system: original, variant: variant)
        var fitted = steps.reduce(into: original) { colors, step in
            guard let value = start.value(for: step.token) else { return }
            colors[step.token] = Self.fit(value, step, among: colors, contrast: variant.contrast)
        }
        fitted[.link] = fitted[.action]
        fitted[.toastAction] = fitted[.action]
        return fitted
    }

    private static func fit(
        _ start: PaletteStart.Value, _ step: Step, among colors: [PaletteToken: PaletteColor],
        contrast: ColorSchemeContrast
    ) -> PaletteColor {
        let checks = step.pairs.filter { $0.isRequired(in: contrast) }.map { pair in
            (use: pair.use, ratio: pair.ratio(varying: step.token) { colors[$0] ?? .clear })
        }
        func candidate(_ lightness: Double) -> PaletteColor {
            PaletteColor(start.color.with(lightness: lightness).srgb, opacity: start.opacity)
        }
        func score(_ target: @escaping (ContrastPair.Use) -> Double) -> (Double) -> Double {
            { lightness in
                let color = candidate(lightness)
                return checks.reduce(.infinity) { min($0, $1.ratio(color) / (target($1.use) * margin)) }
            }
        }
        let goals = contrast == .increased ? [score(\.enhanced), score(\.minimum)] : [score(\.minimum)]
        return candidate(LightnessFit.lightness(nearest: start.color.lightness, meeting: goals))
    }

    private static let margin = 1.02
    private static let surfaces: [PaletteToken] = [.list, .window, .inactiveFill]
    private static let ink: [PaletteToken] = [.text, .detail, .secondaryText, .inactiveOutline, .separator]
    private static let accents: [PaletteToken] = [
        .selectedRow, .selectedRowText, .selectedRowDetail, .selectionFill, .navigationFill, .cue, .action,
        .navigationOutline, .problem,
    ]
    private static let native = Self(neutrals: .native, pairs: ContrastPair.all)
    private static let tinted = Self(neutrals: .tinted, pairs: ContrastPair.all)
}
