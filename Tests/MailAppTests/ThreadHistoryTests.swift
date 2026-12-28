import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ThreadHistoryTests {
    @Test func foldingAReplyImmediatelyReleasesItsInput() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert("A quick reply")
        try app.press("\u{1b}", 53)
        #expect(app.workspace.folded === editor)
        #expect(editor.bodyView.window == nil)
        try app.press("j", 38)
        #expect(app.workspace.inbox.selected?.id == 2)
        try app.press("k", 40)
        try app.press("r", 15, .command)
        #expect(app.workspace.editor === editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert(".")
        #expect(editor.draft.body == "A quick reply.")
    }

    @Test func longThreadsStartCompactAndKeepIndividualChoices() throws {
        let thread = try #require(SampleMail.work().first)
        let messages = thread.messages[...]
        var history = ThreadHistory()
        #expect(history.showsPreviews(count: 1))
        #expect(history.showsPreviews(count: 2))
        #expect(!history.showsPreviews(count: messages.count))
        history.togglePreviews(count: messages.count)
        #expect(history.showsPreviews(count: messages.count))
        history.toggle(thread.latest.id)
        #expect(!history.allExpanded(messages))
        history.togglePreviews(count: messages.count)
        history.togglePreviews(count: messages.count)
        #expect(history.isExpanded(thread.latest.id))
    }

    @Test func expandAndCollapseAffectOnlyEarlierMessages() throws {
        let thread = try #require(SampleMail.work().first)
        let earlier = thread.messages.dropLast()
        var history = ThreadHistory()
        history.togglePreviews(count: earlier.count)
        history.toggleAll(earlier)
        #expect(history.showsPreviews(count: earlier.count))
        #expect(history.allExpanded(earlier))
        #expect(!history.isExpanded(thread.latest.id))
        let first = try #require(earlier.first)
        history.toggle(first.id)
        #expect(!history.allExpanded(earlier))
        history.toggleAll(earlier)
        #expect(history.allExpanded(earlier))
        history.toggleAll(earlier)
        #expect(earlier.allSatisfy { !history.isExpanded($0.id) })
        #expect(history.showsPreviews(count: earlier.count))
    }

    @Test(arguments: 2...8)
    func onlyOpeningAShortHistoryArrives(count: Int) {
        var history = ThreadHistory()
        #expect(!history.arrives)
        if history.showsPreviews(count: count) {
            history.togglePreviews(count: count)
            #expect(!history.arrives)
        }
        history.togglePreviews(count: count)
        #expect(history.showsPreviews(count: count))
        #expect(history.arrives == (count <= 6))
        history.togglePreviews(count: count)
        #expect(!history.arrives)
    }

    @Test func automaticRevealsBulkChangesAndExpandedMessagesNeverArrive() throws {
        let thread = try #require(SampleMail.work().first)
        let earlier = thread.messages.dropLast()
        let first = try #require(earlier.first)
        var history = ThreadHistory()
        history.togglePreviews(count: earlier.count)
        try #require(history.arrives)
        history.reveal(first.id)
        #expect(!history.arrives)
        history.togglePreviews(count: earlier.count)
        history.togglePreviews(count: earlier.count)
        #expect(history.showsPreviews(count: earlier.count) && !history.arrives)
        history.toggle(first.id)
        history.togglePreviews(count: earlier.count)
        history.togglePreviews(count: earlier.count)
        try #require(history.arrives)
        history.toggleAll(earlier)
        #expect(!history.arrives)
    }

    @Test func openingAShortHistoryLowersItsHeadersAndHidingIsImmediate() async throws {
        let still = try HistoryWindow(earlier: 3, reduceMotion: true)
        defer { still.close() }
        let hidden = try still.history()
        try still.togglePreviews()
        let shown = try still.history()
        #expect(shown != hidden)
        let resting = try #require(try still.firstSenderTop())

        let app = try HistoryWindow(earlier: 3)
        defer { app.close() }
        try app.togglePreviews()
        let height = app.contentHeight
        let arriving = try app.history()
        #expect(arriving != shown && arriving != hidden)
        let start = try #require(try app.firstSenderTop())
        #expect(abs(resting - start - 4) <= 1)
        #expect(height == still.contentHeight)
        try await app.settle(like: still)
        #expect(try app.firstSenderTop() == resting)
        #expect(app.contentHeight == height)
        try app.togglePreviews()
        #expect(try app.history() == hidden)
    }

    @Test func longHistoriesBulkExpansionAndJumpsAreImmediate() throws {
        func matchesReduceMotion(earlier: Int, _ act: (HistoryWindow) throws -> Void) throws {
            let still = try HistoryWindow(earlier: earlier, reduceMotion: true)
            defer { still.close() }
            let app = try HistoryWindow(earlier: earlier)
            defer { app.close() }
            let hidden = try app.history()
            try act(still)
            try act(app)
            let shown = try app.history()
            #expect(shown != hidden)
            #expect(shown == (try still.history()))
        }
        try matchesReduceMotion(earlier: 7) { try $0.togglePreviews() }
        try matchesReduceMotion(earlier: 3) { try $0.toggleAll() }
        try matchesReduceMotion(earlier: 3) { $0.jumpToFocus() }
    }
}

