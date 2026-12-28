import AppKit
import Testing
import WebKit

@testable import MailApp

extension HotkeyTests {
    struct EdgeLink: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        var fits = false
        var lines = 1

        init(_ name: String, _ markup: String, fits: Bool = false, lines: Int = 1) {
            testDescription = name
            self.markup = markup
            self.fits = fits
            self.lines = lines
        }

        static func link(_ style: String = "", text: String = "Contact sheet") -> String {
            "<a href='https://example.org' style='\(style)'>\(text)</a>"
        }

        static func between(_ markup: String) -> String { "<p>Proofs</p>\(markup)<p>By the window</p>" }

        static let button = "display:block; padding:12px; border-radius:8px"
        static let all = [
            EdgeLink("leading", between(link())),
            EdgeLink("trailing", between("<p style='text-align:right'>\(link())</p>")),
            EdgeLink("right to left", between("<div dir='rtl'>\(link())</div>")),
            EdgeLink("top", "<div style='padding-left:40px'>\(link())</div><p>Proofs</p>"),
            EdgeLink("bottom", "<p>Proofs</p><div style='padding-left:40px'>\(link())</div>"),
            EdgeLink("whole message", link(button)),
            EdgeLink("full-width button", between(link(button))),
            EdgeLink(
                "only horizontally clipped",
                between("<div style='height:24px;overflow:clip visible;margin-bottom:84px'><br><br>\(link())</div>")),
            EdgeLink(
                "only vertically clipped",
                between("<div style='width:24px;overflow:visible clip;white-space:nowrap'>\(link())</div>")),
            EdgeLink("button with its own colors", between(link("\(button); background:#ddd; color:#111"))),
            EdgeLink(
                "wrapped", between("<div style='width:110px'>\(link(text: "Open the contact sheet"))</div>"), lines: 2),
            EdgeLink("card", between("<div style='margin:0 60px; overflow:hidden'>\(link(button))</div>")),
            EdgeLink(
                "table",
                between(
                    """
                    <div style='padding:0 60px'>
                    <table cellpadding='0' cellspacing='0'><tr><td>\(link())</td></tr></table></div>
                    """)),
            EdgeLink(
                "bold words",
                between(
                    link(text: [40, 35].map { String(repeating: "<b>e</b>", count: $0) }.joined(separator: "<br>"))),
                lines: 2),
            EdgeLink(
                "cropped thumbnail",
                between(
                    link(
                        text: """
                            <span class='crop' style='display:inline-block; width:96px; height:56px; overflow:hidden'>
                            <span style='display:block; width:320px; height:260px'></span></span>
                            """)),
                lines: 2),
            EdgeLink("inset", between("<p style='padding-left:40px'>\(link())</p>"), fits: true),
        ]
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: EdgeLink.all, [false, true])
    func everySideOfALinksFocusRingIsVisible(link: EdgeLink, dark: Bool) async throws {
        let app = try TestWindow.showing(link.markup)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await body.page()

        try await app.tabInto(body)
        let page = try await body.page()
        #expect(page.layout == before.layout)
        #expect(page.focused.count == link.lines)
        if link.fits {
            try await app.waitForLink("Contact sheet", in: body)
        } else {
            try await app.until { app.showsWholeRing(around: page.focused, in: body) }
        }
        #expect((body.ring == nil) == link.fits)

        app.tab(backward: false)
        try await app.until { app.window.firstResponder !== body && body.ring == nil }
        try await app.waitForNoLink(in: body)
        #expect(try await body.page() == before)
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingStandsOutFromTheMarginBesideLightMail() async throws {
        func margin(beside markup: String, startingLight: Bool) async throws -> NSColor {
            let app = try TestWindow.showing(EdgeLink.between(markup))
            defer { app.close() }
            app.window.appearance = NSAppearance(named: startingLight ? .aqua : .darkAqua)
            let body = try await app.loadedBody()
            try await app.until { body.canBecomeKeyView }
            try await app.tabInto(body)
            let link = try #require(try await body.page().focused.first)
            try await app.until { app.showsWholeRing(around: [link], in: body) }
            app.window.appearance = NSAppearance(named: .darkAqua)
            await app.settle()
            #expect(app.showsWholeRing(around: [link], in: body))
            return try #require(app.color(at: CGPoint(x: -3.5, y: link.midY), in: body))
        }
        let dark = try await margin(beside: EdgeLink.link(EdgeLink.button), startingLight: false)
        let light = "\(EdgeLink.button); background:#ddd; color:#111"
        for startingLight in [false, true] {
            let ring = try await margin(beside: EdgeLink.link(light), startingLight: startingLight)
            #expect(!ring.differs(from: dark))
        }
    }

    private nonisolated static let pixel =
        "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("image", EdgeLink.link(text: "<img src='\(pixel)' width='120' height='90'>")),
            EdgeLink("padded", EdgeLink.link("padding:16px 20px")),
        ])
    func aTallLinkIsRevealedAndRingedInFull(link: EdgeLink) async throws {
        let app = try TestWindow.showing(
            """
            \(link.markup)
            \(String(repeating: "<p>Check the blue paper.</p>", count: 60))
            <a href="https://example.org/last">Last</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body, backward: true)
        try await app.waitForLink("Last", in: body)
        try app.pressTab(backward: true, in: body)
        try await app.until { (body.ring?.frame.minY).map { $0 < 0 } == true }
        let ring = try #require(body.ring)
        let clip = try #require(body.enclosingScrollView?.contentView)
        try await app.until { clip.bounds.contains(clip.convert(ring.bounds, from: ring)) }
        let shown = try await body.page().focused.reduce(CGRect.null) { $0.union($1) }.intersection(body.bounds)
        #expect(ring.frame == shown.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)
        try await app.until { app.showsWholeRing(around: [shown], in: body) }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: [false, true])
    func tabRevealsTheVisiblePartOfAPaddedLink(backward: Bool) async throws {
        let space = String(repeating: "<p>Check the blue paper.</p>", count: 40)
        let app = try TestWindow.showing(
            """
            \(EdgeLink.link(text: "First"))
            \(space)
            <div style="height:24px;overflow:clip">
              <a href="https://example.org"><span style="padding:800px 0">Read</span></a>
            </div>
            \(space)
            \(EdgeLink.link(text: "Last"))
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body, backward: backward)
        try await app.waitForLink(backward ? "Last" : "First", in: body)
        try app.pressTab(backward: backward, in: body)
        try await app.waitForLink("Read", in: body)
        let ring = try #require(body.ring)
        #expect(ring.frame.height == 24 + 2 * LinkRing.margin)
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func aVeryLongLinkDrawsItsRingQuickly() async throws {
        let lines = String(repeating: "Check the blue paper<br>", count: 3_000)
        let app = try TestWindow.showing("<p>Proofs</p>\(EdgeLink.link("border-radius:6px", text: lines))")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        let ring = try #require(body.ring)
        let shown = try await body.page().focused.reduce(CGRect.null) { $0.union($1) }
        #expect(ring.frame == shown.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)
        let area = ring.visibleRect
        let image = try #require(ring.bitmapImageRepForCachingDisplay(in: area))
        let drawing = ContinuousClock().measure { ring.cacheDisplay(in: area, to: image) }
        #expect(drawing < .milliseconds(500))
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingHidesWithALinkThatFadesInANarrowReader() async throws {
        let app = try TestWindow.showing(
            "<style>@media (max-width:500px) { .wide { opacity:0 } }</style>"
                + EdgeLink.between("<div class='wide'>\(EdgeLink.link())</div>"))
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.bounds.width > 500 && body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        for width in [910, 1220] {
            app.window.setContentSize(NSSize(width: width, height: 720))
            try await app.until {
                (body.bounds.width > 500) == (width == 1220) && body.canBecomeKeyView == (width == 1220)
            }
            try await app.until { (body.ring != nil) == (width == 1220) }
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingFollowsALinkThatMovesInDarkMode() async throws {
        let app = try TestWindow.showing(
            """
            <html><head><style>body { background-color:#ffffff; color:#111111 }
            @media (prefers-color-scheme: dark) {
              body { background-color:#111111 !important; color:#eeeeee !important } .spot { text-align:right }
            }</style></head><body>\(EdgeLink.between("<div class='spot'>\(EdgeLink.link())</div>"))</body></html>
            """)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.until { body.ring?.frame.minX == -LinkRing.margin }
        let size = body.bounds.size
        for dark in [true, false] {
            app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try await app.until {
                dark
                    ? body.ring?.frame.maxX == body.bounds.width + LinkRing.margin
                    : body.ring?.frame.minX == -LinkRing.margin
            }
            #expect(body.bounds.size == size)
            let link = try #require(try await body.page().focused.first)
            try await app.until { app.showsWholeRing(around: [link], in: body) }
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingFollowsALinkThroughAScrollingTableAndHidesWithIt() async throws {
        let app = try TestWindow.showing(
            """
            <p>Proofs</p><table width="1600" cellpadding="0" cellspacing="0"><tr>
            <td width="800">\(EdgeLink.link(text: "Contact sheet"))</td><td>Second</td></tr></table><p>End</p>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        let width = try #require(body.ring).frame.width
        func scroll(to offset: Int) async throws {
            _ = try await body.callAsyncJavaScript(
                "document.querySelector('delight-table').scrollLeft = offset", arguments: ["offset": offset],
                contentWorld: .defaultClient)
        }
        try await scroll(to: 30)
        try await app.until { body.ring?.frame.width == width - 30 }
        #expect(body.ring?.frame.minX == -LinkRing.margin)
        try await scroll(to: 400)
        try await app.until { body.ring == nil }
        try await scroll(to: 0)
        try await app.until { body.ring?.frame.width == width }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingStaysOnItsLinkAsTheReaderResizes() async throws {
        let app = try TestWindow.showing(EdgeLink.between("<div dir='rtl'>\(EdgeLink.link())</div>"))
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        let start = body.bounds.width
        for width in [1220, 910, 1220] {
            app.window.setContentSize(NSSize(width: width, height: 720))
            try await app.until {
                (body.bounds.width < start) == (width < 1220)
                    && body.ring?.frame.maxX == body.bounds.width + LinkRing.margin
            }
            let link = try #require(try await body.page().focused.first)
            try await app.until { app.showsWholeRing(around: [link], in: body) }
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingLeavesWithTheKeyWindowAndTheMessage() async throws {
        let app = try TestWindow.showing(EdgeLink.between(EdgeLink.link()))
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        let ring = try #require(body.ring)
        #expect(ring.hitTest(NSPoint(x: ring.frame.midX, y: ring.frame.midY)) == nil)
        #expect(!ring.isAccessibilityElement())
        app.window.deactivate()
        try await app.until { body.ring == nil }
        app.window.activate()
        try await app.until { body.ring != nil }
        #expect(app.window.firstResponder === body)
    }
}

private struct RenderedPage: Equatable {
    struct Layout: Equatable {
        let web: CGRect
        let viewport: [Double]
        let elements: [[Double]]
        let document: CGRect
        let columnX: CGFloat
    }

    let layout: Layout
    let reading: CGPoint
    let focused: [CGRect]
}

extension MessageWebView {
    var ring: LinkRing? {
        subviews.lazy.compactMap { $0 as? LinkRing }.first { !$0.isHidden }
    }

    fileprivate func page() async throws -> RenderedPage {
        let result = try await callAsyncJavaScript(
            """
            const boxes = element => [...element.getClientRects()].map(box => [box.x, box.y, box.width, box.height]);
            const root = document.documentElement, link = document.activeElement;
            const focused = link.matches('a:focus-visible') ? [link, ...link.querySelectorAll('img, .crop')] : [];
            return {
              viewport: [innerWidth, innerHeight, root.scrollWidth, root.scrollHeight, scrollX, scrollY,
                document.querySelector('delight-body').scrollWidth],
              elements: [...document.body.querySelectorAll('*')].flatMap(boxes),
              focused: focused.flatMap(boxes).sort((a, b) => b[3] - a[3])
            };
            """, contentWorld: .defaultClient)
        let values = try #require(result as? [String: Any])
        let clip = try #require(enclosingScrollView?.contentView)
        return RenderedPage(
            layout: .init(
                web: frame, viewport: try #require(values["viewport"] as? [Double]),
                elements: try #require(values["elements"] as? [[Double]]), document: clip.documentRect,
                columnX: clip.convert(bounds, from: self).minX),
            reading: clip.bounds.origin,
            focused: try #require(values["focused"] as? [[Double]]).map { side in
                CGRect(x: side[0], y: side[1], width: side[2], height: side[3])
            })
    }
}

extension TestWindow {
    fileprivate func showsWholeRing(around boxes: [CGRect], in body: MessageWebView) -> Bool {
        guard let first = boxes.first, let last = boxes.last, let rendering = Rendering(host) else { return false }
        func color(_ point: CGPoint) -> NSColor? { rendering.color(at: host.convert(point, from: body)) }
        func shows(_ edge: CGPoint, toward direction: CGVector) -> Bool {
            func sample(outside distance: CGFloat) -> NSColor? {
                color(CGPoint(x: edge.x + direction.dx * distance, y: edge.y + direction.dy * distance))
            }
            guard let gap = sample(outside: 0.75), let ring = sample(outside: 3.5), let blank = sample(outside: 7)
            else {
                return false
            }
            return ring.differs(from: blank) && ring.differs(from: gap)
        }
        func across(_ box: CGRect, _ height: CGFloat, _ direction: CGFloat) -> Bool {
            stride(from: box.minX + 6, through: box.maxX - 6, by: 1)
                .allSatisfy { shows(CGPoint(x: $0, y: height), toward: CGVector(dx: 0, dy: direction)) }
        }
        func down(_ box: CGRect, _ edge: CGFloat, _ direction: CGFloat) -> Bool {
            stride(from: box.minY + 6, through: box.maxY - 6, by: 1)
                .allSatisfy { shows(CGPoint(x: edge, y: $0), toward: CGVector(dx: direction, dy: 0)) }
        }
        return across(first, first.minY, -1) && across(last, last.maxY, 1)
            && boxes.allSatisfy { down($0, $0.minX, -1) && down($0, $0.maxX, 1) }
    }

    fileprivate func color(at point: CGPoint, in body: MessageWebView) -> NSColor? {
        Rendering(host)?.color(at: host.convert(point, from: body))
    }

    fileprivate func tabInto(_ body: MessageWebView, backward: Bool = false) async throws {
        try await startTabbing(zen: false)
        for _ in 0..<40 where window.firstResponder !== body {
            tab(backward: backward)
            await settle()
        }
        try #require(window.firstResponder === body)
        try await waitForFocus(true, in: body)
    }

    fileprivate func waitForNoLink(in body: MessageWebView) async throws {
        try await waitForFocus(false, in: body)
    }

    private func waitForFocus(_ focused: Bool, in body: MessageWebView) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try await body.page().focused.isEmpty == focused {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
private struct Rendering {
    private let image: NSBitmapImageRep
    private let host: NSView

    init?(_ host: NSView) {
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: image)
        self.image = image
        self.host = host
    }

    func color(at point: CGPoint) -> NSColor? {
        let scale = CGFloat(image.pixelsWide) / host.bounds.width
        let top = host.isFlipped ? point.y : host.bounds.height - point.y
        return image.colorAt(x: Int(point.x * scale), y: Int(top * scale))?.usingColorSpace(.sRGB)
    }
}

extension NSColor {
    fileprivate func differs(from other: NSColor) -> Bool {
        zip(
            [redComponent, greenComponent, blueComponent],
            [other.redComponent, other.greenComponent, other.blueComponent]
        )
        .contains { abs($0 - $1) > 0.12 }
    }
}
