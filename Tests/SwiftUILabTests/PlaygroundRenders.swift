import AppKit
import MailApp
import SwiftUI
import Testing

@testable import SwiftUILab

enum SeedScene: CaseIterable {
    case sageNative, sageTinted, yellow, black

    @MainActor var palette: PaletteEditor {
        var editor = PaletteEditor()
        editor.edit(hex)
        editor.setNeutrals(self == .sageNative ? .native : .tinted)
        return editor
    }

    private var hex: String {
        switch self {
        case .sageNative, .sageTinted: "#808D76"
        case .yellow: "#FFE600"
        case .black: "#000000"
        }
    }
}

@MainActor
@Suite(.serialized)
struct PlaygroundRenders {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["PLAYGROUND_RENDERS"]

    @Test(
        .enabled(if: folder != nil), arguments: PlaygroundPage.allCases,
        [CGSize(width: 1160, height: 760), CGSize(width: 978, height: 620)])
    func writesEachPage(page: PlaygroundPage, size: CGSize) async throws {
        try await render(PlaygroundState(page: page), size: size, name: "\(page)-\(Int(size.width))")
    }

    @Test(.enabled(if: folder != nil), arguments: PlaygroundPage.allCases)
    func writesIncreasedContrast(page: PlaygroundPage) async throws {
        let state = PlaygroundState(page: page, density: .compact, increasedContrast: true)
        try await render(state, size: CGSize(width: 1160, height: 760), name: "\(page)-compact-contrast")
    }

    @Test(
        .enabled(if: folder != nil), arguments: SeedScene.allCases,
        [PlaygroundPage.inbox, .navigation, .feedback, .color, .contrast])
    func writesSeededPages(scene: SeedScene, page: PlaygroundPage) async throws {
        let state = PlaygroundState(page: page, palette: scene.palette)
        try await render(state, size: CGSize(width: 1160, height: 760), name: "\(scene)-\(page)-1160")
        guard page == .contrast || scene == .sageTinted else { return }
        try await render(state, size: CGSize(width: 978, height: 620), name: "\(scene)-\(page)-978")
    }

    @Test(.enabled(if: folder != nil), arguments: [PlaygroundPage.color, .contrast])
    func writesWholePages(page: PlaygroundPage) async throws {
        let state = PlaygroundState(page: page, palette: SeedScene.sageNative.palette)
        try await render(state, size: CGSize(width: 978, height: 2700), name: "whole-\(page)")
    }

    @Test(.enabled(if: folder != nil), arguments: ["#80ZD76", "#808D7680"])
    func writesInvalidHex(text: String) async throws {
        var palette = SeedScene.sageNative.palette
        palette.edit(text)
        palette.commit()
        let state = PlaygroundState(page: .inbox, palette: palette)
        let name = "invalid-\(palette.problem == .format ? "format" : "transparent")"
        try await render(state, size: CGSize(width: 978, height: 620), name: name)
    }

    @Test(.enabled(if: folder != nil), arguments: [SeedScene.sageNative, .sageTinted])
    func writesContrastNeedingAttention(scene: SeedScene) async throws {
        let state = PlaygroundState(page: .contrast, palette: scene.palette, contrastFilter: .attention)
        try await render(state, size: CGSize(width: 978, height: 620), name: "attention-\(scene)")
    }

    @Test(
        .enabled(if: folder != nil),
        arguments: ["detail-inactive", "command-selected", "mailbox", "text-window-secondary", "category-pink"])
    func writesContrastExamples(id: String) async throws {
        var state = PlaygroundState(page: .contrast, palette: SeedScene.sageTinted.palette)
        state.open(try #require(ContrastPair.all.first { $0.id == id }))
        try await render(state, size: CGSize(width: 978, height: 620), name: "example-\(id)")
    }

    private func render(_ state: PlaygroundState, size: CGSize, name: String) async throws {
        let folder = URL(filePath: try #require(Self.folder), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let playground = DesignPlayground(state: .constant(state)) { Issue.record("Unexpected dismissal") }
        let host = NSHostingView(rootView: playground.frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        for _ in 0..<6 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(
            to: folder.appending(path: "\(name).png"))
    }
}
