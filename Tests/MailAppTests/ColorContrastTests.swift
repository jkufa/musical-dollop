import AppKit
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct ColorContrastTests {
    private static let accents: [Color] = [
        .accentColor, .blue, .purple, .pink, .red, .orange, .yellow, .green, .gray,
    ]

    @Test(arguments: Setting.all)
    fileprivate func inboxRowsMeetContrastTargets(_ setting: Setting) throws {
        let cases = Self.accents.flatMap { accent in RowSelection.allCases.map { (accent: accent, selection: $0) } }
        let rows = cases.map { accent, selection in
            let colors = MailColors(accent: accent).inboxRow(selection)
            let fill = colors.fill.color(for: setting.contrast)
            return SwatchRow(
                layers: [
                    [], [fill], [fill, colors.outline.color(for: setting.contrast)],
                    [fill, colors.detail.color(for: setting.contrast)],
                    [fill, colors.unread.color(for: setting.contrast)],
                    [fill, colors.text.replacement?.color(for: setting.contrast) ?? Color.primary],
                ], background: .controlBackgroundColor)
        }
        for ((accent, selection), sampled) in zip(cases, try samples(rows, in: setting.appearance)) {
            let context: Comment = "\(accent), \(selection), \(setting)"
            let detail = contrast(sampled[3], sampled[1])
            #expect(detail >= 4.5, context)
            #expect(contrast(sampled[4], sampled[1]) >= 3, context)
            let title = contrast(sampled[5], sampled[1])
            #expect(title >= 4.5 && title >= detail, context)
            if setting.contrast == .standard && selection != .emphasized {
                #expect(title >= detail * 1.3, context)
            }
            switch selection {
            case .ordinary:
                #expect(sampled[1] == sampled[0] && sampled[2] == sampled[0], context)
            case .emphasized:
                #expect(contrast(sampled[2], sampled[0]) >= 3, context)
                #expect(setting.contrast == .increased || contrast(sampled[1], sampled[0]) >= 3, context)
                #expect(setting.contrast == .standard || min(title, detail) >= 7, context)
            case .unemphasized:
                #expect(contrast(sampled[2], sampled[0]) >= 3, context)
                #expect(contrast(sampled[2], sampled[1]) >= 3, context)
            }
        }
    }

    @Test(arguments: Setting.all)
    fileprivate func commandSelectionMeetsContrastTargetsOverTheWindow(_ setting: Setting) throws {
        let rows = Self.accents.map { accent in
            let colors = MailColors(accent: accent).commandSelection
            let fill = colors.fill.color(for: setting.contrast)
            return SwatchRow(
                layers: [
                    [], [fill], [fill, colors.outline.color(for: setting.contrast)],
                    [fill, colors.detail.color(for: setting.contrast)],
                ], background: .windowBackgroundColor)
        }
        for (accent, sampled) in zip(Self.accents, try samples(rows, in: setting.appearance)) {
            let context: Comment = "\(accent), \(setting)"
            #expect(contrast(sampled[2], sampled[0]) >= 3, context)
            #expect(contrast(sampled[2], sampled[1]) >= 3, context)
            #expect(contrast(sampled[3], sampled[1]) >= 4.5, context)
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func increasedContrastStrengthensCuesBelowSevenToOne(_ appearance: NSAppearance.Name) throws {
        let cues = Self.accents.flatMap { accent in
            let colors = MailColors(accent: accent)
            let command = colors.commandSelection
            let inactive = colors.inboxRow(.unemphasized)
            return [
                ("outline", command.outline), ("detail", inactive.detail), ("inactive outline", inactive.outline),
                ("inactive unread", inactive.unread), ("command detail", command.detail),
            ].map { (context: "\(accent), \($0.0)", style: $0.1) }
        }
        let rows = cues.map { SwatchRow(comparing: $0.style, background: .controlBackgroundColor) }
        for (cue, sampled) in zip(cues, try samples(rows, in: appearance)) {
            let standard = contrast(sampled[1], sampled[0])
            #expect(contrast(sampled[2], sampled[0]) > min(standard, 7), "\(cue.context)")
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func navigationSelectionGainsAnOutlineWithIncreasedContrast(_ appearance: NSAppearance.Name) throws {
        let row = SwatchRow(comparing: MailColors().navigationSelection.outline, background: .windowBackgroundColor)
        let sampled = try samples([row], in: appearance)[0]
        #expect(sampled[1] == sampled[0])
        #expect(contrast(sampled[2], sampled[0]) >= 3)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func problemSymbolStandsOutOnFlatBackgrounds(_ appearance: NSAppearance.Name) throws {
        let symbol: [[any ShapeStyle]] = [[], [MailColors().problemSymbol]]
        let rows = [
            SwatchRow(layers: symbol, background: .windowBackgroundColor),
            SwatchRow(layers: symbol, background: .controlBackgroundColor),
            SwatchRow(layers: symbol, background: .windowBackgroundColor, grouped: true),
        ]
        let sampled = try samples(rows, in: appearance)
        #expect(sampled[2][0] != sampled[0][0])
        for pixels in sampled {
            #expect(contrast(pixels[1], pixels[0]) >= 3)
        }
    }

    @Test func sampledPixelsKeepTheirPositionsAndSRGBValues() throws {
        let gray = Pixel(red: 45, green: 45, blue: 45)
        let blue = Pixel(red: 0, green: 122, blue: 255)
        let expected = [[gray, blue], [blue, gray], [gray, gray]]
        let rows = expected.map { pixels in
            SwatchRow(layers: pixels.map { [$0.color] }, background: .windowBackgroundColor)
        }
        #expect(try samples(rows, in: .aqua) == expected)
    }

    @Test func contrastStyleResolvesFromTheEnvironment() {
        let style = ContrastStyle(standard: .red, increased: .blue)
        let environment = EnvironmentValues()
        #expect(style.resolve(in: environment) == style.color(for: environment.colorSchemeContrast))
        #expect(style.color(for: .standard) == .red)
        #expect(style.color(for: .increased) == .blue)
    }

    @Test func mountedColorsFollowTheWindowAppearance() throws {
        let colors = MailColors(accent: .yellow).inboxRow(.unemphasized)
        let row = SwatchRow(layers: [[colors.fill], [colors.unread]], background: .controlBackgroundColor)
        let mounted = try samples([row], switchingThrough: [.aqua, .darkAqua, .aqua]).map { $0[0] }
        let (light, dark) = (mounted[0], mounted[1])
        #expect(light[0].luminance > dark[0].luminance)
        #expect(light[1].luminance < dark[1].luminance)
        #expect(mounted[2] == light)
    }

    @Test(arguments: NeutralStyle.allCases)
    func mountedPaletteColorsFollowTheWindowAppearance(neutrals: NeutralStyle) throws {
        let palette = SeedPalette(
            seed: SRGB(red: 0.5, green: 0.55, blue: 0.46), neutrals: neutrals, system: .system())
        let colors = MailColors(palette: palette)
        let row = SwatchRow(
            layers: [[colors.listBackground], [colors.text], [colors.inboxRow(.ordinary).unread]],
            background: .controlBackgroundColor)
        let mounted = try samples([row], switchingThrough: [.aqua, .darkAqua, .aqua]).map { $0[0] }
        let (light, dark) = (mounted[0], mounted[1])
        #expect(light[0].luminance > dark[0].luminance)
        #expect(light[1].luminance < dark[1].luminance)
        #expect(light[2] != dark[2])
        #expect(mounted[2] == light)
    }

    @Test func themeEqualityCoversDensityAndPalette() {
        let system = PaletteTable.system()
        let seeds = [SRGB(red: 0.5, green: 0.55, blue: 0.46), SRGB(red: 1.0, green: 0.9, blue: 0)]
        let palettes: [SeedPalette?] =
            [nil]
            + seeds.flatMap { seed in
                NeutralStyle.allCases.map { SeedPalette(seed: seed, neutrals: $0, system: system) }
            }
        let themes = Density.allCases.flatMap { density in
            palettes.map { MailTheme(density: density, palette: $0) }
        }
        for (first, theme) in themes.enumerated() {
            #expect(themes.indices.filter { themes[$0] == theme } == [first])
        }
    }
}

private struct Setting: CustomTestStringConvertible {
    let appearance: NSAppearance.Name
    let contrast: ColorSchemeContrast

    var testDescription: String {
        "\(appearance == .darkAqua ? "dark" : "light"), \(contrast == .increased ? "increased" : "standard")"
    }

    static let all = [NSAppearance.Name.aqua, .darkAqua].flatMap { appearance in
        [ColorSchemeContrast.standard, .increased].map { Setting(appearance: appearance, contrast: $0) }
    }
}

private struct Pixel: Equatable {
    let red: Int
    let green: Int
    let blue: Int

    var color: Color {
        Color(
            cgColor: CGColor(
                srgbRed: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: 1))
    }

    var luminance: Double {
        0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private func linear(_ byte: Int) -> Double {
        let component = Double(byte) / 255
        return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }
}

private struct SwatchRow: View {
    static let side: CGFloat = 10
    static let margin: CGFloat = 20
    static let height = side + 2 * margin

    let layers: [[any ShapeStyle]]
    let background: NSColor
    var grouped = false

    var width: CGFloat { CGFloat(layers.count) * Self.side + 2 * Self.margin }

    var body: some View {
        Group {
            if grouped {
                GroupBox { swatches.frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                swatches
            }
        }
        .frame(width: width, height: Self.height)
        .background(Color(nsColor: background))
    }

    private var swatches: some View {
        HStack(spacing: 0) {
            ForEach(layers.indices, id: \.self) { column in
                ZStack {
                    ForEach(layers[column].indices, id: \.self) { layer in
                        Rectangle().fill(layers[column][layer].erased)
                    }
                }
                .frame(width: Self.side, height: Self.side)
            }
        }
    }
}

extension ShapeStyle {
    fileprivate var erased: AnyShapeStyle { AnyShapeStyle(self) }
}

extension SwatchRow {
    init(comparing style: ContrastStyle, background: NSColor) {
        self.init(
            layers: [[], [style.color(for: .standard)], [style.color(for: .increased)]], background: background)
    }
}

@MainActor
private func samples(_ rows: [SwatchRow], in appearance: NSAppearance.Name) throws -> [[Pixel]] {
    try samples(rows, switchingThrough: [appearance])[0]
}

@MainActor
private func samples(
    _ rows: [SwatchRow], switchingThrough appearances: [NSAppearance.Name]
) throws -> [[[Pixel]]] {
    try autoreleasepool {
        let size = CGSize(width: rows.map(\.width).max() ?? 0, height: CGFloat(rows.count) * SwatchRow.height)
        let host = NSHostingView(
            rootView: VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { rows[$0] }
            }
            .frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        return try appearances.map { appearance in
            window.appearance = NSAppearance(named: appearance)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            return rows.enumerated().map { index, row in
                let rowCenter = (CGFloat(index) + 0.5) * SwatchRow.height
                return row.layers.indices.map { column in
                    let columnCenter = SwatchRow.margin + (CGFloat(column) + 0.5) * SwatchRow.side
                    var bytes = [Int](repeating: 0, count: bitmap.samplesPerPixel)
                    bitmap.getPixel(&bytes, atX: Int(columnCenter * scale), y: Int(rowCenter * scale))
                    return Pixel(red: bytes[0], green: bytes[1], blue: bytes[2])
                }
            }
        }
    }
}

private func contrast(_ first: Pixel, _ second: Pixel) -> Double {
    let values = [first.luminance, second.luminance].sorted()
    return (values[1] + 0.05) / (values[0] + 0.05)
}
