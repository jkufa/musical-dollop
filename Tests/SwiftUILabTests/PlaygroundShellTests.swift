import AppKit
import MailApp
import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
@Suite(.serialized)
struct PlaygroundShellTests {
    @Test(arguments: [
        ([], LabScreen.lessons),
        (["--gallery"], .gallery),
        (["--playground"], .playground),
        (["--gallery", "--playground"], .playground),
        (["--playground", "--gallery"], .playground),
        (["--playgrounds", "playground"], .lessons),
    ])
    func argumentsPickOneScreen(arguments: [String], screen: LabScreen) {
        #expect(LabScreen(arguments: ["SwiftUILab"] + arguments) == screen)
    }

    @Test func theSidebarListsEveryPageOnce() {
        #expect(PlaygroundPage.components + PlaygroundPage.foundations == PlaygroundPage.allCases)
    }

    @Test(arguments: PlaygroundPage.allCases)
    func everyPageFitsTheSmallestLabWindow(page: PlaygroundPage) {
        _ = NSApplication.shared
        let playground = DesignPlayground(state: .constant(PlaygroundState(page: page))) {
            Issue.record("Unexpected dismissal")
        }
        let minimum = NSHostingController(rootView: playground).sizeThatFits(in: .zero)
        #expect(minimum.width <= 980)
        #expect(minimum.height <= 620)
        let lab = NSHostingController(rootView: LabWindow(screen: .playground)).sizeThatFits(in: .zero)
        #expect(lab.width <= 980)
        #expect(lab.height <= 620)
    }

    @Test func panesResolveTheirAppearanceAndContrastWithoutChangingTheWindow() async throws {
        let model = PairModel()
        let mounted = mount(ProbePair(model: model))
        defer { mounted.window.close() }
        let windowAppearance = mounted.window.appearance
        let appAppearance = NSApp.appearance
        try await settle(mounted.host)
        #expect(try panes(in: mounted.host) == [Pane(.aqua, .light, .standard), Pane(.darkAqua, .dark, .standard)])

        model.increasedContrast = true
        try await settle(mounted.host)
        #expect(
            try panes(in: mounted.host) == [
                Pane(.aqua, .light, .increased),
                Pane(.darkAqua, .dark, .increased),
            ])

