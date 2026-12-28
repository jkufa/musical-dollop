import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct SeedPaletteTests {
    private static let system = PaletteTable.system()
    nonisolated private static let examples = [
        "#808D76", "#000000", "#FFFFFF", "#808080", "#FFE600", "#39FF14", "#FF00FF", "#0000FF", "#FF0000", "#FFF0D9",
    ]

    private static func palette(_ hex: String, _ neutrals: NeutralStyle) throws -> SeedPalette {
        SeedPalette(seed: try SRGB(hex: hex), neutrals: neutrals, system: system)
    }

    private static func expectGeneratedPairsPass(_ palette: SeedPalette) {
        for result in ContrastReport(palette: palette).results where !result.isSystem && result.pair.advisory == nil {
            let context: Comment = "\(palette.seed.hex), \(palette.neutrals), \(result.id): \(result.ratioText)"
            #expect(result.level != .fails, context)
            if result.variant.contrast == .increased {
                #expect(result.ratio >= result.pair.use.enhanced, context)
            }
        }
    }

    @Test(arguments: examples, NeutralStyle.allCases)
    func examplesMeetEveryGeneratedPair(_ hex: String, _ neutrals: NeutralStyle) throws {
        Self.expectGeneratedPairsPass(try Self.palette(hex, neutrals))
    }

    @Test(arguments: NeutralStyle.allCases, [MaterialEstimate.macOS15, .macOS26])
    func aGridOfSeedsMeetsEveryGeneratedPair(_ neutrals: NeutralStyle, material: MaterialEstimate) async {
        let system = PaletteTable.system(material: material)
        let steps = stride(from: UInt8.min, through: 255, by: 51)
        let seeds = steps.flatMap { red in
            steps.flatMap { green in steps.map { SRGB(red: red, green: green, blue: $0) } }
        }
        #expect(seeds.count >= 200)
        for seed in seeds {
            await Task.yield()
            Self.expectGeneratedPairsPass(SeedPalette(seed: seed, neutrals: neutrals, system: system))
        }
    }

    @Test(arguments: ["#000000", "#FFFFFF", "#808080", "#333333", "#C8C8C8"])
    func graysStayGray(_ hex: String) throws {
        let palette = try Self.palette(hex, .tinted)
        for token in NeutralStyle.tinted.generatedTokens where token != .problem {
            for variant in PaletteVariant.all {
                let color = palette.table[token, variant].base
                #expect(color.red == color.green && color.green == color.blue, "\(token) \(variant)")
            }
        }
    }

    @Test(arguments: examples, NeutralStyle.allCases)
    func generatedColorsAreEightBitAndRepeatable(_ hex: String, _ neutrals: NeutralStyle) throws {
        let palette = try Self.palette(hex, neutrals)
        #expect(try Self.palette(hex, neutrals).table == palette.table)
        for token in neutrals.generatedTokens {
            for variant in PaletteVariant.all {
                let color = palette.table[token, variant].base
                #expect(try SRGB(hex: color.hex) == color)
            }
        }
    }

    @Test(arguments: examples, NeutralStyle.allCases)
    func everythingElseComesFromTheSystem(_ hex: String, _ neutrals: NeutralStyle) throws {
        let palette = try Self.palette(hex, neutrals)
        for token in PaletteToken.all where !neutrals.generatedTokens.contains(token) {
            for variant in PaletteVariant.all {
                #expect(palette.table[token, variant] == Self.system[token, variant])
            }
        }
    }

    @Test(arguments: PaletteVariant.all, NeutralStyle.allCases)
    func variantsDependOnlyOnTheirOwnSystemColors(_ variant: PaletteVariant, _ neutrals: NeutralStyle) throws {
        let values = Dictionary(
            uniqueKeysWithValues: PaletteVariant.all.map { candidate in
                let colors = PaletteToken.all.map { token in
                    (token, candidate == variant ? Self.system[token, candidate] : PaletteColor(SRGB(gray: 119)))
                }
                return (candidate, Dictionary(uniqueKeysWithValues: colors))
            })
        let seed = try SRGB(hex: "#808D76")
        let altered = SeedPalette(seed: seed, neutrals: neutrals, system: PaletteTable(values))
        let original = SeedPalette(seed: seed, neutrals: neutrals, system: Self.system)
        for token in PaletteToken.all {
            #expect(altered.table[token, variant] == original.table[token, variant])
        }
    }

    @Test(arguments: examples, NeutralStyle.allCases)
    func increasedContrastIsAtLeastAsStrong(_ hex: String, _ neutrals: NeutralStyle) throws {
        let report = ContrastReport(palette: try Self.palette(hex, neutrals))
        for scheme in [ColorScheme.light, .dark] {
            let increased = Dictionary(
                uniqueKeysWithValues: report.results(PaletteVariant(scheme, .increased)).map { ($0.pair.id, $0) })
            for standard in report.results(PaletteVariant(scheme, .standard))
            where standard.pair.isRequired(in: .increased) {
                let stronger = try #require(increased[standard.pair.id])
                let target = standard.isSystem ? standard.ratio : min(standard.ratio, standard.pair.use.enhanced)
                #expect(stronger.ratio >= target, "\(hex) \(standard.id)")
            }
        }
    }

    @Test(arguments: examples)
    func tintedTextKeepsItsHierarchy(_ hex: String) throws {
        let table = try Self.palette(hex, .tinted).table
        for variant in PaletteVariant.all {
            let list = table[.list, variant].base
            func strength(_ token: PaletteToken) -> Double { table[token, variant].base.contrast(with: list) }
            #expect(strength(.detail) >= strength(.secondaryText))
            if variant.contrast == .standard {
                #expect(strength(.text) >= strength(.detail) * 1.3)
            } else {
                #expect(strength(.text) >= strength(.detail))
            }
        }
    }

    @Test(arguments: examples)
    func tintedSurfacesStayNearTheSystem(_ hex: String) throws {
        let table = try Self.palette(hex, .tinted).table
        for variant in PaletteVariant.all {
            for token in [PaletteToken.list, .window, .inactiveFill] {
                let tinted = OKLCH(table[token, variant].base)
                let original = OKLCH(Self.system[token, variant].base)
                #expect(abs(tinted.lightness - original.lightness) < 0.02)
                #expect(tinted.chroma < 0.015)
            }
        }
    }

    @Test func accentsKeepTheSeedWhenItAlreadyReads() throws {
        let seed = try SRGB(hex: "#0000FF")
        let table = SeedPalette(seed: seed, neutrals: .native, system: Self.system).table
        #expect(table[.action, PaletteVariant(.light, .standard)].base == seed)
        #expect(table[.cue, PaletteVariant(.light, .standard)].base == seed)
        #expect(table[.action, PaletteVariant(.dark, .standard)].base != seed)
    }

    @Test(arguments: examples, PaletteVariant.all)
    func problemsStayRed(_ hex: String, _ variant: PaletteVariant) throws {
        let problem = OKLCH(try Self.palette(hex, .tinted).table[.problem, variant].base)
        let original = OKLCH(Self.system[.problem, variant].base)
        #expect(abs(problem.hue - original.hue) < 2)
        #expect(problem.chroma > 0.1)
    }

    @Test(arguments: examples, PaletteVariant.all)
    func fillsAreVisibleOnTheirSurface(_ hex: String, _ variant: PaletteVariant) throws {
        let table = try Self.palette(hex, .native).table
        let fills: [(PaletteToken, PaletteToken)] = [
            (.selectedRow, .list), (.selectionFill, .material), (.navigationFill, .material),
        ]
        for (fill, surface) in fills {
            let surface = table[surface, variant].base
            #expect(table[fill, variant].composited(over: surface).contrast(with: surface) >= 1.05)
        }
    }

    @Test func sidebarOutlineAppearsOnlyWithIncreasedContrast() throws {
        let table = try Self.palette("#808D76", .native).table
        for variant in PaletteVariant.all {
            #expect(table[.navigationOutline, variant].opacity == (variant.contrast == .increased ? 1 : 0))
        }
    }

    @Test func equalityFollowsEveryInput() throws {
        let palette = try Self.palette("#808D76", .native)
        #expect(try palette == Self.palette("808d76", .native))
        #expect(try palette != Self.palette("#808D77", .native))
        #expect(try palette != Self.palette("#808D76", .tinted))
        #expect(palette != SeedPalette(seed: palette.seed, neutrals: .native, system: PaletteTable([:])))
    }

    @Test func anImpossiblePairIsReportedWithTheBestCandidate() throws {
        let variant = PaletteVariant(.light, .standard)
        let colors: [PaletteToken: PaletteColor] = [
            .list: PaletteColor(SRGB(gray: 255)), .window: PaletteColor(SRGB(gray: 100)),
        ]
        let system = PaletteTable([variant: colors])
        let pairs = [PaletteToken.list, .window].map { surface in
            ContrastPair(.feedback, "link-\(surface)", "Link on \(surface)", .text, .action, on: [surface], .actions)
        }
        let palette = SeedPalette(
            seed: try SRGB(hex: "#808080"), neutrals: .native, system: system,
            recipe: PaletteRecipe(neutrals: .native, pairs: pairs))
        let report = ContrastReport(palette.table, generated: palette.neutrals.generatedTokens, pairs: pairs)
        #expect(report.failures.contains { $0.variant == variant })
        func weakest(_ color: SRGB) -> Double {
            colors.values.map { color.contrast(with: $0.base) }.min() ?? 0
        }
        let best = (UInt8.min...UInt8.max).map { weakest(SRGB(gray: $0)) }.max() ?? 0
        #expect(weakest(palette.table[.action, variant].base) >= best * 0.97)
    }

    @Test func fittingPrefersTheNearestLightness() {
        func passes(_ range: ClosedRange<Double>) -> (Double) -> Double { { range.contains($0) ? 1 : 0 } }
        #expect(LightnessFit.lightness(nearest: 0.5, meeting: [passes(0.2...0.6)]) == 0.5)
        #expect(abs(LightnessFit.lightness(nearest: 0.5, meeting: [passes(0.7...1)]) - 0.7) < 0.001)
        #expect(abs(LightnessFit.lightness(nearest: 0.5, meeting: [passes(0...0.3)]) - 0.3) < 0.001)
        #expect(LightnessFit.lightness(nearest: 0.5, meeting: [passes(1...1)]) == 1)
        #expect(abs(LightnessFit.lightness(nearest: 0.5, meeting: [passes(0.810...0.815)]) - 0.81) < 0.004)
    }

    @Test func fittingFallsBackToTheMinimum() {
        let unreachable: (Double) -> Double = { 0.9 - abs($0 - 0.9) }
        let minimum: (Double) -> Double = { $0 <= 0.3 ? 1 : 0 }
        #expect(abs(LightnessFit.lightness(nearest: 0.5, meeting: [unreachable, minimum]) - 0.3) < 0.001)
        #expect(abs(LightnessFit.lightness(nearest: 0.5, meeting: [unreachable, { _ in 1 }]) - 0.9) < 0.005)
    }

    @Test func aPickerDragStaysResponsive() throws {
        let clock = ContinuousClock()
        let slowest = try Self.examples.map { hex in
            let seed = try SRGB(hex: hex)
            let runs = (0..<5).map { _ in
                clock.measure {
                    _ = ContrastReport(palette: SeedPalette(seed: seed, neutrals: .tinted, system: Self.system))
                }
            }
            return try #require(runs.min())
        }.max()
        #expect(try #require(slowest) < .milliseconds(40))
    }
}
