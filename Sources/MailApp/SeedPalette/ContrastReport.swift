package nonisolated enum ContrastLevel: Sendable {
    case fails, passes, doubleA, tripleA
}

package nonisolated struct ContrastResult: Identifiable, Equatable, Sendable {
    package let pair: ContrastPair
    package let variant: PaletteVariant
    package let foreground: SRGB
    package let background: SRGB
    package let ratio: Double
    package let isSystem: Bool
    package let isEstimate: Bool

    package var id: String { "\(pair.id)-\(variant.scheme)-\(variant.contrast)" }

    package var level: ContrastLevel {
        switch pair.use {
        case .cue: ratio >= pair.use.minimum ? .passes : .fails
        case .text: ratio >= pair.use.enhanced ? .tripleA : ratio >= pair.use.minimum ? .doubleA : .fails
        }
    }

    package var ratioText: String {
        let nearest = Int((ratio * 100).rounded())
        let hundredths = Double(nearest) / 100 > ratio ? nearest - 1 : nearest
        let fraction = hundredths % 100
        return "\(hundredths / 100).\(fraction < 10 ? "0" : "")\(fraction):1"
    }
}

package nonisolated struct ContrastReport: Equatable, Sendable {
    package let results: [ContrastResult]

    package init(palette: SeedPalette) {
        self.init(palette.table, generated: palette.neutrals.generatedTokens)
    }

    package init(system: PaletteTable) {
        self.init(system, generated: [])
    }

    init(_ table: PaletteTable, generated: Set<PaletteToken>, pairs: [ContrastPair] = ContrastPair.all) {
        results = PaletteVariant.all.flatMap { variant in
            pairs.filter { $0.contrasts.contains(variant.contrast) }.map { pair in
                let colors = pair.colors { table[$0, variant] }
                return ContrastResult(
                    pair: pair, variant: variant, foreground: colors.foreground, background: colors.background,
                    ratio: colors.foreground.contrast(with: colors.background),
                    isSystem: generated.isDisjoint(with: pair.tokens),
                    isEstimate: pair.tokens.contains(.material)
                        || (variant.contrast == .increased && pair.foreground == .separator)
                        || (pair.tokens.contains(.navigationFill) && !generated.contains(.navigationFill)))
            }
        }
    }

    package func results(_ variant: PaletteVariant) -> [ContrastResult] {
        results.filter { $0.variant == variant }
    }

    package var failures: [ContrastResult] {
        results.filter { $0.level == .fails && $0.pair.advisory == nil }
    }
}
