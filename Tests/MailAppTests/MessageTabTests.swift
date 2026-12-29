import AppKit
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

extension HotkeyTests {
    private nonisolated static let hiddenLinks = """
        <a href="https://example.org/a" style="display:none">Preheader</a>
        <div style="visibility:hidden"><a href="https://example.org/b">Unseen</a></div>
        <a href="https://example.org/c"></a><p>&lt;a href="https://example.org/d"&gt;</p>
        <div style="opacity:0"><a href="https://example.org/e">Transparent</a></div>
        <div style="max-height:0; overflow:hidden"><p><a href="https://example.org/f">Preview</a></p></div>
        <div style="height:12px; overflow:hidden"><br><a href="https://example.org/g">Clipped</a></div>
        <div style="height:0; overflow:clip visible"><a href="https://example.org/h">Unpainted</a></div>
        <div style="width:0; overflow:visible clip"><span><a href="https://example.org/i">Empty</a></span></div>
        """

    @Test(arguments: ["<p>No links</p>", hiddenLinks], [false, true])
    func tabSkipsAMessageWithNothingToFocus(markup: String, zen: Bool) async throws {
        let app = try TestWindow.showing(markup)
        defer { app.close() }
        let body = try await app.loadedBody()
        #expect(!body.canBecomeKeyView && body.acceptsFirstResponder)
        for backward in [false, true] {
            try await app.startTabbing(zen: zen)
            for _ in 0..<40 {
                app.tab(backward: backward)
                await app.settle()
                #expect(app.window.firstResponder !== body)
            }
        }
        try #require(app.window.makeFirstResponder(body))
        #expect(app.window.firstResponder === body)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [
            "<p>\(paper)</p>", "<span style='opacity:0.9'>\(paper)</span>", "\(paper)<div>Notes</div>",
            "\(paper)<div style='visibility:hidden'>Notes</div>", "\(paper)<div style='opacity:0'>Notes</div>",
            "<a href='https://example.org/paper'><b style='opacity:0.9'>Paper</b></a>",
        ],
        ["height:0; overflow:clip visible", "width:0; overflow:visible clip; white-space:nowrap"])
    func tabReachesALinkThatAnEmptyBoxStillShows(link: String, box: String) async throws {
        let app = try TestWindow.showing("<p>Notes</p><div style='\(box)'>\(link)</div><p><br></p><p>End</p>")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        #expect(try await body.showsWholeLabel(of: "Paper"))
    }

    private nonisolated static let paper = "<a href='https://example.org/paper'>Paper</a>"

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func tabFollowsLinkVisibilityWhenOnlyTheReaderWidthChanges() async throws {
        let app = try TestWindow.showing(
            """
            <style>@media (max-width: 500px) { .wide { visibility: hidden; } }</style>
            <a class="wide" href="https://example.org">Report</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.bounds.width > 500 && body.canBecomeKeyView }
        let height = body.bounds.height
        for width in [910, 1220] {
            app.window.setContentSize(NSSize(width: width, height: 720))
            let wide = width == 1220
            try await app.until { (body.bounds.width > 500) == wide && body.canBecomeKeyView == wide }
            #expect(body.bounds.height == height)
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: [false, true])
    func tabVisitsEachLinkInAMessage(zen: Bool) async throws {
        let app = try TestWindow.showing(
            """
            <p>Introduction</p><a href="https://example.org/first">First</a>
            \(Self.hiddenLinks)
            \(String(repeating: "<p>Line</p>", count: 60))
            <a href="https://example.org/last">Last</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.until { body.canBecomeKeyView }
        for (backward, links) in [(false, ["First", "Last"]), (true, ["Last", "First"])] {
            try await app.startTabbing(zen: zen)
            for _ in 0..<40 where app.window.firstResponder !== body {
                app.tab(backward: backward)
                await app.settle()
            }
            try #require(app.window.firstResponder === body)
            try await app.waitForLink(links[0], in: body)
            try app.pressTab(backward: backward, in: body)
            try await app.waitForLink(links[1], in: body)
            #expect(app.window.firstResponder === body)
            try app.pressTab(backward: backward, in: body)
            try await app.until { app.window.firstResponder !== body }
            #expect(app.window.firstResponder is NSView)
        }
    }

    @Test func voiceOverSkipsOnlyTheLinksWithNothingToShow() async throws {
        let app = try TestWindow.showing(
            """
            <p><a href="https://example.org/shown">Shown</a></p>\(Self.hiddenLinks)
            <div style="opacity:0"><a href="https://example.org/j" aria-label="Faded">Faded</a></div>
            <div style="height:0; overflow:hidden"><a href="https://example.org/k"><img alt="Folded"></a></div>
            <div style="height:12px; overflow:hidden"><a href="https://example.org/partial">Partial</a></div>
            <a href="https://example.org/picture"><img src="\(Self.pixel)" width="40" height="20"></a>
            <a href="https://example.org/missing"><img alt="Map of the gallery"></a>
            <a href="https://example.org/label" aria-label="Open the map"></a>
            <a href="https://example.org/contents" style="display:contents">Contents</a>
            <table width="1600"><tr><td width="1500">Notes</td>
            <td><a href="https://example.org/table">Table</a></td></tr></table>
            <div dir="rtl"><div style="width:1600px"><div style="float:right; width:1300px">Notes</div>
            <a href="https://example.org/beyond">Beyond</a></div></div>
            \(String(repeating: "<p>Line</p>", count: 60))
            <a href="https://example.org/below">Below</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.waitForExposedLinks(
            ["shown", "partial", "picture", "missing", "label", "contents", "table", "beyond", "below"], in: body)
    }

    @Test func voiceOverFollowsLinksAsTheReaderWidthChanges() async throws {
        let app = try TestWindow.showing(
            """
            <style>.narrow { opacity: 0; }
            @media (max-width: 500px) {
              .narrow { opacity: 1; } .wide { max-height: 0; overflow: hidden; }
            }</style>
            <a href="https://example.org/always">Always</a>
            <div class="wide"><p><a href="https://example.org/wide">Wide</a></p></div>
            <div class="narrow"><a href="https://example.org/narrow">Narrow</a></div>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        for (width, links) in [(1220, ["always", "wide"]), (910, ["always", "narrow"]), (1220, ["always", "wide"])] {
            app.window.setContentSize(NSSize(width: width, height: 720))
            try await app.until { (body.bounds.width > 500) == (width == 1220) }
            try await app.waitForExposedLinks(links, in: body)
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled }, arguments: [false, true])
    func aLinkThatDisappearsGivesUpTheFocusAndTabGoesOnFromThere(backward: Bool) async throws {
        let app = try TestWindow.showing(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <p><a href="https://example.org/before">Before</a></p><p><a href="https://example.org/first">First</a></p>
            <p><a class="wide" href="https://example.org/wide">Wide</a></p>
            <p><a href="https://example.org/last">Last</a></p><p><a href="https://example.org/after">After</a></p>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.waitForExposedLinks(["before", "first", "wide", "last", "after"], in: body)
        try app.focus(MessageWebView.self)
        _ = try await body.callAsyncJavaScript("document.links[2].focus()", contentWorld: .defaultClient)
        #expect(try await body.focusedPath() == "wide")
        app.window.setContentSize(NSSize(width: 910, height: 720))
        try await app.waitForExposedLinks(["before", "first", "last", "after"], in: body)
        #expect(try await body.focusedPath() == nil)
        #expect(app.window.firstResponder === body)
        try app.pressTab(backward: backward, in: body)
        try await app.waitForLink(backward ? "First" : "Last", in: body)
    }

    @Test(arguments: [
        ("<a class='wide' href='https://example.org/gone'>Map</a>", ["always"]),
        ("<a href='https://example.org/gone' aria-label='Map'><b class='wide'>Map</b></a>", ["always", "gone"]),
    ])
    func aLinkThatDisappearsBehindTheListKeepsNoFocus(link: String, exposed: [String]) async throws {
        let app = try TestWindow.showing(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <p><a href="https://example.org/always">Always</a></p>\(link)
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.waitForExposedLinks(["always", "gone"], in: body)
        try app.focus(MessageWebView.self)
        _ = try await body.callAsyncJavaScript("document.links[1].focus()", contentWorld: .defaultClient)
        try app.focus(ConversationTable.self)
        #expect(try await body.focusedPath() == "gone")
        app.window.setContentSize(NSSize(width: 910, height: 720))
        try await app.until { body.bounds.width < 500 }
        let deadline = ContinuousClock.now + .seconds(5)
        while try await body.focusedPath() != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await body.focusedPath() == nil)
        #expect(try await body.tabStops() == ["always"])
        try await app.waitForExposedLinks(exposed, in: body)
    }

    @Test func returnOpensALinkOnlyWhileItShows() async throws {
        let reader = try LinkReader(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <p><a href="https://example.org/first">First</a></p>
            <p><a class="wide" href="https://example.org/wide">Wide</a></p>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide"] }
        try await reader.focus("wide")
        try reader.pressReturn()
        try await reader.wait { reader.opened == ["/wide"] }
        reader.window.setContentSize(NSSize(width: 400, height: 300))
        try await reader.wait { try await reader.body.tabStops() == ["first"] }
        try reader.pressReturn()
        try await reader.focus("first")
        try reader.pressReturn()
        try await reader.wait { reader.opened.count > 1 }
        #expect(reader.opened == ["/wide", "/first"])
        reader.window.setContentSize(NSSize(width: 600, height: 300))
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide"] }
        try await reader.focus("wide")
        try reader.pressReturn()
        try await reader.wait { reader.opened == ["/wide", "/first", "/wide"] }
    }

    @Test func returnOpensNothingOnceALinkFadesEvenBeforeTheNextScan() async throws {
        let reader = try LinkReader(
            """
            <p><a href="https://example.org/first">First</a></p><p><a href="https://example.org/last">Last</a></p>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["first", "last"] }
        try await reader.focus("last")
        for (opacity, opened) in [("0", ["/first"]), ("1", ["/first", "/last", "/first"])] {
            try await reader.focus("last")
            _ = try await reader.body.callAsyncJavaScript(
                "document.links[1].style.opacity = opacity", arguments: ["opacity": opacity],
                contentWorld: .defaultClient)
            try reader.pressReturn()
            #expect(try await reader.body.focusedPath() == "last")
            try await reader.focus("first")
            try reader.pressReturn()
            try await reader.wait { reader.opened.count >= opened.count }
            #expect(reader.opened == opened)
        }
    }

    @Test(arguments: [MouseButton.left, .middle])
    func aClickOpensALinkOnlyWhileItShows(button: MouseButton) async throws {
        let reader = try LinkReader(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <p><a href="https://example.org/first">First</a></p>
            <p><a class="wide" href="https://example.org/wide">Wide</a></p>
            <a href="https://example.org/blank" style="display:block; height:24px"></a>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide"] }
        reader.window.setContentSize(NSSize(width: 400, height: 300))
        try await reader.wait { try await reader.body.tabStops() == ["first"] }
        for path in ["wide", "blank", "first"] { try await reader.click(path, button) }
        try await reader.wait { !reader.opened.isEmpty }
        #expect(reader.opened == ["/first"])
        #expect(try await reader.body.focusedPath() == nil)
        reader.window.setContentSize(NSSize(width: 600, height: 300))
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide"] }
        try await reader.click("wide", button)
        try await reader.wait { reader.opened == ["/first", "/wide"] }
    }

    @Test func onlyAnInvisibleLinkIgnoresThePointer() async throws {
        let reader = try LinkReader(
            """
            <p><a href="https://example.org/hidden" style="opacity:0">Hidden</a></p>
            <p><a href="https://example.org/contents" style="display:contents">Contents</a></p>
            <p><a href="https://example.org/inline">Inline</a></p>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["inline"] }
        _ = try await reader.body.callAsyncJavaScript(
            """
            window.seen = {mousedown: [], dragstart: []};
            for (const type of Object.keys(window.seen)) window.addEventListener(type, event => {
              if (!event.defaultPrevented) window.seen[type].push(event.target.closest?.('a').pathname);
              if (type === 'dragstart') event.preventDefault();
            });
            """, contentWorld: .defaultClient)
        func seen(_ type: String) async throws -> [String] {
            let links = try await reader.body.callAsyncJavaScript(
                "return window.seen[type]", arguments: ["type": type], contentWorld: .defaultClient)
            return try #require(links as? [String])
        }
        for path in ["hidden", "contents", "inline"] { try await reader.drag(path) }
        try await reader.wait { try await seen("dragstart").contains("/inline") }
        #expect(try await seen("mousedown") == ["/contents", "/inline"])
        #expect(try await !seen("dragstart").contains("/hidden"))
    }

    @Test(arguments: [false, true])
    func textSelectedInsideALinkOutlivesItsFocus(backward: Bool) async throws {
        let reader = try LinkReader(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <p><a href="https://example.org/first">First</a></p>
            <p><a class="wide" href="https://example.org/wide">See the <b>contact</b> sheet</a></p>
            <p><a href="https://example.org/last">Last</a></p>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide", "last"] }
        try await reader.focus("wide")
        let ends = backward ? "words, 5, link.firstChild, 4" : "link.firstChild, 4, words, 5"
        _ = try await reader.body.callAsyncJavaScript(
            """
            const link = document.links[1], words = link.querySelector('b').firstChild;
            getSelection().setBaseAndExtent(\(ends));
            """, contentWorld: .defaultClient)
        let selection = """
            const {anchorOffset, focusOffset} = getSelection();
            return [getSelection().toString(), anchorOffset, focusOffset].join();
            """
        let selected = "the conta," + (backward ? "5,4" : "4,5")
        #expect(
            try await reader.body.callAsyncJavaScript(selection, contentWorld: .defaultClient) as? String == selected)
        for (width, stops) in [(400, ["first", "last"]), (600, ["first", "wide", "last"])] {
            reader.window.setContentSize(NSSize(width: width, height: 300))
            try await reader.wait { try await reader.body.tabStops() == stops }
            #expect(try await reader.body.focusedPath() == nil)
            #expect(
                try await reader.body.callAsyncJavaScript(selection, contentWorld: .defaultClient) as? String
                    == selected)
        }
    }

    @Test(arguments: ["color:transparent", "text-decoration:underline transparent"])
    func aLinkLeftWithOnlySpacesKeepsItsFocusOnlyIfTheirUnderlineShows(style: String) async throws {
        let reader = try LinkReader(
            """
            <style>.wide { color: #111; } @media (max-width: 500px) { .wide { display: none; } }</style>
            <p><a href="https://example.org/first">First</a></p>
            <p><a href="https://example.org/wide" style="\(style)"><span class="wide">Wide</span>&nbsp;</a></p>
            """)
        defer { reader.close() }
        try await reader.wait { try await reader.body.tabStops() == ["first", "wide"] }
        try await reader.focus("wide")
        let understandsStyle = try await reader.body.callAsyncJavaScript(
            "return CSS.supports(style)", arguments: ["style": style], contentWorld: .defaultClient)
        let isClear = try #require(understandsStyle as? Bool)
        reader.window.setContentSize(NSSize(width: 400, height: 300))
        try await reader.wait {
            try await reader.body.callAsyncJavaScript("return innerWidth", contentWorld: .defaultClient) as? Int == 400
        }
        reader.body.findVisibleLink()
        try await reader.wait { try await reader.body.tabStops() == (isClear ? ["first"] : ["first", "wide"]) }
        #expect(try await reader.body.focusedPath() == (isClear ? nil : "wide"))
        try reader.pressReturn()
        try await reader.click("first")
        try await reader.wait { reader.opened.last == "/first" }
        #expect(reader.opened == (isClear ? ["/first"] : ["/wide", "/first"]))
    }

    @Test func aBlankLinkIsSkippedUnlessItIsNamedOrPainted() async throws {
        let blank = "display:block; height:24px"
        let app = try TestWindow.showing(
            """
            <p>Report</p><a href="https://example.org/a" style="\(blank)"></a>
            <a href="https://example.org/b" style="\(blank); background:transparent"><span> </span><br></a>
            <a href="https://example.org/c" style="\(blank); text-decoration:none">&nbsp;</a>
            <a href="https://example.org/named" style="\(blank)" aria-label="Map"></a>
            <a href="https://example.org/fill" style="\(blank); background:#999"></a>
            <a href="https://example.org/gradient"><b style="\(blank); background:linear-gradient(#bbb,#999)"></b></a>
            <a href="https://example.org/border" style="\(blank); border-top:1px solid #999"></a>
            <a href="https://example.org/rule"><hr></a>
            <a href="https://example.org/underline">&nbsp;&nbsp;&nbsp;</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        let shown = ["named", "fill", "gradient", "border", "rule", "underline"]
        try await app.waitForExposedLinks(shown, in: body)
        #expect(try await body.tabStops() == shown)
    }

    @Test(arguments: [
        ("height:20px", "<a style='display:block' href='https://example.org/map' aria-label='Map'>Map</a>", false),
        ("height:19px", "<a style='display:block' href='https://example.org/map' aria-label='Map'>Map</a>", false),
        ("height:21px", "<a style='display:block' href='https://example.org/map' aria-label='Map'>Map</a>", true),
        ("height:20px", "<a href='https://example.org/map'><img alt='Map'></a>", false),
        ("", "<a style='display:block' href='https://example.org/map' aria-label='Map'></a>", true),
    ])
    func aNamedLinkIsHiddenOnceItsBoxCutsItOff(size: String, link: String, isExposed: Bool) async throws {
        let app = try TestWindow.showing(
            """
            <p><a href="https://example.org/first">First</a></p>
            <div style="overflow:hidden; \(size)"><div style="height:20px">Heading</div>\(link)</div>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.waitForExposedLinks(isExposed ? ["first", "map"] : ["first"], in: body)
    }

    @Test func voiceOverFollowsLinksAsTheAppearanceChanges() async throws {
        let app = try TestWindow.showing(
            """
            <html><head><style>
            body { background-color: #ffffff; color: #171717; } .dark { opacity: 0; }
            @media (prefers-color-scheme: dark) {
              body { background-color: #0a0a0a !important; color: #ededed !important; }
              .dark { opacity: 1 !important; } .light { opacity: 0 !important; }
            }</style></head><body>
            <div class="light"><a href="https://example.org/light">Light</a></div>
            <div class="dark"><a href="https://example.org/dark">Dark</a></div></body></html>
            """)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: .aqua)
        let body = try await app.loadedBody()
        for (appearance, link) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark"), (.aqua, "light")] {
            app.window.appearance = NSAppearance(named: appearance)
            try await app.waitForExposedLinks([link], in: body)
        }
    }

    @Test func voiceOverFindsALinkOnceItsPictureLoads() async throws {
        let app = try TestWindow.showing(
            "<p>Proofs</p><a href='https://example.org/picture'><img src='\(Self.pixel)'></a>")
        defer { app.close() }
        let body = try await app.loadedBody()
        try await app.waitForExposedLinks(["picture"], in: body)
        let source = try await body.callAsyncJavaScript(
            """
            const image = document.querySelector('img');
            image.replaceWith(new Image());
            return image.src;
            """, contentWorld: .defaultClient)
        body.findVisibleLink()
        try await app.waitForExposedLinks([], in: body)
        _ = try await body.callAsyncJavaScript(
            "document.querySelector('img').src = source", arguments: ["source": try #require(source)],
            contentWorld: .defaultClient)
        try await app.waitForExposedLinks(["picture"], in: body)
    }
}

extension TestWindow {
    static func showing(_ markup: String) throws -> TestWindow {
        let message = MailMessage(
            id: 1, sender: "Reports", address: "reports@example.org", timestamp: "", body: .html(markup),
            bodyText: "Report")
        let thread = MailThread(id: 1, subject: "Report", preview: "Report", unread: false, latest: message)
        let prepared = PreparedWorkspace(
            work: AccountMail(space: .work, threads: [thread]), personal: AccountMail(space: .personal, threads: []),
            file: nil, database: try MailDatabase())
        let app = TestWindow(workspace: Workspace(prepared))
        app.window.activate()
        return app
    }

    func loadedBody() async throws -> MessageWebView {
        func find(_ view: NSView) -> MessageWebView? {
            view as? MessageWebView ?? view.subviews.lazy.compactMap(find).first
        }
        try await until { find(host).map { $0.alphaValue > 0 && !$0.isLoading } == true }
        let body = try #require(find(host))
        _ = try await body.callAsyncJavaScript("return 0", contentWorld: .defaultClient)
        await settle()
        return body
    }

    func startTabbing(zen: Bool) async throws {
        if workspace.zen { workspace.run(.zen) }
        await settle()
        try focus(ConversationTable.self)
        guard zen else { return }
        workspace.run(.zen)
        try await until { window.firstResponder is ReadingFocus.Target }
    }

    func tab(backward: Bool) {
        if backward { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
    }

    func pressTab(backward: Bool, in body: MessageWebView) throws {
        let key = backward ? "\u{19}" : "\t"
        body.keyDown(
            with: try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: backward ? .shift : [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 48)))
    }

    func waitForExposedLinks(_ paths: [String], in body: MessageWebView) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        var exposed: [String]?
        while exposed != paths, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            exposed =
                try await body.callAsyncJavaScript(
                    """
                    return [...document.links].filter(link => !link.closest('[aria-hidden="true"]'))
                      .map(link => new URL(link.href).pathname.slice(1));
                    """, contentWorld: .defaultClient) as? [String]
        }
        #expect(exposed == paths)
    }

    func waitForLink(_ name: String, in body: MessageWebView) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        var focused: String?
        while focused != name, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            focused =
                try await body.callAsyncJavaScript(
                    """
                    const link = document.activeElement;
                    const outlined = getComputedStyle(link).outlineStyle !== 'none';
                    return link.matches(':focus-visible') && outlined !== ringed ? link.textContent.trim() : null;
                    """, arguments: ["ringed": body.ring != nil], contentWorld: .defaultClient) as? String
        }
        #expect(focused == name)
        let rect = try await body.callAsyncJavaScript(
            "const box = document.activeElement.getBoundingClientRect(); return [box.top, box.bottom]",
            contentWorld: .defaultClient)
        let edges = try #require(rect as? [Double])
        try #require(edges.count == 2)
        let clip = try #require(body.enclosingScrollView?.contentView)
        try await until {
            let origin = clip.convert(body.bounds, from: body).minY
            let ringFits = body.ring.map { clip.bounds.contains(clip.convert($0.bounds, from: $0)) } ?? true
            return ringFits && clip.bounds.minY + 4 <= origin + edges[0]
                && origin + edges[1] <= clip.bounds.maxY - 4
        }
    }
}

