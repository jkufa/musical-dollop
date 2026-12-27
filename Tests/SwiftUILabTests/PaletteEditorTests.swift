import SwiftUI
import Testing

@testable import MailApp
@testable import SwiftUILab

@MainActor
struct PaletteEditorTests {
    private let sage = SRGB(red: UInt8(0x80), green: 0x8D, blue: 0x76)

    private func edited(_ texts: String...) -> PaletteEditor {
        texts.reduce(into: PaletteEditor()) { $0.edit($1) }
    }

    @Test func startsWithSystemColorsAndTheirReport() {
        let editor = PaletteEditor()
        #expect(editor.seed == nil)
        #expect(editor.palette == nil)
        #expect(editor.neutrals == .native)
        #expect(editor.report == ContrastReport(system: .system()))
        #expect(PlaygroundState().catalog.colors.map(\.name) == DesignCatalog(density: .comfortable).colors.map(\.name))
    }

    @Test(arguments: ["#808D76", "808d76", " #808d76 "])
    func aCompleteValuePreviewsWhileTyping(text: String) {
        let editor = edited(text)
        #expect(editor.seed == sage)
        #expect(editor.draft == text)
        #expect(editor.palette == SeedPalette(seed: sage, neutrals: .native, system: .system()))
        #expect(editor.palette.map(ContrastReport.init(palette:)) == editor.report)
    }

    @Test(arguments: ["", "#", "#8", "#80Z", "#808D7", "#ABC", "#80ZD76", "#808D76F", "##808D76"])
    func partialOrInvalidTypingKeepsTheLastPaletteQuietly(text: String) {
        let editor = edited("#808D76", text)
        #expect(editor.seed == sage)
        #expect(editor.draft == text)
        #expect(editor.problem == nil)
    }

    @Test(arguments: [("#abc", "#AABBCC"), ("ABC", "#AABBCC"), ("#1f7a8cff", "#1F7A8C"), (" 1f7a8c ", "#1F7A8C")])
    func committingAcceptsShortAndOpaqueForms(text: String, hex: String) {
        var editor = edited("#808D76", text)
        editor.commit()
        #expect(editor.seed?.hex == hex)
        #expect(editor.draft == hex)
        #expect(editor.problem == nil)
    }

    @Test(arguments: [
        ("#80ZD76", SeedError.format), ("#808D7", .format), ("#12345", .format), ("sage", .format),
        ("#808D7680", .transparent), ("#ABC8", .transparent),
    ])
    func committingAnInvalidValueKeepsThePaletteAndTheText(text: String, problem: SeedError) {
        let before = edited("#808D76")
        var editor = before
        editor.edit(text)
        editor.commit()
        #expect(editor.problem == problem)
        #expect(editor.draft == text)
        #expect(editor.palette == before.palette)
        #expect(editor.report == before.report)

        editor.edit(text)
        #expect(editor.problem == problem)
        editor.edit(text + "0")
        #expect(editor.problem == nil)
    }

    @Test func committingAnEmptyFieldRestoresTheSeed() {
        var editor = edited("#808D76", "  ")
        editor.commit()
        #expect(editor.draft == "#808D76")
        var system = PaletteEditor()
        system.commit()
        #expect(system == PaletteEditor())
    }

    @Test func messagesTellFormatFromTransparency() {
        #expect(SeedError.format.message != SeedError.transparent.message)
        #expect(SeedError.transparent.message.contains("opaque"))
    }

    @Test func presetsReplaceTheSeedTextAndProblem() throws {
        #expect(try #require(SeedPreset.favorites.first).color == sage)
        let presets = SeedPreset.favorites + SeedPreset.extremes
        #expect(Set(presets.map(\.name)).count == presets.count)
        for preset in presets {
            var editor = edited("nope")
            editor.commit()
            editor.choose(preset.color)
            #expect(editor.seed == preset.color)
            #expect(editor.draft == preset.color.hex)
            #expect(editor.problem == nil)
        }
    }

    @Test func pickingTheShownColorChangesNothing() {
        var system = PaletteEditor()
        system.pick(system.shownColor)
        #expect(system == PaletteEditor())

        var typing = edited("808d76")
        typing.pick(sage)
        #expect(typing.draft == "808d76")
        typing.pick(SRGB(red: UInt8(0x1F), green: 0x7A, blue: 0x8C))
        #expect(typing.draft == "#1F7A8C")
    }

    @Test func neutralsApplyToTheSeedAndSurviveClearingIt() {
        var editor = edited("#808D76")
        editor.setNeutrals(.tinted)
        #expect(editor.palette?.neutrals == .tinted)
        editor.useSystemColors()
        #expect(editor.palette == nil)
        #expect(editor.report == PaletteEditor().report)
        #expect(editor.neutrals == .tinted)
        editor.choose(sage)
        #expect(editor.palette?.neutrals == .tinted)
    }

    @Test func systemColorChangesReachTheSeededPalette() {
        let other = SystemColors(PaletteTable([:]))
        var editor = edited("#808D76")
        editor.follow(other)
        #expect(editor.palette == SeedPalette(seed: sage, neutrals: .native, system: other.table))
        #expect(editor.draft == "#808D76")
        editor.useSystemColors()
        #expect(editor.report == other.report)
    }

