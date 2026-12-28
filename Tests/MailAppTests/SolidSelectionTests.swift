import SwiftUI
import Testing

@testable import MailApp

struct SolidSelectionTests {
    private static let white = SRGB(gray: 255)
    private static let black = SRGB(gray: 0)
    private static let darkListsWithWallpaperTint = [
        SRGB(gray: 30), SRGB(red: UInt8(33), green: 36, blue: 39), SRGB(red: UInt8(32), green: 37, blue: 41),
        SRGB(red: UInt8(35), green: 38, blue: 42), SRGB(gray: 40),
    ]
    private static let systemAccents = [
        "#007AFF", "#953D96", "#A550A7", "#F74F9E", "#E0383E", "#FF5257", "#F7821B", "#FFC726", "#FFC600", "#62BA46",
        "#8C8C8C", "#989898",
    ]

    @Test(arguments: [
        ("#007AFF", white), ("#953D96", white), ("#F74F9E", white), ("#E0383E", white), ("#8C8C8C", white),
        ("#000000", white), ("#F7821B", black), ("#FFC726", black), ("#62BA46", black), ("#FFFFFF", black),
    ])
    func textIsWhiteUnlessTheAccentIsLight(hex: String, ink: SRGB) throws {
        let accent = try SRGB(hex: hex)
        for dark in [false, true] {
            for increased in [false, true] {
                #expect(SolidSelection(accent: accent, dark: dark, increased: increased).ink == ink)
            }
        }
    }

    @Test(arguments: systemAccents, PaletteVariant.all)
    func everySystemAccentIsReadableAndVisible(hex: String, variant: PaletteVariant) throws {
        let dark = variant.scheme == .dark
        let increased = variant.contrast == .increased
        let row = SolidSelection(accent: try SRGB(hex: hex), dark: dark, increased: increased)
        let detail = PaletteColor(row.ink, opacity: row.detailOpacity).composited(over: row.fill)
        #expect(min(row.ink.contrast(with: row.fill), detail.contrast(with: row.fill)) >= (increased ? 7 : 4.5))
        let lists = dark ? Self.darkListsWithWallpaperTint : [Self.white]
        #expect(increased || lists.allSatisfy { row.fill.contrast(with: $0) >= 3 })
    }

    @Test(arguments: systemAccents, [false, true])
    func thePreviewIsQuieterThanTheSender(hex: String, dark: Bool) throws {
        let row = SolidSelection(accent: try SRGB(hex: hex), dark: dark, increased: false)
        let detail = PaletteColor(row.ink, opacity: row.detailOpacity).composited(over: row.fill)
        #expect(detail.contrast(with: row.fill) < row.ink.contrast(with: row.fill))
    }

    @Test func graphiteStaysNeutral() throws {
        for (hex, variant) in ["#8C8C8C", "#989898"].flatMap({ hex in PaletteVariant.all.map { (hex, $0) } }) {
            let fill = SolidSelection(
                accent: try SRGB(hex: hex), dark: variant.scheme == .dark, increased: variant.contrast == .increased
            ).fill
            #expect(fill.red == fill.green && fill.green == fill.blue)
        }
    }

    @Test(arguments: systemAccents)
    func theFillKeepsTheAccentsHue(hex: String) throws {
        let accent = OKLCH(try SRGB(hex: hex))
        guard accent.chroma > 0.02 else { return }
        for variant in PaletteVariant.all {
            let row = SolidSelection(
                accent: try SRGB(hex: hex), dark: variant.scheme == .dark, increased: variant.contrast == .increased)
            #expect(abs(OKLCH(row.fill).hue - accent.hue) < 6)
        }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    @MainActor func theRowUsesTheAccentItWasGiven(scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let fills = [Color.blue, .yellow, .pink].map { accent in
            MailColors(accent: accent).inboxRow(.emphasized).fill.resolve(in: environment).resolve(in: environment)
        }
        #expect(Set(fills).count == fills.count)
    }

    @Test(arguments: PaletteVariant.all)
    @MainActor func theDefaultRowFollowsTheMacControlAccent(variant: PaletteVariant) {
        var environment = EnvironmentValues()
        environment.colorScheme = variant.scheme
        environment._colorSchemeContrast = variant.contrast
        let system = MailColors(accent: Color(nsColor: .controlAccentColor)).inboxRow(.emphasized)
        let actual = MailColors().inboxRow(.emphasized)
        for (row, native) in [
            (actual.fill, system.fill), (actual.detail, system.detail), (actual.unread, system.unread),
        ] {
            #expect(
                row.resolve(in: environment).resolve(in: environment)
                    == native.resolve(in: environment).resolve(in: environment))
        }
    }
}
