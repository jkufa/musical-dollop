import AppKit
import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct PageMarginTests {
    private static let margin: CGFloat = 12

    @Test func aNewsletterHasRoomAroundItsWordsInTheNarrowReader() async throws {
        let app = try PageWindow(SampleMail.newsletter, dark: true)
        defer { app.close() }
        try await app.settle { $0.crowdedEdges != nil }
        #expect(app.page.width == 380 - 2 * MailTheme(density: .comfortable).readerInset)
        try app.expectMargin(sides: app.sideMargin, top: Self.margin)

        app.scrollToEnd()
        try await app.settle { $0.crowdedEdges != nil }
        try app.expectMargin(sides: app.sideMargin, bottom: Self.margin)

        let page = app.page
        let beside = CGPoint(x: page.minX - Self.margin / 2, y: page.maxY - 40)
        let gutter = CGPoint(x: page.minX - Self.margin - 6, y: beside.y)
        #expect(app.host.hitTest(beside) === app.host.hitTest(gutter))
        #expect(app.host.hitTest(CGPoint(x: page.minX + 4, y: beside.y)) is MessageWebView)
    }

    @Test(arguments: [false, true])
    func bothSidesShowBesideAScrollBarThatStays(wide: Bool) async throws {
        let app = try PageWindow(SampleMail.newsletter, dark: true)
        defer { app.close() }
        try await app.settle { $0.crowdedEdges?.sides == true }
        let page = app.page
        let width = try app.keepScrollBar(wide: wide)
        let margin = min(Self.margin, MailTheme(density: .comfortable).readerInset - width - 1)
        try await app.settle { _ in app.host.bounds.maxX - app.viewport.maxX == width }
        #expect(app.page == page)
        #expect(app.viewport.maxX - page.maxX - margin >= 1)
        try app.expectMargin(sides: margin, top: Self.margin)
        app.scrollToEnd()
        try await app.settle { _ in true }
        try app.expectMargin(sides: margin, bottom: Self.margin)
    }

    @Test func theMarginFollowsZenAndTheAppearance() async throws {
        let app = try PageWindow(SampleMail.newsletter, dark: true)
        defer { app.close() }
        try await app.settle { $0.crowdedEdges?.sides == true }
        let narrow = app.page

        app.workspace.run(.zen)
        try await app.settle { $0.crowdedEdges?.sides == false }
        #expect(app.page.width == MailTheme(density: .comfortable).readerWidth)
        try app.expectMargin(sides: 0, top: Self.margin)

        app.workspace.run(.zen)
        try await app.settle { $0.crowdedEdges?.sides == true }
        #expect(app.page == narrow)
        try app.expectMargin(sides: app.sideMargin, top: Self.margin)

        app.window.appearance = NSAppearance(named: .aqua)
        try await app.settle { _ in app.page.minY < narrow.minY }
        #expect(app.page == narrow.offsetBy(dx: 0, dy: -Self.margin))

        app.window.appearance = NSAppearance(named: .darkAqua)
        try await app.settle { _ in app.page == narrow }
        try app.expectMargin(sides: app.sideMargin, top: Self.margin)
    }

    struct Letter: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        var room = ""
        var gray = 255.0

        private static let padded = "<div style='padding:20px; color:#111'>Proofs</div>"

        static let all = [
            Letter(testDescription: "plain colors", markup: "<div>Proofs</div>"),
            Letter(testDescription: "colored words", markup: "<div style='color:#111'>Proofs</div>", room: "stb"),
            Letter(testDescription: "paragraph", markup: "<p style='color:#111'>Proofs</p>", room: "s"),
            Letter(
                testDescription: "right to left", markup: "<div dir='rtl' style='color:#111'>שלום</div>", room: "stb"),
            Letter(
                testDescription: "white page",
                markup: "<body style='background:#fff; color:#111'>Proofs</body>", room: "stb"),
            Letter(
                testDescription: "gray page without padding",
                markup: "<body style='background:#f4f4f4; color:#111'>Proofs</body>", room: "stb", gray: 244),
            Letter(
                testDescription: "translucent gray page",
                markup: "<body style='background:rgba(0,0,0,.2); color:#111'>Proofs</body>", room: "stb", gray: 204),
            Letter(
                testDescription: "faded gray page",
                markup: "<body style='background:#999; color:#111; opacity:.5'>Proofs</body>", room: "stb", gray: 204),
            Letter(
                testDescription: "faded white page on gray",
                markup:
                    "<body style='background:#999'><div style='background:#fff; color:#111; opacity:.5'>Proofs</div>"
                    + "</body>", room: "stb", gray: 204),
            Letter(
                testDescription: "gray page with padding",
                markup: "<body style='background:#f4f4f4; color:#111; padding:20px'>Proofs</body>"),
            Letter(testDescription: "padded words", markup: padded),
            Letter(
                testDescription: "padded table that scrolls sideways",
                markup: "<table style='width:900px; max-width:none; color:#111'><tr><td style='padding:20px'>"
                    + String(repeating: "Proofs&nbsp;", count: 90) + "</td></tr></table>"),
            Letter(
                testDescription: "table that scrolls sideways",
                markup: "<table style='width:900px; max-width:none; color:#111; border-spacing:0'><tr>"
                    + "<td style='padding:20px 0'>Proofs</td></tr></table>", room: "s"),
            Letter(
                testDescription: "dark page", markup: "<body style='background:#111; color:#eee'>Proofs</body>"),
            Letter(
                testDescription: "dark design",
                markup: """
                    <html><head><style>@media (prefers-color-scheme: dark) {
                      body { background:#111 !important; color:#eee !important }
                    }</style></head><body style='background:#fff; color:#111'>Proofs</body></html>
                    """),
            Letter(
                testDescription: "gradient page",
                markup: "<body style='background:linear-gradient(#fff,#eee); color:#111'>Proofs</body>"),
            Letter(
                testDescription: "full-width banner",
                markup: "<div style='background:#123; color:#fff; padding:4px'>Proofs</div>" + padded),
            Letter(
                testDescription: "clipped banner above a white page",
                markup:
                    "<div style='height:4px; overflow:hidden'><div style='height:100px; background:#ff0'></div></div>"
                    + "<div style='color:#111'>Proofs</div>", room: "stb"),
            Letter(
                testDescription: "banner above unpadded words",
                markup: "<div style='background:#123; color:#fff; padding:20px'>Proofs</div>"
                    + "<p style='color:#111'>Proofs</p>", room: "st"),
            Letter(
                testDescription: "full-width accent line",
                markup: "<div style='border-top:4px solid #06c'></div>" + padded),
            Letter(
                testDescription: "short line at the top",
                markup: "<div style='margin:0 40px; border-top:1px solid #111'></div>" + padded, room: "t"),
            Letter(
                testDescription: "hidden preview",
                markup: "<div style='max-height:0; overflow:hidden'>Hidden</div>"
                    + "<div style='opacity:0; height:1px'>Hidden</div><div style='color:#fff'>Hidden</div>" + padded),
        ]
    }

    @Test(arguments: Letter.all)
    func roomIsAddedOnlyWhereTheSenderLeftNone(letter: Letter) async throws {
        let app = try PageWindow(letter.markup, dark: true)
        defer { app.close() }
        try await app.settle { _ in true }
        let edges = app.document?.crowdedEdges
        let room = [("s", edges?.sides), ("t", edges?.top), ("b", edges?.bottom)].filter { $0.1 == true }.map(\.0)
        #expect(room.joined() == letter.room)
        #expect(edges?.color == (letter.room.isEmpty ? nil : SRGB(gray: UInt8(letter.gray))))
        let beside = try app.color(at: CGPoint(x: app.page.minX - Self.margin / 2, y: app.page.midY))
        let gray = Int(letter.gray)
        if letter.room.contains("s") {
            #expect(try app.color(at: CGPoint(x: app.page.midX, y: app.page.maxY - 1)) == beside)
        }
        #expect(
            beside == (letter.room.contains("s") ? SampledColor(red: gray, green: gray, blue: gray) : try app.pane()))
    }
}

