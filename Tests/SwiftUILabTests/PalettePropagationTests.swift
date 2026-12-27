import AppKit
import MailApp
import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
@Suite(.serialized)
struct PalettePropagationTests {
    @Test(arguments: NeutralStyle.allCases, [false, true])
    func bothPanesFollowTheSeedAndReturnToTheirOriginalPixels(
        neutrals: NeutralStyle, increasedContrast: Bool
    ) async throws {
        let pair = MountedPair(increasedContrast: increasedContrast)
        defer { pair.close() }
        try await pair.settle()
        let hosts = pair.panes
        try #require(hosts.count == 2)
        let original = try pair.images()
        let frames = hosts.map(\.frame)
        let system = PaletteTable.system()
        var images: [[Data]] = []
        for hex in ["#808D76", "#FFE600", "#39FF14"] {
            pair.model.palette = SeedPalette(seed: try SRGB(hex: hex), neutrals: neutrals, system: system)
            try await pair.settle()
            #expect(pair.panes == hosts)
            #expect(hosts.map(\.frame) == frames)
            images.append(try pair.images())
        }
        for pane in hosts.indices {
            let seeded = images.map { image in image[pane] }
            #expect(Set(seeded).count == images.count)
            #expect(!seeded.contains(original[pane]))
        }
        pair.model.palette = nil
        try await pair.settle()
        #expect(pair.panes == hosts)
        #expect(try pair.images() == original)
    }

    @Test func eachPaneDrawsItsOwnListColor() async throws {
        let pair = MountedPair(increasedContrast: false)
        defer { pair.close() }
        let palette = SeedPalette(seed: try SRGB(hex: "#808D76"), neutrals: .tinted, system: .system())
        pair.model.palette = palette
        try await pair.settle()
        let drawn = try pair.panes.map(pair.corner)
        let expected = [ColorScheme.light, .dark].map { scheme in
            palette.table[.list, PaletteVariant(scheme, .standard)].base.hex
        }
        #expect(drawn == expected)
        #expect(drawn[0] != drawn[1])
    }

    @Test(arguments: [0, 1])
    func changingTheSeedKeepsTheFieldBeingEdited(pane: Int) async throws {
        let pair = MountedPair(increasedContrast: false)
        defer { pair.close() }
        try await pair.settle()
        let fields = pair.fields
        try #require(fields.count == 2)
        #expect(pair.window.makeFirstResponder(fields[pane]))
        let editor = try #require(fields[pane].currentEditor())
        editor.string = "Lunch"
        editor.selectedRange = NSRange(location: 2, length: 1)
        let system = PaletteTable.system()
        let palettes: [SeedPalette?] =
            [
                SeedPalette(seed: try SRGB(hex: "#808D76"), neutrals: .native, system: system),
                SeedPalette(seed: try SRGB(hex: "#FFE600"), neutrals: .tinted, system: system), nil,
            ]
        for palette in palettes {
            let before = try pair.images()
            pair.model.palette = palette
            pair.layout()
            #expect(try pair.images() != before)
            #expect(pair.fields == fields)
            #expect(fields[pane].currentEditor() === editor)
            #expect(editor.string == "Lunch")
            #expect(editor.selectedRange == NSRange(location: 2, length: 1))
        }
    }
}

@MainActor
@Observable
private final class PaletteModel {
    var palette: SeedPalette?
    let increasedContrast: Bool

    init(increasedContrast: Bool) {
        self.increasedContrast = increasedContrast
    }
}

private struct PalettePair: View {
    let model: PaletteModel

    var body: some View {
        AppearancePair(increasedContrast: model.increasedContrast) {
            VStack(spacing: 8) {
                DesignInboxRow(.conversation, density: .comfortable, selection: .emphasized, unread: true)
                DesignCommandRow(
                    .settle, selected: true, appearance: .suggested(for: "Travel"), action: { () }
                )
                DesignActions()
                DesignProblem("Try again")
                SubjectField()
            }
            .padding(12)
        }
        .environment(\.designPalette, model.palette)
        .frame(width: 720)
    }
}

private struct SubjectField: View {
    @State private var text = "Subject"

    var body: some View { TextField("Subject", text: $text) }
}

private final class PaletteWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}

@MainActor
private final class MountedPair {
    let model: PaletteModel
    let window: NSWindow
    private let host: NSView

    init(increasedContrast: Bool) {
        _ = NSApplication.shared
        let size = CGSize(width: 720, height: 420)
        model = PaletteModel(increasedContrast: increasedContrast)
        host = NSHostingView(
            rootView: PalettePair(model: model).frame(width: size.width, height: size.height, alignment: .top))
        window = PaletteWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.colorSpace = .sRGB
        window.contentView = host
    }

    var panes: [NSView] {
        descendants(of: host).filter { String(describing: type(of: $0)).hasPrefix("NSHostingView") }
            .sorted { $0.convert(CGPoint.zero, to: host).x < $1.convert(CGPoint.zero, to: host).x }
    }

    var fields: [NSTextField] {
        panes.flatMap { pane in descendants(of: pane).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
    }

    func images() throws -> [Data] {
        try panes.map { pane in try #require(try bitmap(of: pane).tiffRepresentation) }
    }

    func corner(of pane: NSView) throws -> String {
        let bitmap = try bitmap(of: pane)
        var bytes = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&bytes, atX: bitmap.pixelsWide / 2, y: 4)
        return SRGB(red: UInt8(bytes[0]), green: UInt8(bytes[1]), blue: UInt8(bytes[2])).hex
    }

    func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func settle() async throws {
        for _ in 0..<5 {
            layout()
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
