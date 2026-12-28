import AppKit
import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReadingPlaceTests {
    nonisolated static let wide = CGSize(width: 1220, height: 780)
    nonisolated static let narrow = CGSize(width: 910, height: 578)
    private static let changesWhileReplying: [MailCommand] = [
        .reply, .fold, .reply, .space(.personal), .space(.work), .zen, .zen,
    ]

    @Test(arguments: [false, true], [wide, narrow])
    func aReplyLeavesAShortMessageWhereItWas(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion)
        defer { app.close() }
        let subject = try #require(try app.subjectTop())
        let before = try app.textAboveReply()
        for (step, key) in [("open", "r"), ("fold", "\u{1b}"), ("resume", "r")] {
            try app.press(key)
            for frame in 0..<25 {
                #expect(try app.subjectTop() == subject, "\(step), frame \(frame), offset \(app.offset)")
                try await app.nextFrame()
            }
            try await app.settle()
            #expect(app.offset == 0)
            #expect(try app.textAboveReply() == before, "\(step)")
        }
    }

    @Test(arguments: [false, true], [wide, narrow])
    func theEndStaysInViewThroughAReply(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion, threads: [.long(markedLine: 59)])
        defer { app.close() }
        app.scroll(to: app.end)
        try #require(try app.markTop() != nil)
        let workspace = app.workspace
        let steps: [(String, () throws -> Void)] = [
            ("open", { try app.press("r") }), ("fold", { try app.press("\u{1b}") }),
            ("resume", { try app.press("r") }), ("enter Zen", { workspace.run(.zen) }),
            ("leave Zen", { workspace.run(.zen) }), ("Personal", { workspace.run(.space(.personal)) }),
            ("Work", { workspace.run(.space(.work)) }),
            ("write", { workspace.editor?.draft.body = "See you at ten." }), ("send", { workspace.send() }),
            ("undo", { workspace.run(.undoSend) }),
        ]
        for (step, act) in steps {
            try act()
            try await app.settle()
            guard workspace.space == .work, step != "send" else { continue }
            #expect(abs(app.offset - app.end) <= 1, "\(step), offset \(app.offset) of \(app.end)")
            #expect(try app.markTop() != nil, "\(step)")
        }
        app.scroll(to: app.end - 60)
        let place = try #require(try app.markTop())
        for key in ["\u{1b}", "r"] {
            try app.press(key)
            try await app.settle()
            #expect(app.offset <= app.end)
        }
        #expect(try app.markTop() == place)
    }

    @Test(arguments: [false, true], [wide, narrow])
    func aPlaceInTheMiddleSurvivesEveryChange(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion, threads: [.long(markedLine: 30)])
        defer { app.close() }
        let place = try app.bringMarkIntoView()
        let workspace = app.workspace
        let steps: [(String, () throws -> Void)] = [
            ("open", { try app.press("r") }), ("fold", { try app.press("\u{1b}") }),
            ("resume", { try app.press("r") }), ("enter Zen", { workspace.run(.zen) }),
            ("leave Zen", { workspace.run(.zen) }), ("Personal", { workspace.run(.space(.personal)) }),
            ("Work", { workspace.run(.space(.work)) }), ("fold again", { try app.press("\u{1b}") }),
            ("reply", { try app.press("r") }),
        ]
        for (step, act) in steps {
            try act()
            try await app.settle()
            guard workspace.space == .work else { continue }
            let top = try #require(try app.markTop(), "\(step), offset \(app.offset) of \(app.end)")
            #expect(abs(top - place) <= (workspace.zen ? 24 : 0.5), "\(step)")
        }
        workspace.editor?.draft.body = "See you at ten."
        workspace.send()
        try await app.settle()
        try #require(workspace.inbox.selected?.id == 2)
        #expect(app.offset == 0)
        workspace.run(.undoSend)
        try await app.settle()
        try #require(workspace.editor?.threadID == 1)
        #expect(try app.markTop() == place)
    }

    @Test func returningToASpaceNeverShowsAnotherPlaceFirst() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30)])
        defer { app.close() }
        let place = try app.bringMarkIntoView()
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        for _ in 0..<5 {
            try await app.nextFrame()
            #expect(try app.markTop() == place)
        }
    }

    @Test func scrollingAndSelectingAnotherConversationStartAfresh() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30)])
        defer { app.close() }
        _ = try app.bringMarkIntoView()
        app.workspace.run(.zen)
        try await app.settle()
        let chosen = app.offset - 400
        app.scroll(to: chosen)
        try await app.settle()
        #expect(app.offset == chosen)
        app.workspace.run(.zen)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(app.offset > 0)
        #expect(try app.markTop() == nil)

        app.workspace.run(.next)
        try await app.settle()
        #expect(app.offset == 0)
        app.workspace.run(.previous)
        try await app.settle()
        #expect(app.offset == 0)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(app.offset == 0)
    }

    @Test func aLiveScrollIsLeftAlone() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 59)])
        defer { app.close() }
        app.scroll(to: app.end)
        let (scroll, offset) = (try app.scroll, app.offset)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        try app.press("r")
        try await app.settle()
        #expect(app.offset == offset)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try await app.settle()
        #expect(app.offset == offset)
    }

    @Test func anExpandedEarlierMessageKeepsItsPlace() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, earlier: 12)])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        for command in [MailCommand.reply, .fold, .zen, .zen, .space(.personal), .space(.work)] {
            app.workspace.run(command)
            try await app.settle { app.workspace.space == .personal || (try? app.markTop()) != nil }
            guard app.workspace.space == .work else { continue }
            #expect(try abs(#require(app.markTop()) - place) <= (app.workspace.zen ? 24 : 0.5), "\(command)")
        }
    }

    @Test(arguments: [wide, narrow])
    func aLongHTMLMessageKeepsItsPlace(size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, threads: [.longHTML])
        defer { app.close() }
        try await app.settle { app.end > 3_000 }
        app.scroll(to: try await app.markTopFromPage() - 100)
        let place = try await app.markTopFromPage()
        try #require(abs(place - 100) < 1)
        for command in Self.changesWhileReplying {
            let height = app.end
            app.workspace.run(command)
            try await app.settle { command != .zen || app.end != height }
            guard app.workspace.space == .work else { continue }
            try await app.settle { app.end > 3_000 }
            let top = try await app.markTopFromPage()
            #expect(abs(top - place) <= (app.workspace.zen ? 48 : 0.5), "\(command)")
        }
        app.scroll(to: app.end)
        for command in Self.changesWhileReplying {
            let height = app.end
            app.workspace.run(command)
            try await app.settle { command != .zen || app.end != height }
            guard app.workspace.space == .work else { continue }
            try await app.settle { app.end > 3_000 }
            #expect(abs(app.offset - app.end) <= 1, "\(command), offset \(app.offset) of \(app.end)")
        }
    }

    @Test func onlyRecentPlacesAreKept() throws {
        func conversation(_ id: Int, latest: Int = 1) -> ReadingPlaces.Conversation {
            ReadingPlaces.Conversation(thread: id, latest: latest, focusTarget: nil)
        }
        let place = ReadingPlace(message: 1, offset: 50, in: CGRect(x: 0, y: 0, width: 100, height: 200))
        var places = ReadingPlaces()
        for id in 1...50 {
            places.save(.init(conversation: conversation(id), place: place, history: ThreadHistory()))
            places.save(.init(conversation: conversation(id), place: place, history: ThreadHistory()))
        }
        #expect(places.saved.map(\.conversation.thread) == Array(31...50))
        #expect(places.reopen(conversation(1), replying: true) == nil)
        #expect(places.reopen(conversation(50), replying: true)?.place == place)
        #expect(places.reopen(conversation(50), replying: false)?.place == place)
        #expect(places.reopen(conversation(50, latest: 2), replying: true) == nil)
        #expect(places.reopen(conversation(49), replying: false) == nil)
        #expect(places.reopen(conversation(49), replying: true) == nil)
    }
}

