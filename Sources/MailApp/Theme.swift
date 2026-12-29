import AppKit
import SwiftUI

package enum Density: String, CaseIterable {
    case comfortable = "Comfortable"
    case compact = "Compact"
}

struct MailMotion {
    let feedback: Animation?
    let arrival: Animation?
    let disclosure: Animation?
    let completion: Animation?
    let rowDuration: TimeInterval
}

package enum RowSelection: CaseIterable {
    case ordinary, emphasized, unemphasized
}

struct ContrastStyle: ShapeStyle {
    let standard: Color
    let increased: Color

    func color(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? increased : standard
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        color(for: environment.colorSchemeContrast)
    }
}

struct SystemStyle<Native: ShapeStyle>: ShapeStyle {
    let native: Native
    let replacement: ContrastStyle?

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        replacement.map { AnyShapeStyle($0.resolve(in: environment)) } ?? AnyShapeStyle(native)
    }
}

struct InboxRowColors {
    let text: SystemStyle<HierarchicalShapeStyle>
    let fill: ContrastStyle
    let outline: ContrastStyle
    let detail: ContrastStyle
    let unread: ContrastStyle
}

struct CommandColors {
    let fill: ContrastStyle
    let outline: ContrastStyle
    let detail: ContrastStyle
}

struct FloatingColors {
    let backing: ContrastStyle
    let detail: ContrastStyle
    let action: ContrastStyle
    let hover: ContrastStyle
    let pressed: ContrastStyle
}

struct NavigationColors {
    let fill: SystemStyle<HierarchicalShapeStyle>
    let outline: ContrastStyle
}

struct MailColors {
    var accent = Color.accentColor
    var palette: SeedPalette?

    func inboxRow(_ selection: RowSelection) -> InboxRowColors {
        switch selection {
        case .ordinary:
            InboxRowColors(text: text, fill: .clear, outline: .clear, detail: detail, unread: accentCue)
        case .emphasized:
            InboxRowColors(
                text: SystemStyle(native: .primary, replacement: selectedText),
                fill: replacement(.selectedRow) ?? solid { PaletteColor($0.fill) },
                outline: replacement(.text) ?? ContrastStyle(.primary),
                detail: replacement(.selectedRowDetail)
                    ?? solid { PaletteColor($0.ink, opacity: $0.detailOpacity) },
                unread: selectedText)
        case .unemphasized:
            InboxRowColors(
                text: text,
                fill: replacement(.inactiveFill)
                    ?? ContrastStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor)),
                outline: replacement(.inactiveOutline)
                    ?? ContrastStyle(standard: .primary.opacity(0.55), increased: .primary),
                detail: detail, unread: accentCue)
        }
    }

    var commandSelection: CommandColors {
        CommandColors(fill: accentFill, outline: accentCue, detail: detail)
    }

    var floating: FloatingColors {
        FloatingColors(
            backing: palette == nil
                ? listBackground.opacity(standard: 0.7, increased: 0.85)
                : listBackground.opacity(standard: 0.94, increased: 0.96),
            detail: detail,
            action: replacement(.toastAction)
                ?? ContrastStyle(
                    standard: accent.mix(with: .primary, by: 0.55), increased: accent.mix(with: .primary, by: 0.75)),
            hover: ContrastStyle(.primary).opacity(standard: 0.05, increased: 0.08),
            pressed: ContrastStyle(.primary).opacity(standard: 0.12, increased: 0.2))
    }

    var navigationSelection: NavigationColors {
        NavigationColors(
            fill: SystemStyle(native: .quaternary, replacement: replacement(.navigationFill)),
            outline: replacement(.navigationOutline) ?? ContrastStyle(standard: .clear, increased: .primary))
    }

    var problemSymbol: ContrastStyle {
        replacement(.problem) ?? ContrastStyle(.red.mix(with: .primary, by: 0.05))
    }

    static let tableBackground = NSColor(name: nil) { appearance in
        var color = NSColor.controlBackgroundColor
        appearance.performAsCurrentDrawingAppearance {
            color = color.usingColorSpace(.sRGB) ?? color
        }
        return color
    }

    var listBackground: ContrastStyle {
        replacement(.list) ?? ContrastStyle(Color(nsColor: Self.tableBackground))
    }

    var text: SystemStyle<HierarchicalShapeStyle> {
        SystemStyle(native: .primary, replacement: replacement(.text))
    }

    var secondaryText: SystemStyle<HierarchicalShapeStyle> {
        SystemStyle(native: .secondary, replacement: replacement(.secondaryText))
    }

    var action: SystemStyle<TintShapeStyle> {
        SystemStyle(native: .tint, replacement: replacement(.action))
    }

    var separator: SystemStyle<SeparatorShapeStyle> {
        SystemStyle(native: .separator, replacement: replacement(.separator))
    }

    private var detail: ContrastStyle {
        replacement(.detail) ?? ContrastStyle(standard: .primary.opacity(0.78), increased: .primary)
    }

    private var selectedText: ContrastStyle {
        replacement(.selectedRowText) ?? solid { PaletteColor($0.ink) }
    }

    private var accentFill: ContrastStyle {
        replacement(.selectionFill)
            ?? ContrastStyle(standard: accent.opacity(0.14), increased: accent.opacity(0.2))
    }

    private var accentCue: ContrastStyle {
        replacement(.cue)
            ?? ContrastStyle(
                standard: accent.mix(with: .primary, by: 0.4), increased: accent.mix(with: .primary, by: 0.6))
    }

    private func solid(_ color: @escaping @Sendable (SolidSelection) -> PaletteColor) -> ContrastStyle {
        let accent = accent == .accentColor ? NSColor.controlAccentColor : NSColor(accent)
        func style(increased: Bool) -> Color {
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    let dark = appearance.isDark
                    let selection = SolidSelection(accent: SRGB(accent, dark: dark), dark: dark, increased: increased)
                    return NSColor(color(selection))
                })
        }
        return ContrastStyle(standard: style(increased: false), increased: style(increased: true))
    }

    private func replacement(_ token: PaletteToken) -> ContrastStyle? {
        palette.map { palette in
            ContrastStyle(
                standard: Color(token, in: palette.table, contrast: .standard),
                increased: Color(token, in: palette.table, contrast: .increased))
        }
    }
}