private final class WideScroller: NSScroller {
    override static func scrollerWidth(for size: ControlSize, scrollerStyle style: Style) -> CGFloat {
        super.scrollerWidth(for: size, scrollerStyle: style) + 2
    }
}

@MainActor
private final class PageWindow {
    private let app: TestWindow
    var workspace: Workspace { app.workspace }
    var window: NSWindow { app.window }
    var host: NSView { app.host }

    init(_ markup: String, dark: Bool) throws {
        let message = MailMessage(
            id: 1, sender: "Field Notes", address: "letters@example.com", timestamp: "", body: .html(markup),
            bodyText: "Proofs")
        app = TestWindow(
            workspace: Workspace(threads: [
                MailThread(id: 1, subject: "Proofs", preview: "Proofs", unread: false, latest: message)
            ]), reduceMotion: true)
        app.window.colorSpace = .sRGB
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.window.setContentSize(CGSize(width: 910, height: 578))
        layOut()
    }

    func close() { app.close() }

    private var web: MessageWebView? {
        func find(in view: NSView) -> MessageWebView? {
            view as? MessageWebView ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return find(in: host)
    }

    var document: ReaderDocument? { web?.navigationDelegate as? ReaderDocument }
    var page: CGRect { web.map { host.convert($0.bounds, from: $0) } ?? .null }

    private func layOut() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    var viewport: CGRect {
        guard let clip = web?.enclosingScrollView?.contentView else { return .null }
        return host.convert(clip.bounds, from: clip)
    }

    var sideMargin: CGFloat { min(12, viewport.maxX - page.maxX - 1) }

    func keepScrollBar(wide: Bool) throws -> CGFloat {
        let scroll = try #require(web?.enclosingScrollView)
        let scroller = wide ? WideScroller() : NSScroller()
        scroll.scrollerStyle = .legacy
        scroll.verticalScroller = scroller
        scroll.autohidesScrollers = false
        scroll.tile()
        layOut()
        return type(of: scroller).scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }

    func scrollToEnd() {
        guard let scroll = web?.enclosingScrollView else { return }
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: 0, y: clip.documentRect.height - clip.bounds.height))
        scroll.reflectScrolledClipView(clip)
        layOut()
    }

    func settle(until ready: (ReaderDocument) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        var steady = 0
        var last = CGRect.null
        while steady < 4 {
            try #require(ContinuousClock.now < deadline, "\(page), \(String(describing: document?.crowdedEdges))")
            try await Task.sleep(for: .milliseconds(20))
            layOut()
            let isShown = web.map { $0.alphaValue > 0 && !$0.isLoading } == true
            steady = isShown && page == last && document.map(ready) == true ? steady + 1 : 0
            last = page
        }
    }

    func color(at point: CGPoint) throws -> SampledColor { try SurfaceImage(host).color(at: point) }

    func pane() throws -> SampledColor {
        try color(at: CGPoint(x: viewport.minX + 3, y: host.bounds.midY))
    }

    func expectMargin(
        sides: CGFloat, top: CGFloat? = nil, bottom: CGFloat? = nil, location: SourceLocation = #_sourceLocation
    ) throws {
        let image = try SurfaceImage(host)
        let (page, viewport, pane) = (page, viewport, try pane())
        try #require(viewport.contains(CGPoint(x: page.maxX + sides + 0.5, y: viewport.midY)))
        let white = SampledColor(red: 255, green: 255, blue: 255)
        let shown = page.intersection(viewport.insetBy(dx: 0, dy: 1))
        for row in stride(from: shown.minY + 0.5, to: shown.maxY, by: 0.5) {
            let beside = [page.minX - sides + 0.5, page.minX - 0.5, page.maxX + 0.5, page.maxX + sides - 0.5]
            let words = sides > 0 && beside.contains { image.color(at: CGPoint(x: $0, y: row)) != white }
            let past = [page.minX - sides - 0.5, page.maxX + sides + 0.5]
            let spill = past.contains { image.color(at: CGPoint(x: $0, y: row)) != pane }
            try #require(!words && !spill, "Row \(row) of \(page)", sourceLocation: location)
        }
        for column in stride(from: page.minX - sides + 1, to: page.maxX + sides - 1, by: 2) {
            if let top {
                #expect(
                    image.color(at: CGPoint(x: column, y: page.minY - top + 0.5)) == white, sourceLocation: location)
                #expect(image.color(at: CGPoint(x: column, y: page.minY - 0.5)) == white, sourceLocation: location)
                #expect(image.color(at: CGPoint(x: column, y: page.minY - top - 1)) == pane, sourceLocation: location)
            }
            if let bottom {
                #expect(
                    image.color(at: CGPoint(x: column, y: page.maxY + bottom - 0.5)) == white, sourceLocation: location)
                #expect(
                    image.color(at: CGPoint(x: column, y: page.maxY + bottom + 1)) == pane, sourceLocation: location)
            }
        }
    }
}
