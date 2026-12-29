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
                            <span style='display:block; width:320px; height:260px; background:#999'></span></span>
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

    nonisolated static let pixel =
        "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("image", EdgeLink.link(text: "<img src='\(pixel)' width='120' height='90'>")),
            EdgeLink("padded image", EdgeLink.link(text: "<img src='\(pixel)' height='90' style='padding:12px'>")),
            EdgeLink("button", EdgeLink.link("display:inline-block; padding:16px 20px; border-radius:8px")),
            EdgeLink("filled", EdgeLink.link("padding:16px 20px; background:#ddd")),
            EdgeLink("bordered", EdgeLink.link("padding:16px 20px; border:1px solid #999")),
            EdgeLink("filled padding", EdgeLink.link("padding:16px 20px; background:#ddd padding-box")),
            EdgeLink(
                "filled under a gradient",
                EdgeLink.link("padding:16px 20px; background:linear-gradient(#ccc, rgba(9,9,9,.2)) content-box, #ddd")),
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

    private nonisolated static let padded = EdgeLink.link("padding:20px 0")

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("above a paragraph", "\(padded)<p>By the window</p>"),
            EdgeLink("between paragraphs", EdgeLink.between(padded)),
            EdgeLink("in a sentence", "<p>Before the opening<br>See the \(padded) by noon<br>Then hang the map</p>"),
            EdgeLink(
                "wrapped",
                EdgeLink.between(
                    "<div style='width:110px'>\(EdgeLink.link("padding:20px 0", text: "Open the contact sheet"))</div>")
            ),
            EdgeLink(
                "padded words",
                EdgeLink.between(EdgeLink.link(text: "<span style='padding:20px 0'>Contact sheet</span>"))),
            EdgeLink("fractional", EdgeLink.between(EdgeLink.link("padding:1.37em 0", text: "Contact <b>sheet</b>"))),
            EdgeLink("wide", EdgeLink.between(EdgeLink.link("padding:20px 30px; border-radius:20px"))),
            EdgeLink(
                "transparent border", EdgeLink.between(EdgeLink.link("border:solid transparent; border-width:20px 0"))),
            EdgeLink("filled text", EdgeLink.between(EdgeLink.link("background:#ddd content-box; padding:20px 0"))),
            EdgeLink(
                "stripe behind the text",
                EdgeLink.between(
                    EdgeLink.link("background:linear-gradient(#ddd,#ddd) center/100% 6px no-repeat;padding:12px 0"))),
            EdgeLink(
                "gradient behind the text",
                EdgeLink.between(
                    EdgeLink.link(
                        "background:linear-gradient(#ddd, rgba(9,9,9,.2)) content-box, transparent; padding:20px 0"))),
            EdgeLink(
                "fill inside a clear border",
                EdgeLink.between(
                    EdgeLink.link("background:#ddd padding-box; border:solid transparent; border-width:20px 0"))),
            EdgeLink("huge", EdgeLink.between(EdgeLink.link("padding:800px 0"))),
            EdgeLink("table", "<table><tr><td>\(EdgeLink.between(padded))</td></tr></table>"),
            EdgeLink(
                "nested table",
                "<table><tr><td><table><tr><td>Proofs</td></tr><tr><td>\(padded)</td></tr></table>Map</td></tr></table>"
            ),
            EdgeLink(
                "image", EdgeLink.between(EdgeLink.link("padding:60px 0", text: "<img src='\(pixel)' height='40'>"))),
        ], [false, true])
    func theRingLeavesTheTextAroundAPaddedLinkClear(link: EdgeLink, backward: Bool) async throws {
        let app = try TestWindow.showing(
            "<p>\(EdgeLink.link(text: "First"))</p>\(link.markup)<p>\(EdgeLink.link(text: "Last"))</p>")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await body.page()
        try await app.tabInto(body, backward: backward)
        try await app.waitForLink(backward ? "Last" : "First", in: body)
        let start = try await body.page().focused
        try app.pressTab(backward: backward, in: body)
        try await app.waitForNextLink(after: start, in: body)

        let text = try await body.textAroundPadding()
        try await app.until { app.showsWholeRing(around: text.link, in: body) }
        let ring = try #require(body.ring)
        let shown = text.link.reduce(CGRect.null) { $0.union($1) }
        #expect(ring.frame == shown.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)
        #expect(!text.nearby.isEmpty)
        #expect(try text.nearby.allSatisfy { try !ring.paints(over: $0) })
        #expect(text.isPaddingUnderPointer)
        #expect(try await body.page().layout == before.layout)
    }

    private nonisolated static func openingNotes(dark: Bool) -> String {
        let clear = dark ? "color:#bfe6ff" : ""
        let filled = dark ? "color:#bfe6ff; background:#103964 content-box" : "background:#ddd content-box"
        let button = dark ? "color:white; background:#0b3674" : "background:#eee"
        func notes(_ link: String, _ style: String = "") -> String {
            "<div style='margin-top:48px; \(style)'>Before the opening<br>\(link)<br>We need an extra copy.</div>"
        }
        let hidden = EdgeLink.link("padding:24px 0", text: "First<br>Second")
        return """
            <html><body style='\(dark ? "color:#eee; background:#252525" : "")'>
            <div style='height:60px'>Directions and proof sheets</div>
            <div style='width:80px; height:24px; overflow:clip; white-space:nowrap'>\(spacer)\(hidden)</div>
            \(notes(EdgeLink.link("\(filled); padding:20px 0"), "padding-left:22px"))
            \(notes(EdgeLink.link("\(clear); padding:20px 0")))
            \(notes(EdgeLink.link("display:inline-block; padding:8px 20px; \(button)")))
            </body></html>
            """
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: [false, true],
        [1, 2] as [CGFloat])
    func theRingStandsApartFromTheLinesAroundIt(dark: Bool, scale: CGFloat) async throws {
        let app = try TestWindow.showing(Self.openingNotes(dark: dark))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.moveToDisplay(withScale: scale)
        let body = try await app.loadedBody()
        let ratio = try await body.callAsyncJavaScript("return devicePixelRatio", contentWorld: .defaultClient)
        try #require(ratio as? CGFloat == scale)
        try await app.until { body.canBecomeKeyView }
        let unfocused = try await app.paintedText(lines: 7, in: body)
        let page = try await body.page()
        for (links, backward) in [([1, 2, 3], false), ([3, 2, 1], true)] {
            try await app.tabInto(body, backward: backward)
            for link in links {
                if link != links[0] { try app.pressTab(backward: backward, in: body) }
                try await app.wait { try await body.focusedLink() == link && body.ring != nil }
                await app.settle()
                let ring = try #require(body.ring)
                let text = try await body.textAroundPadding()
                let box = try #require(link == 3 ? try await body.page().focused.first : text.link.first)
                #expect(try ring.isUnbroken(around: box))
                let space = try app.clearSpaceBetweenRingAndText(
                    around: box, in: body, since: unfocused, scale: scale)
                #expect(
                    space.above >= LinkRing.clearance && space.below >= LinkRing.clearance, "Link \(link): \(space)")
                #expect(text.isPaddingUnderPointer)
                #expect(try await body.page().layout == page.layout)
            }
        }
    }

    private nonisolated static let paddedWords = "<span style='padding:20px 0'>Contact sheet</span>"

    private nonisolated static func separateLines(around link: String) -> String {
        "<div>Before the opening</div><div>\(link)</div><div>We need an extra copy.</div>"
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("words", separateLines(around: EdgeLink.link(text: paddedWords))),
            EdgeLink("bold words", separateLines(around: EdgeLink.link(text: "<b>\(paddedWords)</b>"))),
            EdgeLink(
                "button",
                separateLines(
                    around: EdgeLink.link("display:inline-block; padding:8px 0; background:#eee", text: paddedWords))),
            EdgeLink(
                "table",
                """
                <table cellpadding='0' cellspacing='0'><tr><td>Before the opening</td></tr>
                <tr><td>\(EdgeLink.link(text: paddedWords))</td></tr><tr><td>We need an extra copy.</td></tr></table>
                """),
        ], [1, 2] as [CGFloat])
    func theRingStandsApartFromLinesUnderPaddingInsideItsLink(link: EdgeLink, scale: CGFloat) async throws {
        let app = try TestWindow.showing(EdgeLink.between(link.markup))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        app.moveToDisplay(withScale: scale)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let unfocused = try await app.paintedText(lines: 4, in: body)
        let layout = try await body.page().layout
        let box = try await body.linkBox()
        for backward in [false, true] {
            try await app.tabInto(body, backward: backward)
            try await app.waitForLink("Contact sheet", in: body)
            await app.settle()
            #expect(try #require(body.ring).isUnbroken(around: box))
            let space = try app.clearSpaceBetweenRingAndText(around: box, in: body, since: unfocused, scale: scale)
            #expect(space.above >= LinkRing.clearance && space.below >= LinkRing.clearance, "\(space)")
            #expect(try await body.textAroundPadding().isPaddingUnderPointer)
            #expect(try await body.page().layout == layout)
        }
    }

    private nonisolated static func boxed(_ style: String, _ markup: String) -> String {
        "<div class='box' style='height:24px; overflow:clip; \(style)'>\(markup)</div>"
    }

    private nonisolated static func below(_ link: String) -> String { boxed("", "<br><br>\(link)") }

    private nonisolated static let spacer = "<span style='display:inline-block; width:120px'></span>"

    private nonisolated static func table(_ link: String) -> String {
        "<table width='1600'><tr><td>\(link)</td></tr></table>"
    }

    private nonisolated static let blankLinks = [
        EdgeLink("no contents", boxed("", EdgeLink.link("display:block; height:24px", text: ""))),
        EdgeLink("spaces", boxed("", EdgeLink.link("text-decoration:none", text: "&nbsp;&nbsp;&nbsp;"))),
        EdgeLink("spaces with a clear underline", boxed("", EdgeLink.link("color:transparent", text: "&nbsp;&nbsp;"))),
        EdgeLink(
            "spaces apart from the underline",
            boxed("", EdgeLink.link(text: "<b style='display:inline-block; width:40px'>&nbsp;&nbsp;</b>"))),
        EdgeLink("below", below(EdgeLink.link("padding:40px 0"))),
        EdgeLink("below a hidden edge", below(EdgeLink.link("padding:40px 0")).replacing("clip", with: "hidden")),
        EdgeLink(
            "below a line cut off at the side",
            boxed("width:80px; white-space:nowrap", spacer + EdgeLink.link("padding:24px 0", text: "First<br>Second"))),
        EdgeLink("past the side", boxed("width:80px; white-space:nowrap", EdgeLink.link("padding-left:90px"))),
        EdgeLink("block padding", boxed("", EdgeLink.link("display:block; padding:40px 0"))),
        EdgeLink("button without a fill", boxed("", EdgeLink.link("display:inline-block; padding:40px 12px"))),
        EdgeLink("fill behind the text", below(EdgeLink.link("padding:40px 0; background:#ddd content-box"))),
        EdgeLink("underline", below(EdgeLink.link("padding:40px 0; border-bottom:2px solid #999"))),
        EdgeLink("padded words", below(EdgeLink.link(text: "<span style='padding:40px 0'>Contact sheet</span>"))),
        EdgeLink("image", below(EdgeLink.link("padding:60px 0", text: "<img src='\(pixel)' width='20' height='20'>"))),
        EdgeLink("hidden words", below(EdgeLink.link("padding:40px 0", text: "Map<i style='opacity:0'>Proofs</i>"))),
        EdgeLink(
            "only hidden words",
            boxed("", EdgeLink.link("display:block; padding-top:40px", text: "<span style='opacity:0'>Hidden</span>"))),
        EdgeLink(
            "image padding",
            boxed(
                "",
                EdgeLink.link(
                    text: "<img src='\(pixel)' style='display:block; padding-top:40px' width='20' height='20'>"))),
        EdgeLink("table", boxed("", table(EdgeLink.link("display:block; padding:40px 0")))),
        EdgeLink(
            "cuts itself off",
            "<div class='box'>\(EdgeLink.link("display:block; height:0; padding-top:24px; overflow:hidden"))</div>"),
    ]

    private nonisolated static let image = "<img src='\(pixel)' width='20' height='16' style='background:#999'>"

    private nonisolated static let shownLinks = [
        EdgeLink(
            "words without a wrapper box",
            boxed("", EdgeLink.link(text: "<span style='display:contents'>Visible</span><br><br>Hidden"))),
        EdgeLink("text", boxed("", EdgeLink.link("padding:40px 0"))),
        EdgeLink("underlined spaces", boxed("", EdgeLink.link(text: "&nbsp;&nbsp;&nbsp;"))),
        EdgeLink(
            "fill without text",
            boxed("", EdgeLink.link("display:block; width:99px; height:24px; background:#bbb", text: ""))),
        EdgeLink(
            "second line",
            boxed(
                "width:80px; height:48px; white-space:nowrap", spacer + EdgeLink.link("padding:24px 0", text: "A<br>B"))
        ),
        EdgeLink("fill", below(EdgeLink.link("padding:40px 0; background:#bbb"))),
        EdgeLink("filled words", below(EdgeLink.link(text: "<b style='padding:40px 0; background:#bbb'>Map</b>"))),
        EdgeLink("gradient", below(EdgeLink.link("padding:40px 0; background:linear-gradient(#bbb,#999)"))),
        EdgeLink("block fill", boxed("", EdgeLink.link("display:block; width:99px; padding:40px 0; background:#bbb"))),
        EdgeLink("top border", below(EdgeLink.link("padding-top:30px; border-top:8px solid #999"))),
        EdgeLink("image", boxed("", EdgeLink.link("padding:9px 0", text: "\(image)<br>Map"))),
        EdgeLink("top of an image", boxed("", EdgeLink.link(text: image.replacing("16", with: "90")))),
    ]

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: blankLinks.map { ($0, false) } + shownLinks.map { ($0, true) }, [false, true])
    func tabStopsAtACutOffLinkOnlyIfSomethingShows(link: (EdgeLink, Bool), backward: Bool) async throws {
        let (link, shows) = link
        let app = try TestWindow.showing(
            """
            <p>\(EdgeLink.link(text: "First"))</p>
            \(link.markup)
            <p>\(EdgeLink.link(text: "Last"))</p>
            """)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let area = try await body.visibleArea(ofLink: 1)
        #expect(area.width > 2 && area.height > 8)
        #expect(try await body.isBlank(in: area) == !shows)
        #expect(try await body.hitsLink(1, at: CGPoint(x: area.midX, y: area.midY)))

        try await app.tabInto(body, backward: backward)
        try await app.waitForLink(backward ? "Last" : "First", in: body)
        let start = try await body.page().focused
        try app.pressTab(backward: backward, in: body)
        try await app.waitForNextLink(after: start, in: body)
        #expect(try await body.focusedLink() == (shows ? 1 : backward ? 0 : 2))
        try await app.until { body.ring != nil }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func tabSkipsAScrollingTablePastAFixedEdge() async throws {
        let app = try TestWindow.showing(
            "\(Self.below(Self.table(EdgeLink.link("padding:40px 0", text: "Hidden"))))<p>\(EdgeLink.link())</p>")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [24, 80], [false, true])
    func tabRespectsHowMuchOfAScrollViewIsReachable(viewport: Int, backward: Bool) async throws {
        let app = try TestWindow.showing(
            """
            <p>\(EdgeLink.link(text: "First"))</p>
            <div style="height:24px;overflow:clip">
              <div style="height:\(viewport)px;overflow:auto">
                <div style="height:120px"></div>\(EdgeLink.link("display:block;height:20px;line-height:20px"))
              </div>
            </div>
            <p>\(EdgeLink.link(text: "Last"))</p>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body, backward: backward)
        try await app.waitForLink(backward ? "Last" : "First", in: body)
        let start = try await body.page().focused
        try app.pressTab(backward: backward, in: body)
        try await app.waitForNextLink(after: start, in: body)
        #expect(try await body.focusedLink() == (viewport == 24 ? 1 : backward ? 0 : 2))
        try await app.until { body.ring != nil }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theRingStaysWithPaddingWhileItsTextIsScrolledAway() async throws {
        let app = try TestWindow.showing(
            EdgeLink.between(
                """
                <div style="height:40px; overflow:hidden"><div class="box" style="height:40px; overflow:auto">
                <br><br>\(EdgeLink.link("padding:40px 0"))<br><br><br></div></div>
                """))
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        for (offset, showsText) in [(0, false), (36, true), (0, false)] {
            _ = try await body.callAsyncJavaScript(
                "document.querySelector('.box').scrollTop = offset", arguments: ["offset": offset],
                contentWorld: .defaultClient)
            body.findVisibleLink()
            let shown =
                try await showsText
                ? body.textAroundPadding().link.reduce(CGRect.null) { $0.union($1) } : body.visibleArea(ofLink: 0)
            #expect(shown.height > 8)
            try await app.until { app.showsWholeRing(around: [shown], in: body) }
            #expect(body.canBecomeKeyView)
            #expect(body.ring?.frame == shown.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)
        }
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: ["visible", "hidden"], [false, true])
    func tabRevealsThePaddedTextAcrossAWideTable(overflow: String, backward: Bool) async throws {
        let app = try TestWindow.showing(
            """
            <div style="overflow:\(overflow)">
            <table width="1600"><tr><td width="1200">\(String(repeating: "Check the blue paper.<br>", count: 120))</td>
            <td>\(EdgeLink.link("padding:1200px 0"))</td></tr></table></div>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body, backward: backward)
        let clip = try #require(body.enclosingScrollView?.contentView)
        let blank = LinkRing.margin - LinkRing.reach
        try await app.until {
            body.ring.map { ring in
                let painted = ring.bounds.insetBy(dx: blank, dy: blank)
                return painted.height < 40 && clip.bounds.contains(clip.convert(painted, from: ring))
            } == true
        }
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: ["", "; background:#ddd"], [false, true])
    func tabRevealsTheVisiblePartOfAPaddedLink(fill: String, backward: Bool) async throws {
        let space = String(repeating: "<p>Check the blue paper.</p>", count: 40)
        let app = try TestWindow.showing(
            """
            \(EdgeLink.link(text: "First"))
            \(space)
            <div style="height:24px;overflow:clip">
              <a href="https://example.org"><span style="padding:800px 0\(fill)">Read</span></a>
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
        guard fill.isEmpty else {
            #expect(ring.frame.height == 24 + 2 * LinkRing.margin)
            return
        }
        let shown = try await body.textAroundPadding().link.reduce(CGRect.null) { $0.union($1) }
        #expect(ring.frame == shown.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: ["Check the blue paper<br>", "<span style='padding:20px 0'>Check the blue paper</span><br>"])
    func aVeryLongLinkDrawsItsRingQuickly(line: String) async throws {
        let lines = String(repeating: line, count: 3_000)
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
        let update = try await body.callAsyncJavaScript(
            "const start = performance.now(); window.updateRing(); return performance.now() - start",
            contentWorld: .defaultClient)
        #expect(try #require(update as? Double) < 250)
    }

    private nonisolated static let horizontal = "height:24px; overflow:clip visible; margin-bottom:84px"
    private nonisolated static let vertical = "width:24px; overflow:visible clip; white-space:nowrap"
    private nonisolated static let sentence = "See the \(EdgeLink.link()) by noon"

    private nonisolated static let lastLink = """
        <div style="height:24px;overflow:clip visible"><a href="https://example.org">\
        <span style="display:inline-block;vertical-align:middle;padding-top:48px">\
        <b>Contact sheet</b></span></a></div>
        """

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("last line", lastLink),
            EdgeLink("visible overflow", lastLink.replacingOccurrences(of: ";overflow:clip visible", with: "")),
            EdgeLink("table", "<p>Proofs</p><table><tr><td>\(lastLink)</td></tr></table>"),
            EdgeLink("horizontal scroll bar", "<div style='width:1200px'>Proofs</div>\(lastLink)"),
            EdgeLink("wide table", "<table style='width:1200px'><tr><td>\(lastLink)</td></tr></table>"),
            EdgeLink(
                "table in a short box",
                "<div style='height:24px'><table><tr><td>\(lastLink)</td></tr></table></div>"),
        ], [false, true])
    func theLastLinkCanExtendBelowItsLine(link: EdgeLink, backward: Bool) async throws {
        let app = try TestWindow.showing(link.markup)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
        try await app.tabInto(body, backward: backward)
        try await app.waitForLink("Contact sheet", in: body)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: [false, true])
    func aTallLinkAtTheEndFillsTheNarrowReader(backward: Bool) async throws {
        let button = EdgeLink.link("display:block; padding-top:520px")
        let app = try TestWindow.showing("<div style='height:24px'>\(button)</div>")
        defer { app.close() }
        app.window.setContentSize(NSSize(width: 910, height: 960))
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView && body.bounds.width < 490 }
        #expect(body.bounds.height > 520)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
        try await app.tabInto(body, backward: backward)
        try await app.waitForLink("Contact sheet", in: body)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
    }

    @Test
    func roomForTheLastLinkTracksItsLabelWhenResizing() async throws {
        let app = try TestWindow.showing(
            """
            <style>@media(min-width:500px) { span { padding-top:0 !important } }</style>
            <div style="height:30px;overflow:auto"><div style="height:500px"></div>\(EdgeLink.link(text: "More"))</div>
            \(Self.lastLink)
            """)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.bounds.width > 500 && body.bounds.height < 75 }
        for width in [910, 1220] {
            app.window.setContentSize(NSSize(width: width, height: 720))
            try await app.until {
                (body.bounds.width > 500) == (width == 1220)
                    && (width == 1220 ? body.bounds.height < 75 : body.bounds.height > 90)
            }
            #expect(try await body.showsWholeLabel(of: "Contact sheet"))
        }
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("below", "<div style='\(horizontal)'><br><br>\(sentence)</div>"),
            EdgeLink("at the edge below", "<div style='\(horizontal)'><br><br>\(EdgeLink.link())</div>"),
            EdgeLink("across", "<div style='\(vertical)'>\(EdgeLink.link())</div>"),
            EdgeLink("to the right", "<div style='\(vertical)'>Before the opening, \(sentence)</div>"),
            EdgeLink(
                "to the left",
                "<div dir='rtl'><div style='\(vertical)'>Before the opening, \(sentence)</div></div>"),
            EdgeLink(
                "nested",
                """
                <div style='\(horizontal)'><br><br>
                <span style='display:inline-block; \(vertical)'>Before the opening, \(sentence)</span></div>
                """),
            EdgeLink("table", "<table><tr><td><div style='\(horizontal)'><br><br>\(sentence)</div></td></tr></table>"),
            EdgeLink(
                "padded words",
                """
                <div style='\(horizontal)'><a href='https://example.org'>
                <span style='display:inline-block; vertical-align:middle; padding-top:48px'><b>Contact sheet</b></span>
                </a></div>
                """),
        ], [false, true])
    func aLinkOutsideABoxThatClipsOneAxisKeepsItsLabel(link: EdgeLink, backward: Bool) async throws {
        let app = try TestWindow.showing(
            "<p>\(EdgeLink.link(text: "First"))</p>\(link.markup)<p>\(EdgeLink.link(text: "Last"))</p>")
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await body.page()
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))

        try await app.tabInto(body, backward: backward)
        try await app.waitForLink(backward ? "Last" : "First", in: body)
        try app.pressTab(backward: backward, in: body)
        try await app.waitForLink("Contact sheet", in: body)
        #expect(try await body.page().layout == before.layout)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))

        try app.pressTab(backward: backward, in: body)
        try await app.waitForLink(backward ? "First" : "Last", in: body)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
    }

    @Test(arguments: ["height:0; overflow:clip visible", "width:0; overflow:visible clip; white-space:nowrap"])
    func aPreheaderInAnEmptyBoxStaysHidden(style: String) async throws {
        let app = try TestWindow.showing(
            """
            <p>Proofs</p><div style='\(style)'>\(EdgeLink.link(text: "Preheader"))</div><p><br></p>
            <div style='\(Self.horizontal)'><br><br>\(EdgeLink.link())</div>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { !NSApp.isFullKeyboardAccessEnabled || body.canBecomeKeyView }
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
        #expect(try await body.isBlank(at: "Preheader"))
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            "<span style='display:none; opacity:0'>Details</span>", "<div style='display:none'><p>Details</p></div>",
            "<span style='visibility:hidden'>Details</span>", "<span style='opacity:0'>Details</span>",
            "<span style='opacity:0.5'>Details</span>", "<div style='float:right'>Details</div>",
        ], ["height:0; overflow:clip visible", "width:0; overflow:visible clip; white-space:nowrap"])
    func tabSkipsAPreheaderWhateverSitsInlineBesideIt(sibling: String, box: String) async throws {
        let app = try TestWindow.showing(
            """
            <p>Proofs</p><div style='\(box)'>\(EdgeLink.link(text: "Preheader"))\(sibling)</div><p><br></p>
            <p>\(EdgeLink.link())</p>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)
        #expect(try await body.isBlank(at: "Preheader"))
    }

    private nonisolated static let preheader = EdgeLink.link(text: "Preheader")
    private nonisolated static let scroller = "display:inline-block; width:120px; overflow:auto; white-space:nowrap"

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func tabSkipsAllThePreviewsInALongNewsletter() async throws {
        let preview = "<div style='height:0;overflow:clip visible'>\(Self.preheader)</div>"
        let app = try TestWindow.showing(String(repeating: preview, count: 200) + "<p>\(EdgeLink.link())</p>")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let stops = try await body.callAsyncJavaScript(
            "return [...document.links].filter(link => link.tabIndex >= 0).map(link => link.textContent)",
            contentWorld: .defaultClient)
        #expect(stops as? [String] == ["Contact sheet"])
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func clearingAMessageCancelsItsPendingTabStop() async throws {
        let app = try TestWindow.showing(EdgeLink.link())
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        body.findVisibleLink()
        body.clearLinks()
        _ = try await body.callAsyncJavaScript("return 0", contentWorld: .defaultClient)
        await app.settle()
        #expect(!body.canBecomeKeyView)
        body.findVisibleLink()
        try await app.until { body.canBecomeKeyView }
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            "\(preheader)<span><div>Details</div></span>", "\(preheader)<b><span><p></p></span></b>",
            "<span><div>\(preheader)</div></span>",
            "\(preheader)<span><table><tr><td>Details</td></tr></table></span>",
            "\(preheader)<span style='display:contents'><div>Details</div></span>",
            "\(preheader)<span><div>Details</div></span><div>More</div>",
            "<span><div style='opacity:0.9'>\(preheader)</div></span>",
            "<span style='\(scroller)'>\(preheader) by the window, before noon</span>",
            "<span style='display:contents; opacity:0.5'>\(preheader)</span>",
            "\(preheader)<ruby>字<rt>ji</rt></ruby>",
        ], ["height:0; overflow:clip visible", "width:0; overflow:visible clip; white-space:nowrap"])
    func tabStopsAtAPreheaderOnlyIfWebKitPaintsIt(contents: String, box: String) async throws {
        let app = try TestWindow.showing(
            """
            <p>Proofs</p><div style='\(box)'>\(contents)</div><p><br><br><br></p><p>\(EdgeLink.link())</p>
            """)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let isPainted = try await !body.isBlank(at: "Preheader")
        try await app.tabInto(body)
        try await app.waitForLink(isPainted ? "Preheader" : "Contact sheet", in: body)
        #expect(try await body.showsWholeLabel(of: isPainted ? "Preheader" : "Contact sheet"))
    }

    @Test
    func checkingAHiddenPreheaderLeavesEverythingWhereItWas() async throws {
        let app = try TestWindow.showing(
            """
            \(String(repeating: "<p>Check the blue paper.</p>", count: 60))
            <table width="1600" cellpadding="0" cellspacing="0"><tr><td width="800">Proofs</td>
            <td><div style='height:0; overflow:clip visible'>\(Self.preheader)</div></td></tr></table><p>End</p>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        func offset(setting value: Int? = nil) async throws -> Double? {
            try await body.callAsyncJavaScript(
                """
                const table = document.querySelector('delight-table');
                if (value !== null) table.scrollLeft = value;
                return table.scrollLeft;
                """, arguments: ["value": value ?? NSNull()], contentWorld: .defaultClient) as? Double
        }
        #expect(try await offset(setting: 30) == 30)
        let before = try await body.page()
        body.findVisibleLink()
        #expect(try await offset() == 30)
        await app.settle()
        #expect(try await body.page() == before)
        #expect(!body.canBecomeKeyView)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            "<div style='\(vertical)'><span style='display:inline-block; width:1600px'></span>\(sentence)</div>",
            """
            <div style='height:24px; overflow:clip visible'>
            <span style='display:inline-block; height:1600px'></span><br>\(sentence)</div>
            """,
        ])
    func aLinkFarOutsideItsBoxKeepsItsLabel(markup: String) async throws {
        let app = try TestWindow.showing(EdgeLink.between(markup))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        #expect(max(body.bounds.width, body.bounds.height) < 1000)
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)
        #expect(try await body.showsWholeLabel(of: "Contact sheet"))
    }

    @Test(arguments: [
        EdgeLink("inside the box", "<div style='\(horizontal)'><img src='IMAGE'><br>\(sentence)</div>"),
        EdgeLink(
            "beside the box",
            """
            <img src='IMAGE' style='float:left; width:90%'>
            <div style='height:24px; overflow:clip visible'>\(EdgeLink.link("white-space:nowrap"))</div>
            """),
    ])
    func aLinkThatAnImagePushesOutOfItsBoxKeepsItsLabel(link: EdgeLink) async throws {
        let image = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                .representation(using: .png, properties: [:]))
        let source = "data:image/png;base64,\(image.base64EncodedString())"
        let app = try TestWindow.showing(
            "<div style='height:300px'>\(link.markup.replacingOccurrences(of: "IMAGE", with: source))</div>")
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        let deadline = ContinuousClock.now + .seconds(5)
        while try await body.label("Contact sheet").box.minY < 80 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        while try await !body.showsWholeLabel(of: "Contact sheet") {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test
    func aBoxExtendsOnlyAsFarAsItsLink() async throws {
        let app = try TestWindow.showing(
            """
            <div class='box' style='overflow:clip visible'>\(EdgeLink.link())</div>
            <div class='box' style='width:24px; overflow:clip visible; white-space:nowrap'>\(EdgeLink.link())</div>
            <div class='box' style='\(Self.horizontal)'><br><br>\(EdgeLink.link())</div>
            \(String(repeating: "<p>Check the blue paper.</p>", count: 60))
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        let result = try await body.callAsyncJavaScript(
            """
            return [...document.querySelectorAll('.box')].map(box => {
              const {outlineStyle, outlineOffset} = getComputedStyle(box);
              const reach = box.querySelector('a').getBoundingClientRect().bottom - box.getBoundingClientRect().bottom;
              return outlineStyle === 'none' ? 0 : parseFloat(outlineOffset) - Math.ceil(reach) + 1;
            });
            """, contentWorld: .defaultClient)
        #expect(result as? [Double] == [0, 0, 1])
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: ["opacity:0", "height:0; overflow:clip visible"])
    func theRingHidesWithALinkThatDisappearsInANarrowReader(style: String) async throws {
        let app = try TestWindow.showing(
            "<style>@media (max-width:500px) { .wide { \(style) } }</style>"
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
            try await app.until { body.ring == nil }
        }
        #expect(app.window.firstResponder === body)
        try app.pressTab(backward: false, in: body)
        try await app.waitForLink("Contact sheet", in: body)
        try await app.until { body.ring != nil }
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

    private nonisolated static let gray = "display:inline-block; padding:8px 20px; background:#eee"
    private nonisolated static let blue = "display:inline-block; padding:8px 20px; background:#0a66ff; color:#fff"

    private nonisolated static let photo = "<img src='\(pixel)' width='120' height='40' style='display:block'>"

    private nonisolated static func crowded(_ style: String, around: String = "") -> String {
        "<div style='\(around)'>Before the opening<br>\(EdgeLink.link(style))<br>We need an extra copy.</div>"
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("at the edge", crowded(gray)),
            EdgeLink("inset", crowded(gray, around: "padding-left:40px")),
            EdgeLink("centered", crowded("\(gray); border-radius:8px", around: "text-align:center")),
            EdgeLink("between tight lines", crowded(blue, around: "line-height:1.2")),
            EdgeLink("pill", crowded("\(blue); border-radius:20px", around: "line-height:1.2; padding-left:40px")),
            EdgeLink(
                "fixed height",
                crowded(
                    "display:inline-block; width:200px; line-height:40px; background:#111; color:#fff",
                    around: "line-height:1.2")),
            EdgeLink("fractional", crowded("\(gray); margin-top:0.3px", around: "font-size:15.4px")),
            EdgeLink("inline", crowded("padding:3px 8px; background:#ddd")),
            EdgeLink(
                "table",
                """
                <table cellpadding='0' cellspacing='0'><tr><td>Before the opening</td></tr>
                <tr><td>\(EdgeLink.link(gray))</td></tr><tr><td>We need an extra copy.</td></tr></table>
                """),
        ])
    func aButtonsRingLeavesTheLinesAroundItClear(link: EdgeLink) async throws {
        let app = try TestWindow.showing(EdgeLink.between(link.markup))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await body.page()
        let above = try await body.ink(of: "Before the opening")
        let below = try await body.ink(of: "We need an extra copy.")
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)

        let ring = try #require(body.ring)
        let button = try #require(try await body.page().focused.first)
        #expect(try await body.box(ofText: "Before the opening").maxY > button.minY - LinkRing.reach)
        #expect(try !ring.paints(overAnyOf: above + below))
        #expect(try await !ring.paints(over: body.box(ofText: "Contact sheet")))
        #expect(try ring.isUnbroken(around: button))
        #expect(ring.frame == button.insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral)

        let page = try #require(Rendering(app.host))
        let sides = try ring.strokes(around: button).map { stroke in
            try stroke.points.map { try #require(page.color(at: app.host.convert($0, from: body))) }
        }
        try #require(sides.allSatisfy { $0.count >= 6 })
        let middles = sides.map { $0[$0.count / 2] }
        #expect(middles.allSatisfy { !$0.differs(from: middles[0]) })
        #expect(sides[0].elementsEqual(sides[2]) { !$0.differs(from: $1) })
        #expect(try await body.page().layout == before.layout)
        #expect(try await body.label("Contact sheet").isUnderPointer)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            ("#252525", "#0a3674"), ("#ffffff", "#0a66ff"), ("#ffffff", "#ffc600"), ("#808080", "#767676"),
            ("#ff9500", "#34c759"), ("#5ac8fa", "#1aa9ff"), ("#000000", "#ffffff"),
        ], [(false, false), (true, false), (false, true), (true, true)])
    func theRingStandsOutFromAnySendersColors(
        colors: (page: String, button: String), setting: (dark: Bool, increased: Bool)
    ) async throws {
        let getter = #selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast)
        let simulated: @convention(block) (AnyObject) -> Bool = { _ in setting.increased }
        let restore = replace(try #require(class_getInstanceMethod(NSWorkspace.self, getter)), with: simulated)
        defer { restore() }
        let button = "display:inline-block; padding:8px 20px; background:\(colors.button)"
        let app = try TestWindow.showing(Self.crowded(button, around: "line-height:1.2; background:\(colors.page)"))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: setting.dark ? .darkAqua : .aqua)
        app.window.colorSpace = .sRGB
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await app.paintedPage(colors.page, around: colors.button, in: body)
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        try await app.expectTheRingToStandOut(from: before, by: setting.increased ? 4.5 : 3, in: body)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            ("#ffffff", "#000000"), ("#000000", "#ffffff"), ("#f5f5f5", "#252525"), ("#252525", "#f5f5f5"),
            ("#dddddd", "#000000"), ("#000000", "#dddddd"), ("#ffffff", "#333333"), ("#333333", "#ffffff"),
        ],
        [("#0067F4", false), ("#F4B90E", false), ("#1AA9FF", true), ("#FFFF1A", true)])
    func theRingStandsOutWhereLightMeetsDark(
        colors: (padding: String, page: String), accent: (hex: String, dark: Bool)
    ) async throws {
        let tone = try SRGB(hex: accent.hex)
        let color = NSColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: 0.5)
        let getter = #selector(getter: NSColor.keyboardFocusIndicatorColor)
        let simulated: @convention(block) (AnyObject) -> NSColor = { _ in color }
        let restore = replace(try #require(class_getClassMethod(NSColor.self, getter)), with: simulated)
        defer { restore() }
        let cards = [2, 3, 4].map { padding in
            """
            <div style='overflow:hidden; margin:20px; padding:\(padding)px; background:\(colors.padding)'>
            \(EdgeLink.link("display:block; height:24px"))</div>
            """
        }
        let app = try TestWindow.showing(
            "<div style='background:\(colors.page); overflow:hidden'>\(cards.joined())</div>")
        defer { app.close() }
        app.window.appearance = NSAppearance(named: accent.dark ? .darkAqua : .aqua)
        app.window.colorSpace = .sRGB
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let before = try await app.paintedPage(colors.page, around: colors.padding, in: body)
        try await app.tabInto(body)
        for card in cards.indices {
            #expect(try await body.focusedLink() == card)
            let link = try await body.page().focused
            let frame = try #require(link.first).insetBy(dx: -LinkRing.margin, dy: -LinkRing.margin).integral
            try await app.until { body.ring?.frame == frame }
            try await app.expectTheRingToStandOut(from: before, by: 3, in: body)
            guard card < cards.count - 1 else { return }
            try app.pressTab(backward: false, in: body)
            try await app.waitForNextLink(after: link, in: body)
        }
    }

    @Test(
        arguments: [
            "#0067F4", "#1AA9FF", "#D32127", "#FF7A80", "#EC7002", "#FFB33A", "#F4B90E", "#FFFF1A", "#4EAB30",
            "#8DF56C", "#842685", "#DC78DE", "#EC398D", "#FF77D4", "#8C8C8C", "#000000", "#FFFFFF",
        ], [false, true])
    func everyAccentShowsOnAnyColorAndWhereLightMeetsDark(hex: String, dark: Bool) throws {
        let accent = try SRGB(hex: hex)
        for increased in [false, true] {
            let tones = LinkRing.Tones(accent: accent, dark: dark, increased: increased)
            #expect([0, 37, 51, 221, 245, 255].allSatisfy { tones.middle.contrast(with: SRGB(gray: $0)) >= 3 })
            #expect(OKLCH(accent).chroma < 0.02 || abs(OKLCH(tones.middle).hue - OKLCH(accent).hue) < 6)
            let least = (0...255).map { SRGB(gray: UInt8($0)) }
                .map { max(tones.inner.contrast(with: $0), tones.outer.contrast(with: $0)) }.min()
            #expect(try #require(least) >= (increased ? 4.5 : 3))
            let ownPages = (dark ? [30, 37] : [255, 245]).map { SRGB(gray: $0) }
            #expect(ownPages.allSatisfy { min(tones.middle.contrast(with: $0), tones.outer.contrast(with: $0)) >= 3 })
        }
    }

    @Test(arguments: [(from: 2, to: 1), (from: 1, to: 2)])
    func theRingRealignsOnADisplayWithAnotherScale(scales: (from: CGFloat, to: CGFloat)) throws {
        let window = ScaledWindow(
            contentRect: CGRect(x: 0, y: 0, width: 120, height: 80), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.scale = scales.from
        let link = CGRect(x: 24.5, y: 24.5, width: 60, height: 24)
        func focusedRing() -> LinkRing {
            let ring = LinkRing()
            window.contentView?.addSubview(ring)
            ring.surround([.init(box: link, topInset: 0, bottomInset: 0, corner: 0)])
            return ring
        }
        let ring = focusedRing()
        window.displayIfNeeded()
        let layer = try #require(ring.layer)
        layer.displayIfNeeded()
        try #require(!layer.needsDisplay())

        window.scale = scales.to
        ring.viewDidChangeBackingProperties()
        #expect(layer.needsDisplay())
        #expect(try ring.strokes(around: link) == focusedRing().strokes(around: link))
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            ("font:20px/24px Verdana", "Équipe"), ("font:20px/24px Verdana; text-transform:uppercase", "équipe"),
            ("font:20px/26px Verdana", "Ấn phẩm"), ("font:italic bold 20px/24px Georgia", "Équipe"),
            ("line-height:1.2", "Équipe"),
        ])
    func aButtonsRingLeavesAccentsBelowItClear(style: String, line: String) async throws {
        let app = try TestWindow.showing(
            EdgeLink.between("<div style='\(style)'>\(EdgeLink.link(Self.gray))<br>\(line)</div>"))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let letters = try await body.ink(of: line)
        try await app.tabInto(body)
        try await app.waitForLink("Contact sheet", in: body)
        let ring = try #require(body.ring)
        let button = try #require(try await body.page().focused.first)
        #expect(letters.contains { $0.y < button.maxY + LinkRing.reach })
        #expect(try !ring.paints(overAnyOf: letters))
        #expect(try await !ring.paints(over: body.box(ofText: "Contact sheet")))
        #expect(try ring.isUnbroken(around: button))
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func aButtonsRingLeavesAccentsInItsLabelClear() async throws {
        let label = "Ấn phẩm"
        let style = "display:inline-block; font:20px/22px Georgia; background:#eee; padding:4px 20px"
        let app = try TestWindow.showing(
            EdgeLink.between(
                "<div style='font:20px/24px Verdana'>ORDER READY<br>\(EdgeLink.link(style, text: label))</div>"))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let letters = try await body.ink(of: label, insideButton: true)
        let line = try await body.box(ofText: label)
        #expect(letters.contains { $0.y < line.minY })
        let above = try await body.ink(of: "ORDER READY")
        try await app.tabInto(body)
        try await app.waitForLink(label, in: body)
        let ring = try #require(body.ring)
        let button = try #require(try await body.page().focused.first)
        #expect(try !ring.paints(overAnyOf: letters + above))
        #expect(try ring.isUnbroken(around: button))
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func aButtonWithACroppedImageLeavesTheNextLineClear() async throws {
        let label = """
            <span style="display:block;width:120px;height:40px;overflow:hidden">
            <img src="\(Self.pixel)" width="120" height="120" style="display:block"></span>
            """
        let button = EdgeLink.link("display:inline-block;vertical-align:top;padding:8px;background:#eee", text: label)
        let app = try TestWindow.showing(
            EdgeLink.between("<div style='font:20px/24px Verdana'>\(button)<br>Équipe</div>"))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let below = try await body.ink(of: "Équipe")
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        let ring = try #require(body.ring)
        let box = try await body.linkBox()
        try #require(box.height == 56)
        #expect(below.contains { $0.y < box.maxY + LinkRing.reach })
        #expect(try !ring.paints(overAnyOf: below))
        #expect(try !ring.paints(over: box.insetBy(dx: 8, dy: 8)))
        #expect(try ring.isUnbroken(around: box))
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            ("padding:4px; border-radius:14px", photo), ("padding:4px 6px; border-radius:12px", "Contact sheet"),
            ("padding:4px; border-radius:50px", photo),
        ])
    func aRoundedRingLeavesTheCornersOfItsLabelClear(style: String, label: String) async throws {
        let button = EdgeLink.link("display:inline-block; background:#ddd; \(style)", text: label)
        let app = try TestWindow.showing(
            EdgeLink.between(
                "<div style='line-height:1.1; padding-left:40px'>Before the opening<br>\(button)<br>Équipe</div>"))
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        let above = try await body.ink(of: "Before the opening")
        try await app.tabInto(body)
        try await app.until { body.ring != nil }
        let ring = try #require(body.ring)
        let boxes = try await body.page().focused
        let isPhoto = label == Self.photo
        let content = isPhoto ? try #require(boxes.last) : try await body.box(ofText: label)
        #expect(boxes.count == (isPhoto ? 2 : 1))
        #expect(try !ring.paints(over: content))
        #expect(try !ring.paints(overAnyOf: above))
        #expect(try ring.isUnbroken(around: boxes[0]))
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            EdgeLink("button with room", crowded("\(gray); margin:8px 0", around: "padding-left:40px")),
            EdgeLink("words", crowded("", around: "line-height:1.2; padding-left:40px")),
            EdgeLink(
                "image",
                """
                <div style='line-height:1.2; padding-left:40px'>Before the opening<br>
                \(EdgeLink.link("display:inline-block", text: photo))
                <br>We need an extra copy.</div>
                """),
        ])
    func theSystemDrawsTheRingWhenNoButtonIsCrowded(link: EdgeLink) async throws {
        let app = try TestWindow.showing(EdgeLink.between(link.markup))
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        try await app.tabInto(body)
        await app.settle()
        #expect(body.ring == nil)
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

private struct PaddedText {
    let link: [CGRect]
    let nearby: [CGRect]
    let isPaddingUnderPointer: Bool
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

extension MessageWebView {
    fileprivate func textAroundPadding() async throws -> PaddedText {
        let result = try await callAsyncJavaScript(
            """
            const sides = box => [box.x, box.y, box.width, box.height];
            const link = document.activeElement, parts = [link, ...link.querySelectorAll('*')];
            const boxes = () => parts.flatMap(part => [...part.getClientRects()])
              .filter(box => box.width && box.height);
            const area = link.closest('delight-table')?.getBoundingClientRect() ?? {bottom: innerHeight};
            const lowest = boxes().sort((a, b) => b.bottom - a.bottom)[0];
            const edge = Math.min(lowest.bottom, area.bottom) - 1;
            const middle = lowest.left + lowest.width / 2;
            const hit = document.elementsFromPoint(middle, edge).some(hit => link.contains(hit));
            const styles = parts.map(part => part.getAttribute('style'));
            for (const part of parts.filter(part => part.localName !== 'img')) {
              part.style.setProperty('padding-block', '0', 'important');
              part.style.setProperty('border-block', 'none', 'important');
            }
            const bare = boxes().map(sides);
            parts.forEach((part, i) => {
              if (styles[i] === null) part.removeAttribute('style'); else part.setAttribute('style', styles[i]);
            });
            const nearby = [], texts = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            while (texts.nextNode()) {
              if (link.contains(texts.currentNode) || !texts.currentNode.data.trim()) continue;
              const range = new Range();
              range.selectNodeContents(texts.currentNode);
              nearby.push(...[...range.getClientRects()].map(sides));
            }
            return {link: bare, nearby, hit};
            """, contentWorld: .defaultClient)
        let values = try #require(result as? [String: Any])
        func boxes(_ key: String) throws -> [CGRect] {
            try #require(values[key] as? [[Double]]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
        }
        let link = try boxes("link").sorted { ($0.minY, -$0.width) < ($1.minY, -$1.width) }
            .reduce(into: [CGRect]()) { pieces, box in
                if !pieces.contains(where: { $0.insetBy(dx: -0.1, dy: -0.1).contains(box) }) { pieces.append(box) }
            }
        let onOtherLines = try boxes("nearby").filter { text in
            link.allSatisfy { $0.minY >= text.maxY || $0.maxY <= text.minY }
        }
        return PaddedText(
            link: link, nearby: onOtherLines, isPaddingUnderPointer: try #require(values["hit"] as? Bool))
    }

    func showsWholeLabel(of name: String) async throws -> Bool {
        let link = try await label(name)
        let area = link.box.insetBy(dx: -8, dy: -8).intersection(bounds).integral
        let part = try await snapshot(area)
        let whole = try await snapshot(bounds)
        let background = try #require(part.color(at: CGPoint(x: area.maxX - 1, y: area.minY + 1)))
        func hasInk(from left: CGFloat) -> Bool {
            points(in: CGRect(x: left, y: link.box.minY, width: 8, height: link.box.height))
                .contains { part.color(at: $0)?.differs(from: background) == true }
        }
        return link.isUnderPointer
            && hasInk(from: link.box.minX) && hasInk(from: link.box.maxX - 8)
            && points(in: area).allSatisfy { point in
                guard let one = part.color(at: point), let other = whole.color(at: point) else { return false }
                return !one.differs(from: other)
            }
    }

    fileprivate func isBlank(at name: String) async throws -> Bool {
        try await isBlank(in: label(name).box.intersection(bounds))
    }

    fileprivate func focusedLink() async throws -> Int? {
        try await callAsyncJavaScript(
            "return [...document.links].indexOf(document.activeElement)", contentWorld: .defaultClient) as? Int
    }

    fileprivate func hitsLink(_ index: Int, at point: CGPoint) async throws -> Bool {
        try await callAsyncJavaScript(
            "return document.links[index].contains(document.elementFromPoint(x, y))",
            arguments: ["index": index, "x": point.x, "y": point.y], contentWorld: .defaultClient) as? Bool == true
    }

    fileprivate func visibleArea(ofLink index: Int) async throws -> CGRect {
        let result = try await callAsyncJavaScript(
            """
            const link = document.links[index], clip = link.closest('.box').getBoundingClientRect();
            const boxes = [link, ...link.querySelectorAll('*')].flatMap(part => [...part.getClientRects()]);
            return boxes.map(box => {
              const left = Math.max(box.left, clip.left), top = Math.max(box.top, clip.top);
              return [left, top, Math.min(box.right, clip.right) - left, Math.min(box.bottom, clip.bottom) - top];
            }).filter(([, , width, height]) => width > 0 && height > 0);
            """, arguments: ["index": index], contentWorld: .defaultClient)
        return try #require(result as? [[Double]]).reduce(CGRect.null) { area, box in
            area.union(CGRect(x: box[0], y: box[1], width: box[2], height: box[3]))
        }
    }

    fileprivate func isBlank(in area: CGRect) async throws -> Bool {
        let whole = try await snapshot(bounds)
        let background = try #require(whole.color(at: CGPoint(x: bounds.maxX - 2, y: area.midY)))
        return !area.isEmpty && points(in: area).allSatisfy { whole.color(at: $0)?.differs(from: background) == false }
    }

    private func points(in area: CGRect) -> [CGPoint] {
        stride(from: area.minY + 0.25, to: area.maxY, by: 0.5).flatMap { row in
            stride(from: area.minX + 0.25, to: area.maxX, by: 0.5).map { CGPoint(x: $0, y: row) }
        }
    }

    fileprivate func label(_ name: String) async throws -> (box: CGRect, isUnderPointer: Bool) {
        let result = try await callAsyncJavaScript(
            """
            const link = [...document.links].find(link => link.textContent.trim() === name);
            const texts = document.createTreeWalker(link, NodeFilter.SHOW_TEXT);
            while (texts.nextNode().data.trim() !== name) {}
            const range = new Range();
            range.selectNodeContents(texts.currentNode);
            const {left, top, width, height} = range.getBoundingClientRect();
            const hit = [.1, .5, .9].every(at =>
              document.elementsFromPoint(left + width * at, top + height / 2).some(hit => link.contains(hit)));
            return [left, top, width, height, Number(hit)];
            """, arguments: ["name": name], contentWorld: .defaultClient)
        let values = try #require(result as? [Double])
        return (CGRect(x: values[0], y: values[1], width: values[2], height: values[3]), values[4] == 1)
    }

    private func snapshot(_ area: CGRect) async throws -> Snapshot {
        try #require(!area.isEmpty && bounds.contains(area))
        let configuration = WKSnapshotConfiguration()
        configuration.rect = area
        let image = try await takeSnapshot(configuration: configuration)
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        return Snapshot(bitmap: bitmap, area: area)
    }
}

@MainActor
private struct Snapshot {
    let bitmap: NSBitmapImageRep
    let area: CGRect

    func color(at point: CGPoint) -> NSColor? {
        let scale = CGFloat(bitmap.pixelsWide) / area.width
        return bitmap.colorAt(x: Int((point.x - area.minX) * scale), y: Int((point.y - area.minY) * scale))?
            .usingColorSpace(.sRGB)
    }
}

extension MessageWebView {
    fileprivate func box(ofText name: String) async throws -> CGRect {
        let result = try await callAsyncJavaScript(
            """
            const texts = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            while (texts.nextNode().data.trim() !== name) {}
            const range = new Range();
            range.selectNodeContents(texts.currentNode);
            const {left, top, width, height} = range.getBoundingClientRect();
            return [left, top, width, height];
            """, arguments: ["name": name], contentWorld: .defaultClient)
        let sides = try #require(result as? [Double])
        return CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
    }

    fileprivate func linesOutsideLinks() async throws -> [CGRect] {
        let result = try await callAsyncJavaScript(
            """
            const texts = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            const range = new Range(), lines = [];
            while (texts.nextNode()) {
              if (!texts.currentNode.data.trim() || texts.currentNode.parentElement.closest('a')) continue;
              range.selectNodeContents(texts.currentNode);
              lines.push(...[...range.getClientRects()].map(box => [box.x, box.y, box.width, box.height]));
            }
            return lines;
            """, contentWorld: .defaultClient)
        return try #require(result as? [[Double]]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
    }

    fileprivate func linkBox() async throws -> CGRect {
        let result = try await callAsyncJavaScript(
            """
            const {left, top, width, height} = document.links[0].getBoundingClientRect();
            return [left, top, width, height];
            """, contentWorld: .defaultClient)
        let sides = try #require(result as? [Double])
        return CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
    }

    fileprivate func ink(of name: String, insideButton: Bool = false) async throws -> [CGPoint] {
        let line = try await box(ofText: name)
        let area = line.insetBy(dx: -4, dy: -line.height / 4).intersection(bounds).integral
        let button = try await linkBox().insetBy(dx: -0.5, dy: -0.5)
        let page = try await snapshot(area)
        let background = try #require(page.color(at: CGPoint(x: area.maxX - 1, y: line.midY)))
        let ink = points(in: area).filter { point in
            let inRegion = insideButton ? button.insetBy(dx: 1, dy: 1).contains(point) : !button.contains(point)
            return inRegion && page.color(at: point)?.differs(from: background) == true
        }
        try #require(!ink.isEmpty)
        return ink
    }
}

private func replace(_ method: Method, with block: Any) -> () -> Void {
    let replacement = imp_implementationWithBlock(block)
    let original = method_setImplementation(method, replacement)
    return {
        method_setImplementation(method, original)
        imp_removeBlock(replacement)
    }
}

private final class ScaledWindow: NSWindow {
    var scale: CGFloat = 2
    override var backingScaleFactor: CGFloat { scale }
}

private struct Stroke: Equatable {
    static let step: CGFloat = 0.5

    let points: [CGPoint]
    let colors: [NSColor]
}

extension LinkRing {
    fileprivate func strokes(around button: CGRect) throws -> [Stroke] {
        let image = try #require(bitmapImageRepForCachingDisplay(in: bounds))
        cacheDisplay(in: bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / bounds.width
        let sides: [(across: CGFloat, down: CGFloat)] = [(0, -1), (1, 0), (0, 1), (-1, 0)]
        let distances = Array(stride(from: Stroke.step / 2, to: max(bounds.width, bounds.height), by: Stroke.step))
        return sides.map { side in
            let points = distances.map { distance in
                CGPoint(x: button.midX + side.across * distance, y: button.midY + side.down * distance)
            }
            let pixels = points.filter(frame.contains).compactMap { point -> (CGPoint, NSColor)? in
                let column = Int((point.x - frame.minX) * scale)
                let row = Int((point.y - frame.minY) * scale)
                guard let color = image.colorAt(x: column, y: row), color.alphaComponent > 0.05 else { return nil }
                return (point, color)
            }
            return Stroke(points: pixels.map(\.0), colors: pixels.map(\.1))
        }
    }

    fileprivate func paints(overAnyOf points: [CGPoint]) throws -> Bool {
        let image = try #require(bitmapImageRepForCachingDisplay(in: bounds))
        cacheDisplay(in: bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / bounds.width
        return points.lazy.filter { self.frame.contains($0) }.contains { point in
            let column = Int((point.x - self.frame.minX) * scale)
            let row = Int((point.y - self.frame.minY) * scale)
            return (image.colorAt(x: column, y: row)?.alphaComponent ?? 0) > 0.05
        }
    }

    fileprivate func isUnbroken(around button: CGRect) throws -> Bool {
        let image = try #require(bitmapImageRepForCachingDisplay(in: bounds))
        cacheDisplay(in: bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / bounds.width
        let area = button.offsetBy(dx: -frame.minX, dy: -frame.minY)
        guard bounds.contains(area), !area.isEmpty else { return false }
        func pixels(_ start: CGFloat, _ end: CGFloat) -> Range<Int> { Int(start * scale)..<Int(end * scale) }
        func isFull(_ columns: Range<Int>, _ rows: Range<Int>) -> Bool {
            let painted = columns.lazy.flatMap { column in rows.map { image.colorAt(x: column, y: $0) } }
                .count { ($0?.alphaComponent ?? 0) > 0.3 }
            return CGFloat(painted) >= 3 * scale
        }
        let sides = [pixels(0, area.midX), pixels(area.midX, bounds.maxX)]
        let ends = [pixels(0, area.midY), pixels(area.midY, bounds.maxY)]
        return pixels(area.minX, area.maxX).allSatisfy { column in
            ends.allSatisfy { isFull(column..<column + 1, $0) }
        }
            && pixels(area.minY, area.maxY).allSatisfy { row in
                sides.allSatisfy { isFull($0, row..<row + 1) }
            }
    }

    fileprivate func paints(over text: CGRect) throws -> Bool {
        let image = try #require(bitmapImageRepForCachingDisplay(in: bounds))
        cacheDisplay(in: bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / bounds.width
        let area = text.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(bounds)
        guard !area.isNull else { return false }
        return (Int(area.minX * scale)..<Int(area.maxX * scale)).contains { column in
            (Int(area.minY * scale)..<Int(area.maxY * scale)).contains { row in
                (image.colorAt(x: column, y: row)?.alphaComponent ?? 0) > 0.05
            }
        }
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

    fileprivate func paintedPage(
        _ page: String, around link: String, in body: MessageWebView
    ) async throws -> SurfaceImage {
        let colors = try [page, link].map(SRGB.init(hex:)).map { color in
            let bytes = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
            return SampledColor(red: bytes[0], green: bytes[1], blue: bytes[2])
        }
        let box = try await body.linkBox()
        let places = [CGPoint(x: body.bounds.maxX - 4, y: 4), CGPoint(x: box.maxX - 3, y: box.midY)]
            .map { host.convert($0, from: body) }
        try await until {
            guard let image = try? SurfaceImage(host) else { return false }
            return zip(places, colors).allSatisfy { !image.color(at: $0).differs(from: $1) }
        }
        return try SurfaceImage(host)
    }

    fileprivate func expectTheRingToStandOut(
        from before: SurfaceImage, by least: Double, in body: MessageWebView
    ) async throws {
        let after = try SurfaceImage(host)
        let ring = try #require(body.ring)
        let strokes = try ring.strokes(around: try #require(try await body.page().focused.first))
        #expect(strokes.allSatisfy { $0.colors == strokes[0].colors })
        #expect(strokes.allSatisfy { $0.colors.count { $0.alphaComponent == 1 } >= 6 })
        for stroke in strokes {
            let places = stroke.points.map { host.convert($0, from: body) }
            let contrasts = places.map { after.color(at: $0).contrast(with: before.color(at: $0)) }
            let crossesColors = Set(places.map(before.color)).count > 1
            let contrastsOverOnePoint = zip(contrasts, contrasts.dropFirst()).map { min($0, $1) }
            #expect(contrastsOverOnePoint.contains { $0 >= (crossesColors ? 3 : least) }, "\(contrasts)")
        }
    }

    fileprivate func wait(for ready: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try await !ready() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    fileprivate func paintedText(lines count: Int, in body: MessageWebView) async throws -> SurfaceImage {
        try await wait {
            let lines = try await body.linesOutsideLinks().map { host.convert($0, from: body) }
            let image = try SurfaceImage(host)
            return lines.count == count && lines.allSatisfy { image.textContrast(in: $0) > 4.5 }
        }
        return try SurfaceImage(host)
    }

    fileprivate func moveToDisplay(withScale scale: CGFloat) {
        let previous = window.backingScaleFactor
        window.scale = scale
        NotificationCenter.default.post(
            name: NSWindow.didChangeBackingPropertiesNotification, object: window,
            userInfo: [NSWindow.oldScaleFactorUserInfoKey: previous])
    }

    fileprivate func clearSpaceBetweenRingAndText(
        around box: CGRect, in body: MessageWebView, since unfocused: SurfaceImage, scale: CGFloat
    ) throws -> (above: CGFloat, below: CGFloat) {
        let focused = try SurfaceImage(host)
        let background = unfocused.color(at: host.convert(CGPoint(x: body.bounds.maxX - 4, y: 4), from: body))
        let area = box.insetBy(dx: -LinkRing.margin, dy: -20).integral
        let columns = Array(stride(from: area.minX + 0.5 / scale, to: area.maxX, by: 1 / scale))
        let rows = Array(stride(from: area.minY + 0.5 / scale, to: area.maxY, by: 1 / scale))
        func places(in row: CGFloat) -> [CGPoint] {
            columns.map { host.convert(CGPoint(x: $0, y: row), from: body) }
        }
        let ring = rows.filter { row in
            places(in: row).contains { focused.color(at: $0).differs(from: unfocused.color(at: $0)) }
        }
        let text = rows.filter { row in
            places(in: row).contains { unfocused.color(at: $0).differs(from: background) }
        }
        let (top, bottom) = (try #require(ring.first), try #require(ring.last))
        let above = try #require(text.last { $0 < box.minY })
        let below = try #require(text.first { $0 > box.maxY })
        return (top - above - 1 / scale, below - bottom - 1 / scale)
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

    fileprivate func waitForNextLink(after link: [CGRect], in body: MessageWebView) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try await [link, []].contains(body.page().focused) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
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
