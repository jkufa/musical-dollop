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

extension MessageWebView {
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
        let area = try await label(name).box.intersection(bounds)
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
