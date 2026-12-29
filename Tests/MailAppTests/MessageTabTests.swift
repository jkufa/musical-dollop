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

    @Test func aFocusedLinkThatDisappearsIsHiddenAgainOnceFocusMovesOn() async throws {
        let app = try TestWindow.showing(
            """
            <style>@media (max-width: 500px) { .wide { opacity: 0; } }</style>
            <a href="https://example.org/always">Always</a>
            <a class="wide" href="https://example.org/wide">Wide</a>
            """)
        defer { app.close() }
        let body = try await app.loadedBody()
        try app.focus(MessageWebView.self)
        try await app.waitForExposedLinks(["always", "wide"], in: body)
        _ = try await body.callAsyncJavaScript("document.links[1].focus()", contentWorld: .defaultClient)
        app.window.setContentSize(NSSize(width: 910, height: 720))
        try await app.waitForExposedLinks(["always"], in: body)
        let changes = try await body.callAsyncJavaScript(
            """
            const observer = new MutationObserver(() => {});
            observer.observe(document.links[1], {attributeFilter: ['aria-hidden'], attributeOldValue: true});
            document.links[0].focus();
            return observer.takeRecords().map(({oldValue}) => oldValue ?? 'none');
            """, contentWorld: .defaultClient)
        #expect(changes as? [String] == ["true", "none"])
        try await app.waitForExposedLinks(["always"], in: body)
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