extension MailThread {
    private static let sentence = "We can compare the paper samples in the gallery and hang them in the morning light. "

    private static func proseThenShortLines(markedLine: Int?) -> [String] {
        (0..<60).map { line in
            line == markedLine
                ? ReadingWindow.mark : "\(line). " + String(repeating: sentence, count: line < 30 ? 4 : 0)
        }
    }

    fileprivate static func long(markedLine: Int, earlier: Int = 0) -> MailThread {
        let messages = (0...earlier).map { id in
            let marked = earlier == 0 || id == 8 ? markedLine : nil
            return MailMessage(
                id: id, sender: "Ari", address: "ari@example.com", timestamp: "",
                body: .plain(
                    marked != nil || id % 3 == 0
                        ? proseThenShortLines(markedLine: marked).joined(separator: "\n\n") : "Note"))
        }
        return MailThread(
            id: 1, subject: "Paper", preview: "", unread: false, earlier: messages.dropLast(),
            latest: messages[earlier])
    }

    fileprivate static var longHTML: MailThread {
        let body = proseThenShortLines(markedLine: 30).map { line in
            line == ReadingWindow.mark
                ? "<p id=\"mark\">Mark</p>" : "<p>\(line)</p>"
        }
        return MailThread(
            id: 1, subject: "Paper", preview: "", unread: false,
            latest: MailMessage(
                id: 1, sender: "Ari", address: "ari@example.com", timestamp: "", body: .html(body.joined())))
    }
}

@MainActor
private final class ReadingWindow {
    nonisolated static let mark = String(repeating: "█", count: 12)
    let app: TestWindow
    var workspace: Workspace { app.workspace }
    private let size: CGSize
    private let toolbar: CGFloat = 49

