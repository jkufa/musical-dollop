import AppKit
import SwiftUI
import Testing

@testable import MailApp
@testable import SwiftUILab

@MainActor
@Suite(.serialized, .restartsStoppedRunLoop)
struct PalettePlaygroundTests {
    @Test(arguments: [PlaygroundPage.inbox, .navigation, .feedback, .color])
    func clearingTheSeedRestoresTheOriginalPixels(page: PlaygroundPage) async throws {
        let initial = PlaygroundState(page: page, density: .compact, mail: .replies, command: .travel)
        let window = PlaygroundWindow(initial)
        defer { window.close() }
        try await window.settle()
        let original = try window.appearancePixels()

        var seeded: [[[Data]]] = []
        for (preset, neutrals) in [(SeedPreset.favorites[0], NeutralStyle.tinted), (SeedPreset.extremes[0], .native)] {
            window.model.state.palette.choose(preset.color)
            window.model.state.palette.setNeutrals(neutrals)
            try await window.settle()
            seeded.append(try window.appearancePixels())
        }
        for pane in 0..<2 { #expect(Set([original[pane], seeded[0][pane], seeded[1][pane]]).count == 3) }

        window.model.state.palette.useSystemColors()
        try await window.settle()
        #expect(try window.appearancePixels() == original)
        #expect(window.model.state == initial)
    }

    @Test func typingInTheFieldPreviewsCommitsAndReportsProblems() async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .inbox), height: 620)
        defer { window.close() }
        window.showTransparentlyOffscreen()
        try await window.settle()
        let field = try window.hexField
        let panes = window.panes
        let paneFrames = window.paneFrames
        try #require(panes.count == 4)

        try type("#808D76", in: field, of: window)
        #expect(window.model.state.palette.seed?.hex == "#808D76")

        try type("#80Z", in: field, of: window)
        #expect(window.model.state.palette.problem == nil)
        try window.press(.return, code: 36)
        window.layout()
        #expect(window.model.state.palette.problem == .format)
        #expect(window.model.state.palette.seed?.hex == "#808D76")
        #expect(field.stringValue == "#80Z")
        #expect(window.panes == panes)
        #expect(window.paneFrames == paneFrames)

        try type("#abc", in: field, of: window)
        #expect(window.model.state.palette.problem == nil)
        #expect(window.model.state.palette.seed?.hex == "#808D76")
        window.window.makeFirstResponder(nil)
        window.layout()
        #expect(window.model.state.palette.seed?.hex == "#AABBCC")
        #expect(field.stringValue == "#AABBCC")
    }

    @Test func choosingAPresetWhileEditingReplacesTheText() async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .spacing), height: 620)
        defer { window.close() }
        window.showTransparentlyOffscreen()
        try await window.settle()
        let field = try window.hexField
        try type("#12", in: field, of: window)
        window.model.state.palette.choose(SeedPreset.extremes[0].color)
        window.layout()
        window.window.makeFirstResponder(nil)
        window.layout()
        #expect(field.stringValue == SeedPreset.extremes[0].color.hex)
        #expect(window.model.state.palette.seed == SeedPreset.extremes[0].color)
    }

    @Test func theColorWellSetsAnOpaqueSeed() async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .inbox), height: 620)
        defer { window.close() }
        try await window.settle()
        let well = try #require(window.host.descendants.compactMap { $0 as? NSColorWell }.first)
        well.color = NSColor(SeedPreset.favorites[1].color.swatch.opacity(0.5))
        well.sendAction(well.action, to: well.target)
        try await window.settle()
        #expect(window.model.state.palette.seed == SeedPreset.favorites[1].color)
        #expect(try window.hexField.stringValue == SeedPreset.favorites[1].color.hex)
    }

    @Test func systemColorChangesRefreshTheOpenPlayground() async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .spacing), height: 620)
        defer { window.close() }
        try await window.settle()
        window.model.state.palette.choose(SeedPreset.favorites[0].color)
        let current = window.model.state
        window.model.state.palette.follow(SystemColors(PaletteTable([:])))
        #expect(window.model.state != current)
        NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
        try await window.settle()
        #expect(window.model.state == current)
    }

    @Test func aRowsButtonOpensItsExample() async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .contrast, contrastFilter: .attention), height: 620)
        defer { window.close() }
        try await window.settle()
        let button = try #require(window.pageScroll.descendants.compactMap { $0 as? NSButton }.first)
        button.performClick(nil)
        try await window.settle()
        let rows = ContrastGroup.all(in: window.model.state.palette.report, contrast: .standard, filter: .attention)
        let pair = try #require(rows.first?.rows.first?.pair)
        #expect(window.model.state.page == pair.example.page)
        #expect(window.model.state.pair == pair)
    }

    @Test(arguments: PlaygroundPage.allCases)
    func seededPagesFitTheSmallestWindow(page: PlaygroundPage) {
        _ = NSApplication.shared
        var state = PlaygroundState(page: page)
        state.palette.choose(SeedPreset.extremes[0].color)
        state.palette.edit("#808D7680")
        state.palette.commit()
        let playground = DesignPlayground(state: .constant(state)) { Issue.record("Unexpected dismissal") }
        let minimum = NSHostingController(rootView: playground).sizeThatFits(in: .zero)
        #expect(minimum.width <= 978)
        #expect(minimum.height <= 620)
    }

    private func type(_ text: String, in field: NSTextField, of window: PlaygroundWindow) throws {
        try #require(window.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        window.layout()
    }
}

extension PlaygroundWindow {
    fileprivate func appearancePixels() throws -> [[Data]] {
        let pixels = try panes.map(pixels(of:))
        return [0, 1].map { side in stride(from: side, to: pixels.count, by: 2).map { pixels[$0] } }
    }

    var hexField: NSTextField {
        get throws {
            try #require(host.descendants.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "#808D76" })
        }
    }

    var pageScroll: NSScrollView {
        get throws {
            try #require(
                host.descendants.compactMap { $0 as? NSScrollView }.first { !($0.documentView is NSTableView) })
        }
    }
}

extension NSView {
    fileprivate var descendants: [NSView] { subviews.flatMap { [$0] + $0.descendants } }
}