    @Test func onlyResettingThePlaygroundClearsEverything() {
        var state = PlaygroundState(page: .feedback, density: .compact, increasedContrast: true)
        PlaygroundChange.allCases.forEach { $0.apply(to: &state) }
        let demo = state
        state.palette.choose(sage)
        state.palette.setNeutrals(.tinted)
        state.palette.useSystemColors()
        state.palette.setNeutrals(.native)
        #expect(state == demo)

        state.palette.choose(sage)
        #expect(PlaygroundState(page: state.page).palette == PaletteEditor())
    }

    @Test func unrelatedChangesReuseTheDerivedReport() throws {
        var state = PlaygroundState()
        state.palette.choose(sage)
        let before = try #require(state.palette.report.storage)
        PlaygroundChange.allCases.forEach { $0.apply(to: &state) }
        state.density = .compact
        state.increasedContrast = true
        state.contrastFilter = .attention
        state.open(try #require(ContrastPair.all.first))
        state.palette.edit("#80")
        state.palette.commit()
        state.palette.choose(sage)
        state.palette.follow(.current)
        #expect(state.palette.report.storage == before)
        state.palette.setNeutrals(.tinted)
        #expect(state.palette.report.storage != before)
    }

    @Test func initialStatesShareOneSystemReport() {
        let states = [PlaygroundState(), PlaygroundState()]
        #expect(Set(states.map(\.palette.report.storage)).count == 1)
        let elapsed = ContinuousClock().measure { for _ in 0..<1_000 { _ = PlaygroundState() } }
        #expect(elapsed < .milliseconds(200))
    }
}

enum ContrastScene: CaseIterable {
    case system, native, tinted

    @MainActor var palette: PaletteEditor {
        switch self {
        case .system: PaletteEditor()
        case .native: SeedScene.sageNative.palette
        case .tinted: SeedScene.sageTinted.palette
        }
    }
}

@MainActor
struct ContrastPageTests {
    @Test(arguments: ContrastScene.allCases, [ColorSchemeContrast.standard, .increased])
    func rowsEqualTheReport(scene: ContrastScene, contrast: ColorSchemeContrast) {
        let report = scene.palette.report
        let rows = ContrastGroup.all(in: report, contrast: contrast, filter: .all).flatMap(\.rows)
        #expect(!rows.isEmpty)
        #expect(Set(rows.map(\.light.id)) == Set(report.results(PaletteVariant(.light, contrast)).map(\.id)))
        #expect(Set(rows.map(\.dark.id)) == Set(report.results(PaletteVariant(.dark, contrast)).map(\.id)))
        #expect(rows.allSatisfy { $0.light.pair == $0.pair && $0.dark.pair == $0.pair })
    }

    @Test(arguments: ContrastScene.allCases, [ColorSchemeContrast.standard, .increased])
    func attentionKeepsOnlyRequiredFailuresAndListsThemFirst(scene: ContrastScene, contrast: ColorSchemeContrast) {
        let report = scene.palette.report
        let failures = Set(report.failures.filter { $0.variant.contrast == contrast }.map(\.pair.id))
        let attention = ContrastGroup.all(in: report, contrast: contrast, filter: .attention)
        #expect(Set(attention.flatMap(\.rows).map(\.id)) == failures)
        #expect(attention.allSatisfy { !$0.rows.isEmpty })
        for group in ContrastGroup.all(in: report, contrast: contrast, filter: .all) {
            let passing = group.rows.drop(while: \.needsAttention)
            #expect(passing.allSatisfy { row in !row.needsAttention })
        }
    }

    @Test func nativeSecondaryTextIsReportedAsASystemColorAndTintedNeutralsFixesIt() {
        let native = PlaygroundState(palette: ContrastScene.native.palette).failures(in: .standard)
        #expect(!native.isEmpty)
        #expect(native.filter(\.isSystem) == native)
        #expect(PlaygroundState(palette: ContrastScene.tinted.palette).failures(in: .standard).isEmpty)
    }

    @Test func simulatedAndSystemContrastPickTheSameResults() {
        let standard = PlaygroundState()
        let simulated = PlaygroundState(increasedContrast: true)
        #expect(standard.failures(in: .increased) == simulated.failures(in: .standard))
        #expect(standard.failures(in: .standard).allSatisfy { $0.variant.contrast == .standard })
    }

    @Test func summaryUsesWordsAndASymbol() {
        #expect(ContrastSummary.text(failures: 0) == "Required checks pass")
        #expect(ContrastSummary.text(failures: 3) == "3 below target")
        #expect(ContrastSummary.text(failures: 0, of: 60) == "All 60 required checks pass")
        #expect(ContrastSummary.text(failures: 3, of: 60) == "3 of 60 required checks below target")
        #expect(ContrastSummary.symbol(failures: 0) != ContrastSummary.symbol(failures: 1))
    }

    @Test(arguments: [ColorSchemeContrast.standard, .increased])
    func advisorySummaryCountsBothAppearancesSeparatelyFromRequiredChecks(contrast: ColorSchemeContrast) {
        let results = ContrastScene.native.palette.report.results.filter { $0.variant.contrast == contrast }
        let count = contrast == .standard ? 10 : 2
        let below = results.count { $0.level == .fails && !$0.needsAttention }
        #expect(ContrastSummary.advisoryText(results) == "\(below) of \(count) advisory checks below target")
    }
}

extension ContrastReport {
    fileprivate var storage: UnsafePointer<ContrastResult>? { results.withUnsafeBufferPointer(\.baseAddress) }
}