        model.increasedContrast = false
        try await settle(mounted.host)
        #expect(try panes(in: mounted.host) == [Pane(.aqua, .light, .standard), Pane(.darkAqua, .dark, .standard)])
        #expect(mounted.window.appearance == windowAppearance)
        #expect(NSApp.appearance == appAppearance)
    }

    @Test func contrastChangesTheColorsDrawnInBothPanes() async throws {
        let model = PairModel()
        let mounted = mount(ProbePair(model: model))
        defer { mounted.window.close() }
        try await settle(mounted.host)
        let standard = try resolvedOutlines(in: mounted.host)
        model.increasedContrast = true
        try await settle(mounted.host)
        let increased = try resolvedOutlines(in: mounted.host)
        #expect(standard.count == 2)
        #expect(increased.count == 2)
        #expect(zip(standard, increased).allSatisfy { $0 != $1 })
    }

    @Test func panesKeepIncreasedSystemContrastWhenSimulationIsOffOrReset() async throws {
        let model = PairModel()
        model.systemContrast = .increased
        let mounted = mount(ProbePair(model: model))
        defer { mounted.window.close() }
        try await settle(mounted.host)
        let increased = [Pane(.aqua, .light, .increased), Pane(.darkAqua, .dark, .increased)]
        let outlines = try resolvedOutlines(in: mounted.host)
        #expect(try panes(in: mounted.host) == increased)
        #expect(outlines.count == 2)

        for simulated in [true, PlaygroundState().increasedContrast] {
            model.increasedContrast = simulated
            try await settle(mounted.host)
            #expect(try panes(in: mounted.host) == increased)
            #expect(try resolvedOutlines(in: mounted.host) == outlines)
        }

        model.systemContrast = .standard
        try await settle(mounted.host)
        #expect(try panes(in: mounted.host) == [Pane(.aqua, .light, .standard), Pane(.darkAqua, .dark, .standard)])
    }

    @Test func panesFollowDisabledTypeSizeAndMotionSettings() async throws {
        let model = PairModel()
        let mounted = mount(ProbePair(model: model))
        defer { mounted.window.close() }
        try await settle(mounted.host)
        #expect(try probes(in: mounted.host).allSatisfy { $0.isEnabled && $0.typeSize != .accessibility1 })
        model.disabled = true
        model.typeSize = .accessibility1
        model.reduceMotion = true
        try await settle(mounted.host)
        #expect(
            try probes(in: mounted.host).allSatisfy { probe in
                !probe.isEnabled && probe.typeSize == .accessibility1 && probe.reduceMotion
            })
    }

    @Test func panesFollowDensityAndWidth() async throws {
        let model = PairModel()
        let mounted = mount(RowPair(model: model))
        defer { mounted.window.close() }
        try await settle(mounted.host)
        let comfortable = paneSizes(in: mounted.host)
        try #require(comfortable.count == 2)
        #expect(comfortable[0] == comfortable[1])

        model.density = .compact
        try await settle(mounted.host)
        let compact = paneSizes(in: mounted.host)
        #expect(compact[0] == compact[1])
        #expect(compact[0].height < comfortable[0].height)

        model.density = .comfortable
        try await settle(mounted.host)
        #expect(paneSizes(in: mounted.host) == comfortable)

        model.width = 360
        try await settle(mounted.host)
        let narrow = paneSizes(in: mounted.host)
        #expect(narrow[0] == narrow[1])
        #expect(narrow[0].width == 172)
        #expect(narrow[0].height > comfortable[0].height)
    }

    @Test func tabVisitsTheLightPaneThenTheDarkPane() async throws {
        let mounted = mount(FieldPair(), window: KeyWindow.self)
        defer { mounted.window.close() }
        try await settle(mounted.host)
        let fields = mounted.host.descendants.compactMap { $0 as? NSTextField }
        try #require(fields.map(\.placeholderString) == ["Before", "Subject", "Subject", "After"])
        #expect(mounted.window.makeFirstResponder(fields[0]))
        for field in fields.dropFirst() {
            try press("\t", keyCode: 48, in: mounted.window)
            #expect(field.currentEditor() != nil)
        }
        for field in fields.dropLast().reversed() {
            try press("\u{19}", keyCode: 48, modifiers: .shift, in: mounted.window)
            #expect(field.currentEditor() != nil)
        }
    }

    @Test func arrowKeysChangeThePageAndCommandBracketGoesBack() async throws {
        var pages: [PlaygroundPage] = []
        var closed = 0
        let playground = PageRecorder(changed: { pages.append($0) }, close: { closed += 1 })
        let mounted = mount(playground, size: CGSize(width: 978, height: 620), window: KeyWindow.self)
        defer { mounted.window.close() }
        try await settle(mounted.host)
        for _ in PlaygroundPage.allCases.dropFirst() {
            try press("\u{F701}", keyCode: 125, modifiers: [.numericPad, .function], in: mounted.window)
            try await settle(mounted.host)
        }
        #expect(pages == Array(PlaygroundPage.allCases.dropFirst()))
        #expect(closed == 0)
        try press("[", keyCode: 33, modifiers: .command, in: mounted.window)
        #expect(closed == 1)
    }

    @Test func eachPageStartsAtTheTop() async throws {
        var pages: [PlaygroundPage] = []
        let size = CGSize(width: 978, height: 300)
        let playground = PageRecorder(
            changed: { pages.append($0) }, close: { Issue.record("Unexpected dismissal") })
        let mounted = mount(playground, size: size, window: KeyWindow.self)
        defer { mounted.window.close() }
        try await settle(mounted.host)
        let inbox = try pageScroll(in: mounted.host)
        inbox.contentView.scroll(to: CGPoint(x: 0, y: 80))
        try await settle(mounted.host)
        #expect(try pageScroll(in: mounted.host).contentView.bounds.minY == 80)
        try press("\u{F701}", keyCode: 125, modifiers: [.numericPad, .function], in: mounted.window)
        try await settle(mounted.host)
        #expect(pages == [.navigation])
        #expect(try pageScroll(in: mounted.host).contentView.bounds.minY == 0)
    }

    private func press(
        _ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
    ) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    private func pageScroll(in host: NSView) throws -> NSScrollView {
        try #require(
            host.descendants.compactMap { $0 as? NSScrollView }.first { !($0.documentView is NSTableView) })
    }

    private func mount(
        _ view: some View, size: CGSize = CGSize(width: 760, height: 620), window type: NSWindow.Type = NSWindow.self
    ) -> (window: NSWindow, host: NSView) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading))
        let window = type.init(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return (window, host)
    }

    private func settle(_ host: NSView) async throws {
        for _ in 0..<4 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func probes(in host: NSView) throws -> [ProbeView] {
        let probes = host.descendants.compactMap { $0 as? ProbeView }
            .sorted { $0.convert(CGPoint.zero, to: host).x < $1.convert(CGPoint.zero, to: host).x }
        try #require(probes.count == 2)
        return probes
    }

    private func panes(in host: NSView) throws -> [Pane] {
        try probes(in: host).map { probe in
            let appearance = try #require(probe.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]))
            return Pane(appearance, probe.scheme, probe.contrast)
        }
    }

    private func resolvedOutlines(in host: NSView) throws -> [Color.Resolved] {
        try probes(in: host).compactMap(\.outline)
    }

    private func paneSizes(in host: NSView) -> [CGSize] {
        host.descendants.filter { String(describing: type(of: $0)).hasPrefix("NSHostingView") }.map(\.frame.size)
    }
}

