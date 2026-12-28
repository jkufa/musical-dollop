import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct SeedPaletteContrastTests {
    private static let light = PaletteVariant(.light, .standard)
    private static let text = ContrastPair(.inbox, "text", "Text", .text, .text, on: [.list], .conversations)
    private static let cue = ContrastPair(.inbox, "cue", "Cue", .cue, .cue, on: [.list], .conversations)

    private func result(_ ratio: Double, _ pair: ContrastPair = text) -> ContrastResult {
        ContrastResult(
            pair: pair, variant: Self.light, foreground: SRGB(gray: 0), background: SRGB(gray: 255), ratio: ratio,
            isSystem: false, isEstimate: false)
    }

    @Test(arguments: [
        (21.0, "21.00:1"), (4.5, "4.50:1"), (4.4999, "4.49:1"), (4.5.nextDown, "4.49:1"), (4.35, "4.35:1"),
        (3, "3.00:1"), (2.9999999, "2.99:1"), (1, "1.00:1"), (7.05, "7.05:1"), (1.009, "1.00:1"),
    ])
    func ratiosRoundDown(_ ratio: Double, _ expected: String) {
        #expect(result(ratio).ratioText == expected)
    }

    @Test func everyHundredthKeepsItsValue() {
        for hundredths in 100...2100 {
            let fraction = hundredths % 100
            let expected = "\(hundredths / 100).\(fraction < 10 ? "0" : "")\(fraction):1"
            #expect(result(Double(hundredths) / 100).ratioText == expected)
        }
    }

    @Test func levelsUseExactMinimums() {
        #expect(result(4.5.nextDown).level == .fails)
        #expect(result(4.5).level == .doubleA)
        #expect(result(7.0.nextDown).level == .doubleA)
        #expect(result(7).level == .tripleA)
        #expect(result(3.0.nextDown, Self.cue).level == .fails)
        #expect(result(3, Self.cue).level == .passes)
        #expect(result(21, Self.cue).level == .passes)
    }

    @Test func registryNamesEachPairOnce() {
        let pairs = ContrastPair.all
        #expect(Set(pairs.map(\.id)).count == pairs.count)
        for section in ContrastPair.Section.allCases {
            let titles = pairs.filter { $0.section == section }.map(\.title)
            #expect(!titles.isEmpty)
            #expect(Set(titles).count == titles.count)
        }
        #expect(Set(pairs.map(\.example)) == Set(ContrastExample.allCases))
        #expect(pairs.allSatisfy { !$0.contrasts.isEmpty && $0.advisory?.isEmpty != true })
    }

    @Test func registryCoversEveryToken() {
        let covered = Set(ContrastPair.all.flatMap { $0.tokens + $0.sharingActionTint.tokens })
        #expect(covered == Set(PaletteToken.all))
        #expect(covered.isSuperset(of: NeutralStyle.tinted.generatedTokens))
        #expect(NeutralStyle.tinted.generatedTokens.isSuperset(of: NeutralStyle.native.generatedTokens))
    }

    @Test func layersStartWithAnOpaqueSurface() {
        let system = PaletteTable.system()
        for pair in ContrastPair.all {
            for variant in PaletteVariant.all {
                #expect(pair.background.first.map { system[$0, variant].opacity } == 1)
                #expect(pair.paintedOn.first == pair.background.first)
            }
        }
    }

    @Test func outlinesAreMeasuredAsDrawnOverTheirFill() throws {
        let system = PaletteTable.system()
        let pair = try #require(ContrastPair.all.first { $0.id == "inactive-outline-outside" })
        let colors = pair.colors { system[$0, Self.light] }
        let fill = system[.inactiveFill, Self.light].composited(over: system[.list, Self.light].base)
        #expect(colors.foreground == system[.inactiveOutline, Self.light].composited(over: fill))
        #expect(colors.background == system[.list, Self.light].base)
    }

    @Test func reportsListApplicablePairsPerVariant() {
        let report = ContrastReport(system: .system())
        #expect(Set(report.results.map(\.id)).count == report.results.count)
        for variant in PaletteVariant.all {
            let expected = ContrastPair.all.filter { $0.contrasts.contains(variant.contrast) }
            #expect(report.results(variant).map(\.pair) == expected)
        }
    }

    @Test func systemFailuresStayVisible() throws {
        let system = PaletteTable.system()
        let secondary = try #require(
            ContrastReport(system: system).failures.first { $0.id == "secondary-light-standard" })
        #expect(secondary.isSystem && secondary.ratio > 3.8 && secondary.ratio < 4.1)
        let seed = try SRGB(hex: "#808D76")
        let native = ContrastReport(palette: SeedPalette(seed: seed, neutrals: .native, system: system))
        #expect(native.failures.contains(secondary))
        #expect(Set(native.failures.map(\.isSystem)) == [true])
        #expect(ContrastReport(palette: SeedPalette(seed: seed, neutrals: .tinted, system: system)).failures.isEmpty)
    }

    @Test func reportsLabelSystemColorsAndEstimates() throws {
        let system = PaletteTable.system()
        let palette = SeedPalette(seed: try SRGB(hex: "#808D76"), neutrals: .native, system: system)
        let (original, seeded) = (ContrastReport(system: system), ContrastReport(palette: palette))
        #expect(Set(original.results.map(\.isSystem)) == [true])
        func result(_ id: String, in report: ContrastReport) throws -> ContrastResult {
            try #require(report.results(Self.light).first { $0.pair.id == id })
        }
        #expect(try result("sender", in: seeded).isSystem)
        #expect(try !result("sender-selected", in: seeded).isSystem)
        #expect(try !result("sender", in: seeded).isEstimate)
        #expect(try result("command", in: seeded).isEstimate)
        #expect(try result("mailbox-plain", in: original).isEstimate)
        #expect(try !result("mailbox-plain", in: seeded).isEstimate)
        #expect(try result("mailbox", in: seeded).isEstimate)
    }

    @Test func quietCuesAreAdvisory() {
        let results = ContrastReport(system: .system()).results
        let advisory = results.filter { $0.pair.advisory != nil }
        #expect(advisory.contains { $0.level == .fails })
        #expect(
            Set(advisory.map(\.pair.foreground)) == [
                .separator, .navigationFill, .inactiveFill,
            ])
    }
}