    init(size: CGSize, reduceMotion: Bool = false, threads: [MailThread]? = nil) async throws {
        self.size = size
        let next = MailThread(
            id: 2, subject: "Next", preview: "", unread: false,
            latest: MailMessage(id: 1, sender: "Sam", address: "sam@example.com", timestamp: "", body: .plain("Hello")))
        app = TestWindow(
            workspace: threads.map { Workspace(threads: $0 + [next]) } ?? Workspace(), reduceMotion: reduceMotion)
        app.window.setContentSize(size)
        try await settle()
    }

    func close() { app.close() }

    var scroll: NSScrollView {
        get throws {
            func scrolls(in view: NSView) -> [NSScrollView] {
                view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrolls(in: $0) }
            }
            return try #require(
                scrolls(in: app.host).first { scroll in
                    let frame = app.host.convert(scroll.bounds, from: scroll)
                    return frame.minY == toolbar && abs(frame.maxX - size.width) < 1
                })
        }
    }
    var offset: CGFloat { (try? scroll.contentView.bounds.minY) ?? -1 }
    var end: CGFloat {
        guard let clip = try? scroll.contentView else { return -1 }
        return clip.documentRect.height - clip.bounds.height
    }

    func scroll(to offset: CGFloat) {
        guard let scroll = try? scroll else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
        layOut()
    }

    func press(_ key: String) throws { try app.press(key, key == "r" ? 15 : 53, key == "r" ? .command : []) }

    func expandAll() throws {
        func buttons(in view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
        }
        let controls = buttons(in: try scroll).filter { !($0 is NSPopUpButton) }
        let last = controls.max { $0.convert($0.bounds, to: nil).maxX < $1.convert($1.bounds, to: nil).maxX }
        try #require(last).performClick(nil)
        layOut()
    }

    func nextFrame() async throws {
        try await Task.sleep(for: .milliseconds(8))
        layOut()
    }

    func settle(until ready: () -> Bool = { true }) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        var steady = 0
        var last = CGRect.null
        while steady < 6, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
            layOut()
            let bounds = (try? scroll.contentView.bounds) ?? .null
            steady = bounds == last && ready() ? steady + 1 : 0
            last = bounds
        }
        try #require(steady == 6, "Offset \(offset) of \(end)")
    }

    private func layOut() {
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
    }

    func subjectTop() throws -> CGFloat? {
        let strip = try strip(height: 72)
        return strip.first { image, row, background in
            image.strongestColor(in: row, on: background).differs(from: background)
        }
    }

    func markTop() throws -> CGFloat? {
        let scrollHeight = try scroll.bounds.height
        let strip = try strip(height: scrollHeight)
        return strip.first { image, row, background in
            stride(from: CGFloat(2), to: 90, by: 4).allSatisfy { column in
                [0, 5, 10].allSatisfy { line in
                    let point = CGPoint(
                        x: row.minX + column, y: min(row.minY + line, scrollHeight - 0.5))
                    return image.color(at: point).contrast(with: background) > 4
                }
            }
        }
    }

    func textAboveReply() throws -> [SampledColor] {
        let image = try strip(height: 172).image
        let points = (0..<172).flatMap { row in (0..<240).map { CGPoint(x: $0, y: row) } }
        return points.map { image.color(at: $0) }
    }

    @MainActor
    private struct Strip {
        let image: SurfaceImage
        let height: CGFloat

        func first(where found: (SurfaceImage, CGRect, SampledColor) -> Bool) -> CGFloat? {
            let background = image.color(at: CGPoint(x: 4, y: 4))
            return stride(from: 0.5, to: height, by: 0.5).first { top in
                found(image, CGRect(x: 20, y: top, width: 200, height: 0.5), background)
            }
        }
    }

    private func strip(height: CGFloat) throws -> Strip {
        let scroll = try scroll
        let pane = app.host.convert(scroll.bounds, from: scroll)
        let text = pane.minX + max(0, (pane.width - 736) / 2) + 28
        let area = CGRect(x: (text - 20).rounded(), y: toolbar, width: 240, height: height)
        return Strip(image: try SurfaceImage(app.host, in: area), height: height)
    }

    func markTopFromPage() async throws -> CGFloat {
        func webView(in view: NSView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        let page = try #require(webView(in: scroll))
        let script = "document.getElementById('mark').getBoundingClientRect().top"
        let value = try await page.evaluateJavaScript(script, contentWorld: .defaultClient)
        let top = try #require(value as? Double)
        return app.host.convert(page.bounds, from: page).minY + top - toolbar
    }

    func bringMarkIntoView() throws -> CGFloat {
        let page = try scroll.bounds.height - 40
        for offset in stride(from: 0, to: end + page, by: page) {
            scroll(to: min(offset, end))
            guard let top = try markTop() else { continue }
            scroll(to: (self.offset + top - 50).rounded())
            return try #require(try markTop())
        }
        let missing: CGFloat? = nil
        return try #require(missing, "The mark never came into view")
    }
}