private struct HistoryScene: View {
    let workspace: Workspace
    let thread: MailThread
    let reduceMotion: Bool
    var asks = 0

    var body: some View {
        ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace, asks: asks)
            .environment(\._accessibilityReduceMotion, reduceMotion)
    }
}

@MainActor
private final class HistoryWindow {
    private let window: NSWindow
    private let host: NSHostingView<HistoryScene>
    private let scroll: NSScrollView

    init(earlier: Int, reduceMotion: Bool = false) throws {
        let messages = (1...earlier + 1).map { id in
            MailMessage(
                id: id, sender: "Sender \(id)", address: "sam@example.com", timestamp: "", body: .plain("Note \(id)"))
        }
        let latest = try #require(messages.last)
        let thread = MailThread(
            id: 42, subject: "Plans", preview: "", unread: false, earlier: messages.dropLast(), latest: latest)
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 900),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(
            rootView: HistoryScene(workspace: Workspace(threads: [thread]), thread: thread, reduceMotion: reduceMotion))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        scroll = try #require(Self.views(in: host).lazy.compactMap { $0 as? NSScrollView }.first)
    }

    var contentHeight: CGFloat { scroll.contentView.documentRect.height }

    func close() {
        window.contentView = nil
        window.close()
    }

    func togglePreviews() throws { try press(#require(controls.first)) }
    func toggleAll() throws { try press(#require(controls.last)) }

    func jumpToFocus() {
        let scene = host.rootView
        for message in scene.thread.messages.dropFirst() {
            scene.workspace.session.mail.correctFocus(thread: scene.thread.id, message: message.id, include: false)
        }
        host.rootView = HistoryScene(
            workspace: scene.workspace, thread: scene.thread, reduceMotion: scene.reduceMotion, asks: scene.asks + 1)
        host.layoutSubtreeIfNeeded()
    }

    func history() throws -> Data {
        let button = try #require(controls.first)
        let controlFrame = button.convert(button.bounds, to: host)
        let below = NSRect(
            x: 0, y: controlFrame.maxY + 4, width: host.bounds.width, height: host.bounds.height - controlFrame.maxY - 4
        )
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: below))
        host.cacheDisplay(in: below, to: image)
        return try #require(image.tiffRepresentation)
    }

    func firstSenderTop() throws -> CGFloat? {
        let button = try #require(controls.first)
        let controlFrame = button.convert(button.bounds, to: host)
        let image = try SurfaceImage(host)
        let background = image.color(at: CGPoint(x: 4, y: controlFrame.midY))
        let sender = CGRect(x: controlFrame.minX + 48, y: controlFrame.maxY + 10, width: 60, height: 0.5)
        return stride(from: sender.minY, to: sender.minY + 40, by: 0.5).first { top in
            image.strongestColor(in: sender.offsetBy(dx: 0, dy: top - sender.minY), on: background)
                .differs(from: background)
        }
    }

    func settle(like still: HistoryWindow) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        var turns = 0
        while try history() != still.history(),
            turns < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(10))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
            turns += 1
        }
        #expect(try history() == still.history())
    }

    private var controls: [NSButton] {
        Self.views(in: host).compactMap { $0 as? NSButton }.filter { !($0 is NSPopUpButton) }
            .sorted { $0.convert($0.bounds, to: nil).maxX < $1.convert($1.bounds, to: nil).maxX }
    }

    private func press(_ button: NSButton) {
        button.performClick(nil)
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    private static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views(in: $0) }
    }
}
