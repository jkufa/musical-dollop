import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct SeedPaletteSystemTests {
    @Test func systemTableFollowsReduceTransparency() {
        let reduces = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        #expect(PaletteTable.system() == PaletteTable.system(reducesTransparency: reduces))
        #expect(PaletteTable.system() != PaletteTable.system(reducesTransparency: !reduces))
    }

    @Test(arguments: PaletteVariant.all, [nil, false, true])
    func systemTableMatchesDrawnPixels(variant: PaletteVariant, reducesTransparency: Bool?) throws {
        let colors = MailColors()
        let selected = colors.inboxRow(.emphasized)
        let inactive = colors.inboxRow(.unemphasized)
        let command = colors.commandSelection
        let samples: [(token: PaletteToken, style: AnyShapeStyle)] = [
            (.text, AnyShapeStyle(.primary)), (.secondaryText, AnyShapeStyle(.secondary)),
            (.detail, AnyShapeStyle(command.detail)), (.action, AnyShapeStyle(.tint)),
            (.link, AnyShapeStyle(Color(nsColor: .linkColor))),
            (.toastAction, AnyShapeStyle(colors.floating.action)),
            (.cue, AnyShapeStyle(command.outline)), (.selectionFill, AnyShapeStyle(command.fill)),
            (.selectedRow, AnyShapeStyle(selected.fill)), (.selectedRowText, AnyShapeStyle(selected.text)),
            (.selectedRowDetail, AnyShapeStyle(selected.detail)),
            (.inactiveFill, AnyShapeStyle(inactive.fill)), (.inactiveOutline, AnyShapeStyle(inactive.outline)),
            (.navigationFill, AnyShapeStyle(.quaternary)), (.separator, AnyShapeStyle(.separator)),
            (.problem, AnyShapeStyle(colors.problemSymbol)),
            (.window, AnyShapeStyle(Color(nsColor: .windowBackgroundColor))),
        ]
        let side: CGFloat = 20
        let swatches = HStack(spacing: 0) {
            Color.clear.frame(width: side)
            ForEach(samples.indices, id: \.self) { Rectangle().fill(samples[$0].style).frame(width: side) }
            Rectangle().fill(.regularMaterial).frame(width: side)
        }
        let surface = OffscreenSurface(
            swatches.background(Color(nsColor: .controlBackgroundColor))
                .environment(\._colorSchemeContrast, variant.contrast)
                .transformEnvironment(\._accessibilityReduceTransparency) { $0 = reducesTransparency ?? $0 },
            size: CGSize(width: side * CGFloat(samples.count + 2), height: side), dark: variant.scheme == .dark)
        defer { surface.close() }
        let image = try surface.image()
        let table = reducesTransparency.map(PaletteTable.system(reducesTransparency:)) ?? .system()
        let list = table[.list, variant].base
        let tokens = [.list] + samples.map(\.token) + [.material]
        for (index, token) in tokens.enumerated() {
            let drawn = image.color(at: CGPoint(x: side * (CGFloat(index) + 0.5), y: side / 2))
            let expected = SampledColor(table[token, variant].composited(over: list))
            #expect(!drawn.differs(from: expected, by: 2), "\(token): drew \(drawn), listed \(expected)")
        }
    }
}

extension SampledColor {
    fileprivate init(_ color: SRGB) {
        func byte(_ component: Double) -> Int { Int((component * 255).rounded()) }
        self.init(red: byte(color.red), green: byte(color.green), blue: byte(color.blue))
    }
}
