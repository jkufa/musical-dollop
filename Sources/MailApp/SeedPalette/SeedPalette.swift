package nonisolated enum NeutralStyle: String, CaseIterable, Sendable {
    case native = "Native"
    case tinted = "Tinted"

    var generatedTokens: Set<PaletteToken> { Set(PaletteRecipe.order(for: self) + [.link, .toastAction]) }
}

package nonisolated struct SeedPalette: Equatable, Sendable {
    package let seed: SRGB
    package let neutrals: NeutralStyle
    package let table: PaletteTable
    private let system: PaletteTable

    package init(seed: SRGB, neutrals: NeutralStyle, system: PaletteTable) {
        self.init(seed: seed, neutrals: neutrals, system: system, recipe: .standard(for: neutrals))
    }

    init(seed: SRGB, neutrals: NeutralStyle, system: PaletteTable, recipe: PaletteRecipe) {
        self.seed = seed
        self.neutrals = neutrals
        self.system = system
        let color = OKLCH(seed)
        let variants = PaletteVariant.all.map { ($0, recipe.colors(seed: color, system: system, in: $0)) }
        table = PaletteTable(Dictionary(uniqueKeysWithValues: variants))
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.seed == rhs.seed && lhs.neutrals == rhs.neutrals && lhs.system == rhs.system
    }
}
