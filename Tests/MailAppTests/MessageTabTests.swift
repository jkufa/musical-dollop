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