private struct Pane: Equatable {
    let appearance: NSAppearance.Name
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    init(_ appearance: NSAppearance.Name, _ scheme: ColorScheme, _ contrast: ColorSchemeContrast) {
        self.appearance = appearance
        self.scheme = scheme
        self.contrast = contrast
    }
}

@MainActor
@Observable
private final class PairModel {
    var systemContrast = ColorSchemeContrast.standard
    var increasedContrast = false
    var disabled = false
    var typeSize = DynamicTypeSize.large
    var reduceMotion = false
    var density = Density.comfortable
    var width: CGFloat = 760
}

private struct ProbePair: View {
    let model: PairModel

    var body: some View {
        AppearancePair(increasedContrast: model.increasedContrast) { Probe().frame(height: 40) }
            .disabled(model.disabled)
            .dynamicTypeSize(model.typeSize)
            .environment(\._accessibilityReduceMotion, model.reduceMotion)
            .environment(\._colorSchemeContrast, model.systemContrast)
    }
}

private struct FieldPair: View {
    var body: some View {
        VStack {
            TextField("Before", text: .constant(""))
            AppearancePair(increasedContrast: false) { TextField("Subject", text: .constant("")) }
            TextField("After", text: .constant(""))
        }
    }
}

private struct PageRecorder: View {
    @State private var state = PlaygroundState()
    let changed: (PlaygroundPage) -> Void
    let close: () -> Void

    var body: some View {
        DesignPlayground(state: $state, close: close).onChange(of: state.page) { changed(state.page) }
    }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}

private struct RowPair: View {
    let model: PairModel

    var body: some View {
        AppearancePair(increasedContrast: model.increasedContrast) {
            VStack(spacing: 0) {
                DesignInboxRow(.long, density: model.density, selection: .emphasized, unread: true)
                Text("Please come through the courtyard on Mercer Street this weekend.")
            }
        }
        .frame(width: model.width)
    }
}

private struct Probe: NSViewRepresentable {
    func makeNSView(context _: Context) -> ProbeView { ProbeView() }

    func updateNSView(_ view: ProbeView, context: Context) {
        let environment = context.environment
        view.scheme = environment.colorScheme
        view.contrast = environment.colorSchemeContrast
        view.isEnabled = environment.isEnabled
        view.typeSize = environment.dynamicTypeSize
        view.reduceMotion = environment.accessibilityReduceMotion
        view.outline = DesignCatalog(density: .comfortable).colors
            .first { $0.name == "commandSelection" }?.colors
            .first { $0.name == "outline" }?.color(environment)?.resolve(in: environment)
    }
}

private final class ProbeView: NSView {
    var scheme = ColorScheme.light
    var contrast = ColorSchemeContrast.standard
    var isEnabled = true
    var typeSize = DynamicTypeSize.large
    var reduceMotion = false
    var outline: Color.Resolved?
}

extension NSView {
    fileprivate var descendants: [NSView] { subviews.flatMap { [$0] + $0.descendants } }
}
