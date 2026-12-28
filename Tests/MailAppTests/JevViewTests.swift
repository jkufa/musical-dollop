import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct JevViewTests {
    @Test(arguments: [JevField.category, .focus])
    func reviewKeepsTheSuggestionAndFieldIndependent(first: JevField) throws {
        let id = UUID()
        var decisions: [(JevField, Bool)] = []
        func actions(_ suggestion: MailSuggestion) -> JevMessageActions {
            JevMessageActions(
                state: .suggested(id, suggestion), ask: { Issue.record("Unexpected request") },
                review: { proposal, field, approve in
                    #expect(proposal == id)
                    decisions.append((field, approve))
                })
        }
        let both = actions(MailSuggestion(category: "Shopping", removeFromFocus: true))
        #expect(both.requestTitle == nil)
        both.decide(first, approve: true, event: try click(1))
        let second: JevField = first == .category ? .focus : .category
        let remaining = actions(
            MailSuggestion(category: second == .category ? "Shopping" : nil, removeFromFocus: second == .focus))
        remaining.decide(second, approve: true, event: try click(2))
        remaining.decide(first, approve: true, event: nil)
        remaining.decide(second, approve: false, event: nil)
        try #require(decisions.count == 2)
        #expect(decisions[0] == (first, true))
        #expect(decisions[1] == (second, false))
    }

    @Test func manualRequestsAndRetriesAreAvailableOnlyWhenAppropriate() {
        #expect(actions(.ready).requestTitle == "Ask Delight")
        #expect(actions(.requesting).requestTitle == nil)
        #expect(actions(.unchanged).requestTitle == "Ask Delight Again")
        #expect(actions(.failed("You’re offline.")).requestTitle == "Ask Delight Again")
    }

    @Test func suggestionsUseTheSelectedAccountsCategoryAppearance() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let custom = CategoryAppearance(emoji: "📦", color: .green)
        workspace.session.categorySettings.editing = "Shopping"
        try workspace.saveCategory("Shopping", appearance: custom)
        let change = MailSuggestion(category: "Shopping", removeFromFocus: false)
        var resolved: CategoryAppearance?
        let review = JevSuggestionView(actions: actions(.suggested(UUID(), change))) { name in
            let appearance = workspace.appearance(for: name)
            resolved = appearance
            return appearance
        }
        let host = NSHostingController(rootView: review)
        let size = host.sizeThatFits(in: CGSize(width: 500, height: 1_000))
        #expect(size.height > 0)
        #expect(resolved == custom)
        let text = Text(verbatim: "📦\u{00A0}Shopping")
        let ordinary = try pixels(CategoryLabel(name: "Shopping", appearance: custom))
        let highlighted = try pixels(CategoryLabel(name: "Shopping", appearance: custom, highlighted: true))
        #expect(ordinary == (try pixels(text.foregroundStyle(custom.color.label))))
        #expect(highlighted == (try pixels(text)))
        #expect(ordinary != highlighted)
    }

    @Test func narrowReaderWrapsSuggestionsWithoutLosingControls() {
        _ = NSApplication.shared
        let change = MailSuggestion(category: "Conference travel and accommodation", removeFromFocus: true)
        let review = JevSuggestionView(
            actions: actions(.suggested(UUID(), change)), appearance: CategoryAppearance.suggested(for:))
        let host = NSHostingController(rootView: review)
        let wide = host.sizeThatFits(in: CGSize(width: 680, height: 1_000))
        let narrow = host.sizeThatFits(in: CGSize(width: 260, height: 1_000))
        #expect(narrow.width <= 260)
        #expect(narrow.height > wide.height)
        host.rootView = JevSuggestionView(
            actions: actions(.failed("You’re offline. Try again when you’re connected.")),
            appearance: CategoryAppearance.suggested(for:))
        let failure = host.sizeThatFits(in: CGSize(width: 260, height: 1_000))
        #expect(failure.width <= 260)
        #expect(failure.height > 0)
    }

    nonisolated private static let proposal = UUID()
    nonisolated private static let suggestion = JevState.suggested(
        proposal, MailSuggestion(category: "Shopping", removeFromFocus: true))

    @Test(arguments: [.unchanged, .failed("You’re offline."), suggestion])
    func anAnswerFadesInOnceWhenItEndsAVisibleWait(answer: JevState) async throws {
        let still = SuggestionWindow(answer, reduceMotion: true)
        defer { still.close() }
        let app = SuggestionWindow(.requesting)
        defer { app.close() }
        app.show(answer)
        #expect(try app.pixels() != still.pixels())
        try await app.settle(like: still)
        app.show(answer)
        #expect(try app.pixels() == still.pixels())
        app.show(.requesting)
        app.show(answer)
        #expect(try app.pixels() != still.pixels())
    }

    @Test func anAnswerReplacesTheWaitAtOnceWithWorkingButtons() throws {
        var decisions: [JevField] = []
        let app = SuggestionWindow(.requesting) { decisions.append($0) }
        defer { app.close() }
        try #require(app.spinners == 1)
        app.show(Self.suggestion)
        #expect(app.spinners == 0)
        let fading = try app.pixels()
        let buttons = app.buttons
        #expect(
            buttons.map(\.label) == [
                "Approve. Categorize this conversation as Shopping",
                "Dismiss. Categorize this conversation as Shopping",
                "Approve. Remove this message from Focus", "Dismiss. Remove this message from Focus",
            ])
        for button in buttons { #expect(button.press()) }
        #expect(decisions == [.category, .category, .focus, .focus])
        #expect(try app.pixels() == fading)
    }

    @Test func answersNobodyWasWatchingForAppearAtRest() throws {
        let settled = try SuggestionWindow.atRest(Self.suggestion)
        let saved = SuggestionWindow(Self.suggestion)
        defer { saved.close() }
        #expect(try saved.pixels() == settled)
        let remaining = JevState.suggested(Self.proposal, MailSuggestion(category: nil, removeFromFocus: true))
        saved.show(remaining)
        #expect(try saved.pixels() == SuggestionWindow.atRest(remaining))
        saved.show(.ready)
        saved.show(Self.suggestion)
        #expect(try saved.pixels() == settled)

        let quiet = SuggestionWindow(.requesting)
        defer { quiet.close() }
        quiet.show(.ready)
        quiet.show(Self.suggestion)
        #expect(try quiet.pixels() == settled)
    }

    @Test func reduceMotionShowsTheAnswerAtRest() throws {
        let app = SuggestionWindow(.requesting, reduceMotion: true)
        defer { app.close() }
        app.show(Self.suggestion)
        #expect(try app.pixels() == SuggestionWindow.atRest(Self.suggestion))
    }

    private func pixels(_ label: some View) throws -> Data {
        let inheritedRowForeground = Color.red
        let renderer = ImageRenderer(content: label.foregroundStyle(inheritedRowForeground))
        return try #require(renderer.nsImage?.tiffRepresentation)
    }

    private func actions(_ state: JevState) -> JevMessageActions {
        JevMessageActions(
            state: state, ask: { Issue.record("Unexpected request") },
            review: { _, _, _ in Issue.record("Unexpected review") })
    }

    private func click(_ count: Int) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: count, clickCount: count, pressure: 0))
    }
}