extension Color {
    nonisolated fileprivate init(_ token: PaletteToken, in table: PaletteTable, contrast: ColorSchemeContrast) {
        let light = NSColor(table[token, PaletteVariant(.light, contrast)])
        let dark = NSColor(table[token, PaletteVariant(.dark, contrast)])
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                appearance.isDark ? dark : light
            })
    }
}

extension Color {
    init(page color: SRGB) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
    }
}

extension NSAppearance {
    nonisolated fileprivate var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension SRGB {
    nonisolated fileprivate init(_ color: NSColor, dark: Bool) {
        var resolved: NSColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        self =
            resolved.map { SRGB(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) }?.quantized
            ?? SRGB(gray: 128)
    }
}

extension NSColor {
    nonisolated fileprivate convenience init(_ color: PaletteColor) {
        self.init(
            srgbRed: color.base.red, green: color.base.green, blue: color.base.blue, alpha: color.opacity)
    }
}

extension ContrastStyle {
    static let clear = ContrastStyle(.clear)

    init(_ color: Color) {
        self.init(standard: color, increased: color)
    }

    fileprivate func opacity(standard: Double, increased: Double) -> Self {
        Self(standard: self.standard.opacity(standard), increased: self.increased.opacity(increased))
    }
}

struct MailTheme: Equatable {
    let density: Density
    var palette: SeedPalette?

    var colors: MailColors { MailColors(palette: palette) }

    func motion(reduceMotion: Bool) -> MailMotion {
        MailMotion(
            feedback: reduceMotion ? nil : .easeOut(duration: 0.13),
            arrival: reduceMotion ? nil : .easeOut(duration: 0.16),
            disclosure: reduceMotion ? nil : .smooth(duration: 0.2),
            completion: reduceMotion ? nil : .smooth(duration: 0.3),
            rowDuration: reduceMotion ? 0 : 0.18)
    }

    var previewLines: Int { density == .compact ? 1 : 2 }
    var rowInset: CGFloat { 16 }
    var textColumn: CGFloat { rowInset + 12 }
    var iconColumn: CGFloat { 17 }
    var iconGap: CGFloat { 10 }
    var categoryWidth: CGFloat { 132 }
    var toolTarget: CGFloat { 28 }
    var rowVerticalPadding: CGFloat { density == .compact ? 7 : 12 }
    var readerInset: CGFloat { 28 }
    var pageMargin: CGFloat { 12 }
    var composerWidth: CGFloat { 550 }
    var editorFont: NSFont { .preferredFont(forTextStyle: .title3) }
    var readerWidth: CGFloat { 680 }
    var toastWidth: CGFloat { 455 }
    var toastBottomInset: CGFloat { 72 }
    var toolbarHeight: CGFloat { 48 }
    var senderFont: Font { .body.weight(.semibold) }
    var listSubjectFont: Font { .body }
    var previewFont: Font { .callout }
    var metadataFont: Font { .subheadline }
    var subjectFont: Font { .title2.weight(.semibold) }
    var messageFont: Font { .system(.title3) }
    var messagePointSize: CGFloat { NSFont.preferredFont(forTextStyle: .title3).pointSize }
}

extension EnvironmentValues {
    @Entry var mailTheme = MailTheme(density: .comfortable)
}

extension EnvironmentValues {
    package var designPalette: SeedPalette? {
        get { mailTheme.palette }
        set { mailTheme.palette = newValue }
    }
}

extension Text {
    func replacingStyle(with role: SystemStyle<some ShapeStyle>) -> Text {
        role.replacement.map { foregroundStyle($0) } ?? self
    }
}

extension View {
    package func paletteSurface() -> some View {
        modifier(PaletteSurface())
    }

    package func separatorOutline(in shape: some InsettableShape) -> some View {
        overlay(SeparatorOutline(shape: shape))
    }
}

struct FloatingSurface<Outline: InsettableShape>: View {
    let shape: Outline
    @Environment(\.mailTheme) private var theme

    var body: some View {
        shape.fill(.regularMaterial)
            .overlay { shape.fill(theme.colors.floating.backing) }
            .separatorOutline(in: shape)
    }
}

private struct SeparatorOutline<Outline: InsettableShape>: View {
    let shape: Outline
    @Environment(\.mailTheme) private var theme

    var body: some View {
        shape.strokeBorder(theme.colors.separator).allowsHitTesting(false)
    }
}

private struct PaletteSurface: ViewModifier {
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        let colors = environment.mailTheme.colors
        let contrast = environment.colorSchemeContrast
        PaletteInk(content: content, native: colors.palette == nil ? environment : nil)
            .foregroundStyle(colors.text)
            .tint(colors.action.replacement?.color(for: contrast))
            .background(colors.listBackground.color(for: contrast))
    }
}

private struct PaletteInk<Content: View>: View {
    let content: Content
    let native: EnvironmentValues?
    @Environment(\.self) private var inked

    var body: some View {
        content.environment(\.self, native ?? inked)
    }
}