extension MessageWebView {
    fileprivate func focusedPath() async throws -> String? {
        try await callAsyncJavaScript(
            "return document.activeElement.pathname?.slice(1)", contentWorld: .defaultClient) as? String
    }

    fileprivate func tabStops() async throws -> [String] {
        let paths = try await callAsyncJavaScript(
            "return [...document.links].filter(link => link.tabIndex >= 0).map(link => link.pathname.slice(1))",
            contentWorld: .defaultClient)
        return try #require(paths as? [String])
    }
}

@MainActor
private final class LinkReader {
    let window = KeyTestWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered,
        defer: false)
    let body: MessageWebView
    private let document = ReaderDocument()
    private(set) var opened: [String] = []

    init(_ markup: String) throws {
        body = try #require(document.makeView() as? MessageWebView)
        window.isReleasedWhenClosed = false
        window.contentView = body
        window.activate()
        try #require(window.makeFirstResponder(body))
        let message = MailMessage(
            id: 1, sender: "Reports", address: "reports@example.org", timestamp: "", body: .html(markup))
        document.show(
            ReaderInput(message: message, markup: markup, fontSize: 14),
            services: ReaderServices(open: { [weak self] in self?.opened.append($0.path()) }), dark: false)
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func wait(until ready: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            if body.alphaValue == 1, try await ready() { return }
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func focus(_ path: String) async throws {
        _ = try await body.callAsyncJavaScript(
            "[...document.links].find(link => link.pathname.endsWith(path)).focus()", arguments: ["path": path],
            contentWorld: .defaultClient)
        #expect(try await body.focusedPath() == path)
    }

    func pressReturn() throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36))
            if type == .keyDown { body.keyDown(with: event) } else { body.keyUp(with: event) }
        }
    }

    func click(_ path: String, _ button: MouseButton = .left) async throws {
        let point = try await center(of: path)
        switch button {
        case .left:
            body.mouseDown(with: try mouse(.leftMouseDown, at: point))
            body.mouseUp(with: try mouse(.leftMouseUp, at: point))
        case .middle:
            body.otherMouseDown(with: try mouse(.otherMouseDown, at: point))
            body.otherMouseUp(with: try mouse(.otherMouseUp, at: point))
        }
    }

    func drag(_ path: String) async throws {
        let start = try await center(of: path)
        body.mouseDown(with: try mouse(.leftMouseDown, at: start))
        for distance in stride(from: 10.0, through: 100, by: 10) {
            body.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: start.x + distance, y: start.y)))
        }
        body.mouseUp(with: try mouse(.leftMouseUp, at: NSPoint(x: start.x + 100, y: start.y)))
    }

    private func center(of path: String) async throws -> NSPoint {
        let result = try await body.callAsyncJavaScript(
            """
            const link = [...document.links].find(link => link.pathname.endsWith(path)), range = new Range();
            range.selectNodeContents(link);
            const box = (link.firstChild ? range : link).getBoundingClientRect();
            return [box.left + box.width / 2, box.top + box.height / 2];
            """, arguments: ["path": path], contentWorld: .defaultClient)
        let center = try #require(result as? [Double])
        return NSPoint(x: center[0], y: center[1])
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: body.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: [.leftMouseUp, .otherMouseUp].contains(type) ? 0 : 1))
    }
}

enum MouseButton { case left, middle }