private struct SuggestionScene: View {
    let state: JevState
    let reduceMotion: Bool
    let review: ((JevField) -> Void)?

    var body: some View {
        let actions = JevMessageActions(
            state: state, ask: { Issue.record("Unexpected request") }, review: { _, field, _ in review?(field) })
        JevSuggestionView(actions: actions, appearance: CategoryAppearance.suggested(for:))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\._accessibilityReduceMotion, reduceMotion)
            .environment(\.accessibilityEnabled, true)
    }
}

@MainActor
private struct AccessibleButton {
    let element: AnyObject

    var label: String? { element.accessibilityLabel?() }

    func press() -> Bool { element.accessibilityPerformPress?() == true }
}

@MainActor
private final class SuggestionWindow {
    private let window: NSWindow
    private let host: NSHostingView<SuggestionScene>

    init(_ state: JevState, reduceMotion: Bool = false, review: ((JevField) -> Void)? = nil) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 160),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: SuggestionScene(state: state, reduceMotion: reduceMotion, review: review))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    static func atRest(_ state: JevState) throws -> Data {
        let app = SuggestionWindow(state, reduceMotion: true)
        defer { app.close() }
        return try app.pixels()
    }

    var buttons: [AccessibleButton] { Self.buttons(in: host) }
    var spinners: Int { views.count { $0 is NSProgressIndicator } }
    private var views: [NSView] { Self.views(in: host) }

    func close() {
        window.contentView = nil
        window.close()
    }

    func show(_ state: JevState) {
        let scene = host.rootView
        host.rootView = SuggestionScene(state: state, reduceMotion: scene.reduceMotion, review: scene.review)
        host.layoutSubtreeIfNeeded()
    }

    func pixels() throws -> Data {
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    func settle(like still: SuggestionWindow) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        var turns = 0
        while try pixels() != still.pixels(),
            turns < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(10))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
            turns += 1
        }
        #expect(try pixels() == still.pixels())
    }

    private static func buttons(in element: AnyObject) -> [AccessibleButton] {
        let children = element.accessibilityChildren?() ?? []
        let button = element.accessibilityRole?() == .button ? [AccessibleButton(element: element)] : []
        return button + children.flatMap { buttons(in: $0 as AnyObject) }
    }

    private static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views(in: $0) }
    }
}
