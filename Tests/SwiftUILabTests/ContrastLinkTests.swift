import AppKit
import MailApp
import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
@Suite(.serialized, .restartsStoppedRunLoop)
struct ContrastLinkTests {
    private static func customized(page: PlaygroundPage = .contrast) -> PlaygroundState {
        PlaygroundState(
            page: page, density: .compact, mail: .long, listFocused: false, unread: [], command: .travel,
            filtering: true, section: .travel, category: CategoryAppearance.suggested(for: "Family"), toasts: [])
    }

    @Test(arguments: ContrastPair.all)
    func openingAPairKeepsEveryChoice(pair: ContrastPair) {
        var state = Self.customized()
        state.open(pair)
        #expect(state.page == pair.example.page)
        #expect(state.pair == pair)
        state.pair = nil
        #expect(state == Self.customized(page: pair.example.page))

        state.open(pair)
        state.page = .contrast
        #expect(state == Self.customized())
    }

    @Test(arguments: ContrastScene.allCases, [ColorSchemeContrast.standard, .increased])
    func everyLinkDrawsItsOwnColorsInBothPanes(scene: ContrastScene, contrast: ColorSchemeContrast) async throws {
        let editor = scene.palette
        for pair in ContrastPair.all where pair.contrasts.contains(contrast) {
            await Task.yield()
            let results = [ColorScheme.light, .dark].compactMap { scheme in
                editor.report.results(PaletteVariant(scheme, contrast)).first { $0.pair == pair }
            }
            let panes = try specimen(pair, palette: editor.palette, increasedContrast: contrast == .increased)
            try #require(results.count == 2 && panes.count == 2)
            for (result, pane) in zip(results, panes) {
                let context: Comment = "\(result.id): \(result.foreground.hex) on \(result.background.hex)"
                #expect(pane.count(near: result.background, within: result.isEstimate ? 8 : 3) > 0, context)
                #expect(pane.count(near: result.foreground, within: pair.use == .text ? 24 : 8) > 0, context)
            }
        }
    }

    @Test(arguments: ContrastScene.allCases)
    func secondaryTextInAWindowIsDrawnInItsOwnColor(scene: ContrastScene) throws {
        let blendedEdgePixels = 500
        let editor = scene.palette
        let pair = try #require(ContrastPair.all.first { $0.id == "text-window-secondary" })
        let panes = try specimen(pair, palette: editor.palette, increasedContrast: false)
        try #require(panes.count == 2)
        for (scheme, pane) in zip([ColorScheme.light, .dark], panes) {
            let results = editor.report.results(PaletteVariant(scheme, .standard))
            let result = try #require(results.first { $0.pair == pair })
            #expect(
                pane.count(near: result.foreground, within: 4) > blendedEdgePixels,
                "\(result.id): \(result.foreground.hex) in \(pane)")
        }
    }

    @Test func aLinkOpensItsExampleAtTheTopAndCanBeClosed() async throws {
        let window = PlaygroundWindow(Self.customized(), height: 620)
        defer { window.close() }
        window.showTransparentlyOffscreen()
        try await window.settle()
        let toast = try #require(ContrastPair.all.first { $0.id == "link-toast" })
        window.model.state.open(toast)
        try await window.settle()
        let page = try window.pageScroll
        #expect(page.contentView.bounds.minY == 0)
        let opened = window.panes
        try #require(opened.count == 10)
        #expect(page.documentVisibleRect.contains(opened[1].convert(opened[1].bounds, to: page.documentView)))

        window.model.state.increasedContrast = true
        try await window.settle()
        let pane = try #require(window.panes.first)
        let example = NSHostingView(rootView: DesignToast("Settled", action: "Undo settle") { () }).fittingSize
        let padding = (pane.bounds.height - example.height) / 2
        let dismiss = CGPoint(x: padding + example.width - 28, y: pane.bounds.midY)
        try window.click(dismiss, in: pane)
        try await window.settle()
        #expect(window.panes.count == 8)
        var expected = Self.customized(page: .feedback)
        expected.increasedContrast = true
        #expect(window.model.state == expected)
    }

    private func specimen(
        _ pair: ContrastPair, palette: SeedPalette?, increasedContrast: Bool
    ) throws -> [PanePixels] {
        _ = NSApplication.shared
        let size = CGSize(width: 720, height: 260)
        let content = ContrastSpecimen(
            pair: pair, density: .comfortable, increasedContrast: increasedContrast, close: { () }
        )
        .environment(\.designPalette, palette)
        .environment(\._colorSchemeContrast, increasedContrast ? .increased : .standard)
        .environment(\._accessibilityReduceMotion, true)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top))
        let window = RetinaWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.colorSpace = .sRGB
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        for _ in 0..<2 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
        return try host.appearancePanes.map(PanePixels.init)
    }
}

private final class RetinaWindow: NSWindow {
    static let scale: CGFloat = 2

    override var backingScaleFactor: CGFloat { Self.scale }
}

@MainActor
private struct PanePixels: @MainActor CustomStringConvertible {
    private let counts: [Int: Int]
    private let size: CGSize

    init(_ view: NSView) throws {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.bitmapData)
        let samples = bitmap.samplesPerPixel
        try #require(bitmap.bitsPerSample == 8 && samples >= 3 && !bitmap.isPlanar)
        try #require(CGFloat(bitmap.pixelsWide) == view.bounds.width * RetinaWindow.scale)
        size = view.bounds.size
        let width = bitmap.pixelsWide
        let stride = bitmap.bytesPerRow
        counts = (0..<bitmap.pixelsHigh).reduce(into: [:]) { counts, row in
            let start = data.advanced(by: row * stride)
            var runStart = 0
            var previous = -1
            for column in 0..<width {
                let pixel = start.advanced(by: column * samples)
                let color = Int(pixel[0]) << 16 | Int(pixel[1]) << 8 | Int(pixel[2])
                if color != previous {
                    if column > runStart { counts[previous, default: 0] += column - runStart }
                    previous = color
                    runStart = column
                }
            }
            counts[previous, default: 0] += width - runStart
        }
    }

    var description: String {
        let common = counts.sorted { $0.value > $1.value }.prefix(6).map { color, count in
            "\(SRGB(red: UInt8(color >> 16), green: UInt8(color >> 8 & 255), blue: UInt8(color & 255)).hex) × \(count)"
        }
        return "\(size.width) × \(size.height) pt pane, mostly \(common.joined(separator: ", "))"
    }

    func count(near color: SRGB, within tolerance: Int) -> Int {
        let target = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        return counts.reduce(0) { total, entry in
            let drawn = [entry.key >> 16, entry.key >> 8 & 255, entry.key & 255]
            return zip(drawn, target).allSatisfy { abs($0 - $1) <= tolerance } ? total + entry.value : total
        }
    }
}
