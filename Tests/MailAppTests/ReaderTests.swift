import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReaderTests {
    let logo =
        "iVBORw0KGgoAAAANSUhEUgAAAA4AAABQCAIAAACmrtMBAAAAJklEQVR4nO3KMQ0AAAwDoM6/6NVCBZBw"
        + "kvytVFVVVVVVVVVV1b0WwgpgPevjHWoAAAAASUVORK5CYII="

    @Test(arguments: [ColorScheme.light, .dark])
    func localDocumentGrowsAndShrinksAroundSenderLayout(_ scheme: ColorScheme) async throws {
        let raw = """
            From: Reports <reports@example.org>
            Subject: Activity
            Content-Type: multipart/alternative; boundary=choices

            --choices
            Content-Type: text/plain

            Summary\(String(repeating: "\n", count: 18))See report
            --choices
            Content-Type: multipart/related; boundary=notice

            --notice
            Content-Type: text/html; charset=utf-8

            <style>@media (max-width: 400px) { table[class="columns"] td { display:block } }</style>
            <script>document.body.remove()</script><base href="https://unwanted.invalid">
            <table class="columns" cellpadding="12" cellspacing="0" width="100%"><tr>
            <td><img src="cid:logo" alt="Reports"></td>
            <td dir="rtl" lang="he">\(String(repeating: "א ב ג ד ה ו ז ח ט ", count: 120))</td>
            </tr></table>
            <img src="https://images.example.org/photo.png" srcset="https://unwanted.invalid/photo" alt="Map">
            <a href="https://example.org/report" onclick="alert(1)">Read report</a>
            --notice
            Content-Type: image/png
            Content-ID: <logo>
            Content-Transfer-Encoding: base64

            \(logo)
            --notice--
            --choices--
            """
        let message = RemoteMessage(id: "report", raw: Data(raw.utf8), unread: false)
        let threads = WireMail.threads([message], account: "reader@example.org")
        let cached = try JSONDecoder().decode([MailThread].self, from: JSONEncoder().encode(threads))
        let thread = try #require(cached.first)
        let app = ReaderWindow()
        defer { app.close() }
        let image = try #require(Data(base64Encoded: logo))
        var loads: [Bool] = []
        let services = ReaderServices(load: { sources, inline, remote in
            loads.append(remote)
            var images = await ReaderImages.load(sources, inline: inline, allowRemote: false)
            if remote { images[1] = ReaderImage(data: image, mimeType: "image/png") }
            return images
        })
        let view = try app.show(thread, services: services, scheme: scheme)
        let document = try #require(view.navigationDelegate as? ReaderDocument)
        let ready = """
            document.images[0]?.naturalWidth === 14 &&
            document.images[0].getBoundingClientRect().width === 14 &&
            document.images[0].src.startsWith('delight-image://asset/') &&
            getComputedStyle(document.querySelector('td')).paddingLeft === '12px' &&
            getComputedStyle(document.querySelector('td[lang]')).direction === 'rtl' &&
            document.links[0].getBoundingClientRect().bottom <= innerHeight
            """
        try await app.wait(for: view, condition: ready)
        #expect(!view.configuration.websiteDataStore.isPersistent)
        #expect(!view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!view.allowsLinkPreview)
        #expect(view.enclosingScrollView != nil)
        #expect(loads == [false])
        #expect(document.remote == .blocked)
        let initial = view.bounds.height
        #expect(initial > 360)
        let policy = """
            !document.querySelector('script, base, [onclick], [srcset]') &&
            getComputedStyle(document.documentElement).colorScheme === "light dark" &&
            !document.images[1].hasAttribute('src') && document.images[1].alt === 'Map' &&
            document.links[0].title === 'https://example.org/report' &&
            document.querySelector('meta[http-equiv="Content-Security-Policy"]').content.includes("default-src 'none'")
            """
        try await app.wait(for: view, condition: policy)
        app.resize(to: 320)
        try await app.wait(
            for: view, condition: ready + " && getComputedStyle(document.querySelector('td')).display === 'block'")
        let narrow = view.bounds.height
        #expect(narrow > initial)
        app.resize(to: 480)
        try await app.wait(for: view, condition: ready)
        #expect(view.bounds.height < narrow && view.bounds.height > initial)
        app.resize(to: 680)
        try await app.wait(for: view, condition: ready)
        #expect(view.bounds.height == initial)
        document.loadRemoteImages()
        try await app.wait(for: view, condition: ready + " && document.images[1].naturalHeight === 80")
        #expect(view.bounds.height > initial)
        #expect(loads == [false, true])
        #expect(document.remote == .unavailable)
    }

    private func notice(css: String) throws -> MailThread {
        let raw = """
            From: Deploys <deploys@example.org>
            Subject: Failed
            Content-Type: text/html; charset=utf-8

            <html><head><style>\(css)</style></head><body style="margin:0;background-color:#ffffff">
            <table width="100%"><tr><td class="text" style="color:#171717">Preview failed</td></tr>
            <tr><td bgcolor="#000000" style="color:#ffffff">View</td></tr></table></body></html>
            """
        let message = RemoteMessage(id: "notice", raw: Data(raw.utf8), unread: false)
        return try #require(WireMail.threads([message], account: "reader@example.org").first)
    }

    private func shows(canvas: String, text: String, button: String) -> String {
        """
        (() => {
          const color = (selector, name) => getComputedStyle(document.querySelector(selector))[name];
          return color('delight-message', 'backgroundColor') === 'rgb(\(canvas))' &&
            color('.text', 'color') === 'rgb(\(text))' &&
            color('td[bgcolor]', 'backgroundColor') === 'rgb(\(button))';
        })()
        """
    }

    @Test func senderDarkDesignFollowsAppearanceWithoutReloading() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let thread = try notice(
            css: """
                @media (prefers-color-scheme: dark) {
                  body { background-color:#0a0a0a !important } .text { color:#ededed !important }
                  td[bgcolor="#000000"] { background-color:#ffffff !important; color:#000000 !important }
                }
                """)
        let dark = shows(canvas: "10, 10, 10", text: "237, 237, 237", button: "255, 255, 255")
        let light = shows(canvas: "255, 255, 255", text: "23, 23, 23", button: "0, 0, 0")
        let view = try app.show(thread, services: ReaderServices(), scheme: .dark)
        try await app.wait(for: view, condition: dark)
        _ = try await view.callAsyncJavaScript("window.kept = true", contentWorld: .defaultClient)
        #expect(try app.show(thread, services: ReaderServices(), scheme: .light) === view)
        try await app.wait(for: view, condition: "window.kept && \(light)")
        #expect(try app.show(thread, services: ReaderServices(), scheme: .dark) === view)
        try await app.wait(for: view, condition: "window.kept && \(dark)")
    }

    @Test func darkRulesReachTheRootAndTopLevelTables() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let raw = """
            From: Deploys <deploys@example.org>
            Subject: Failed
            Content-Type: text/html; charset=utf-8

            <html style="background:#ffffff"><head><style>
            @media (prefers-color-scheme: dark) {
              :root { background:#0a0a0a !important } body > .card { background:#111111 !important }
            }
            html { background:#ffffff !important }
            </style></head><body><p>Failed</p><table class="card"><tr><td>Preview</td></tr></table></body></html>
            """
        let message = RemoteMessage(id: "root", raw: Data(raw.utf8), unread: false)
        let thread = try #require(WireMail.threads([message], account: "reader@example.org").first)
        let view = try app.show(thread, services: ReaderServices(), scheme: .dark)
        let condition = """
            getComputedStyle(document.querySelector('delight-html')).backgroundColor === 'rgb(10, 10, 10)' &&
            getComputedStyle(document.querySelector('table')).backgroundColor === 'rgb(17, 17, 17)' &&
            getComputedStyle(document.querySelector('p')).color === 'rgb(255, 255, 255)'
            """
        try await app.wait(for: view, condition: condition)
    }

    @Test(arguments: [
        "", "@media (prefers-color-scheme: dark) { .text { display:none } }",
        "@media (prefers-color-scheme: dark) { .text { color:#ededed !important } }",
        "@media (prefers-color-scheme: dark) { .text { color:#ededed !important } body { background:var(--ink) } }",
    ])
    func mailWithoutACompleteDarkDesignStaysLight(_ css: String) async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let view = try app.show(try notice(css: css), services: ReaderServices(), scheme: .dark)
        let condition = """
            \(shows(canvas: "255, 255, 255", text: "23, 23, 23", button: "0, 0, 0")) &&
            getComputedStyle(document.querySelector('.text')).display === 'table-cell' &&
            getComputedStyle(document.documentElement).backgroundColor === 'rgb(255, 255, 255)' &&
            !matchMedia('(prefers-color-scheme: dark)').matches
            """
        try await app.wait(for: view, condition: condition)
    }

    @Test func expandedBodiesShareOneScrollerAndKeepConsentIndependent() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        func body(_ id: Int) -> HTMLMessage {
            let markup = "<p>Message \(id)</p><img src=\"https://images.example.org/\(id)\" alt=\"Map\">"
            let message = MailMessage(
                id: id, sender: "Reports", address: "reports@example.org", timestamp: "", body: .html(markup))
            return HTMLMessage(message: message, markup: markup)
        }
        var loads: [String] = []
        let services = ReaderServices(load: { sources, _, remote in
            if remote { loads += sources }
            return [:]
        })
        app.host.rootView = AnyView(
            ScrollView {
                VStack {
                    body(1)
                    body(2)
                }
                .frame(width: app.width)
            }
            .environment(\.readerServices, services))
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
        let views = app.bodies.sorted { lhs, rhs in
            lhs.convert(lhs.bounds, to: app.host).minY < rhs.convert(rhs.bounds, to: app.host).minY
        }
        try #require(views.count == 2)
        let first = views[0]
        let latest = views[1]
        let earlier = try #require(first.navigationDelegate as? ReaderDocument)
        let document = try #require(latest.navigationDelegate as? ReaderDocument)
        try await waitUntil { earlier.remote == .blocked && document.remote == .blocked }
        earlier.loadRemoteImages()
        try await waitUntil { earlier.remote == .failed }
        #expect(loads == ["https://images.example.org/1"])
        earlier.loadRemoteImages()
        try await waitUntil { earlier.remote == .failed }
        #expect(loads == Array(repeating: "https://images.example.org/1", count: 2))
        #expect(document.remote == .blocked)
        #expect(first.enclosingScrollView === latest.enclosingScrollView)
        let above = first.convert(first.bounds, to: app.host)
        let below = latest.convert(latest.bounds, to: app.host)
        #expect(!above.intersects(below))
    }

    @Test func aPictureCanPushWordsToTheEdgeOfTheirPage() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let picture = try #require(Data(base64Encoded: logo))
        let services = ReaderServices(load: { _, _, remote in
            remote ? [0: ReaderImage(data: picture, mimeType: "image/png")] : [:]
        })
        let markup = """
            <div style="box-sizing: border-box; height: 120px; padding: 20px; color: #111111">
              <img style="display: block" src="https://images.example.org/map.png" alt="">Proofs
            </div>
            """
        let message = MailMessage(
            id: 1, sender: "Ari", address: "ari@example.com", timestamp: "", body: .html(markup))
        let thread = MailThread(id: 1, subject: "Paper", preview: "", unread: false, latest: message)
        let view = try app.show(thread, services: services, scheme: .dark)
        let document = try #require(view.navigationDelegate as? ReaderDocument)
        try await waitUntil { document.remote == .blocked }
        try await app.wait(for: view, condition: "document.images[0].getBoundingClientRect().height < 40")
        try await Task.sleep(for: .milliseconds(200))
        try #require(document.crowdedEdges == nil)
        document.loadRemoteImages()
        try await app.wait(for: view, condition: "document.images[0].naturalHeight === 80")
        try await waitUntil { document.crowdedEdges?.bottom == true }
        #expect(document.crowdedEdges?.sides == false && document.crowdedEdges?.top == false)
        #expect(view.bounds.height == 120)
    }

    @Test(arguments: ["", "color: #111111"])
    func changingAppearanceKeepsAnEarlierMessageAsItWas(style: String) async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let picture = try #require(Data(base64Encoded: logo))
        var approvedLoads = 0
        let services = ReaderServices(load: { _, _, remote in
            guard remote else { return [:] }
            approvedLoads += 1
            return [0: ReaderImage(data: picture, mimeType: "image/png")]
        })
        func message(_ id: Int, style: String, _ content: String = "") -> MailMessage {
            let lines = String(repeating: "<p>Paper samples for the gallery</p>", count: content.isEmpty ? 1 : 40)
            return MailMessage(
                id: id, sender: "Ari", address: "ari@example.com", timestamp: "",
                body: .html("<div style='\(style)'>Notes\(lines)\(content)\(lines)Until Saturday</div>"))
        }
        let content = """
            <img src="https://images.example.org/map.png" alt="Map"><p><a href="https://example.org">Map</a></p>
            """
        let thread = MailThread(
            id: 1, subject: "Paper", preview: "", unread: false,
            earlier: [message(1, style: "color: #111111"), message(2, style: style, content)],
            latest: message(3, style: ""))
        _ = try app.show(thread, services: services)
        try app.host.historyButton("all earlier messages").control.press()
        var bodies: [WKWebView] {
            app.host.layoutSubtreeIfNeeded()
            return app.bodies.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }
        try await waitUntil { bodies.count == 3 && bodies.allSatisfy { $0.alphaValue > 0 } }
        let earlier = bodies[1]
        let document = try #require(earlier.navigationDelegate as? ReaderDocument)
        try await waitUntil { document.remote == .blocked }
        document.loadRemoteImages()
        try await app.wait(for: earlier, condition: "document.images[0].naturalHeight === 80")
        let clip = try #require(earlier.enclosingScrollView?.contentView)
        clip.scroll(to: CGPoint(x: 0, y: earlier.convert(earlier.bounds, to: clip.documentView).minY + 1_200))
        try #require(app.window.makeFirstResponder(earlier))
        _ = try await earlier.evaluateJavaScript("document.links[0].focus()", contentWorld: .defaultClient)
        func top() -> CGFloat { earlier.convert(earlier.bounds, to: clip).minY - clip.bounds.minY }
        let place = top()
        var heights: [CGFloat] = []
        for scheme in [ColorScheme.light, .dark, .light, .dark] {
            _ = try app.show(thread, services: services, scheme: scheme)
            for _ in 0..<25 {
                try await Task.sleep(for: .milliseconds(10))
                app.host.layoutSubtreeIfNeeded()
            }
            heights.append(clip.documentRect.height)
            #expect(bodies.contains(earlier) && app.window.firstResponder === earlier)
            #expect(document.remote == .unavailable && approvedLoads == 1)
            #expect(abs(top() - place) <= 0.5, "\(scheme), \(top()) instead of \(place)")
            try await app.wait(
                for: earlier,
                condition: "document.activeElement === document.links[0] && document.images[0].naturalHeight === 80")
        }
        let margins = style.isEmpty ? 0 : 2 * app.theme.pageMargin
        #expect(heights == [0, margins, 0, margins].map { heights[0] + $0 })

        app.resize(to: 324)
        try await app.wait(for: earlier, condition: "document.images[0].naturalHeight === 80")
        for reading in [true, false] {
            app.resize(to: reading ? 680 : 324)
            _ = try app.show(thread, services: services, scheme: .dark, reading: reading)
            try #require(bodies.contains(earlier))
            try await app.wait(for: earlier, condition: "document.images[0].naturalHeight === 80")
            #expect(earlier.navigationDelegate === document)
            #expect(document.remote == .unavailable && approvedLoads == 1)
        }
    }

    @Test func zenKeepsTheImageInAnEarlierMessageAboveTheViewport() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let picture = try #require(Data(base64Encoded: logo))
        var approvals = 0
        let services = ReaderServices(load: { _, _, remote in
            guard remote else { return [:] }
            approvals += 1
            return [0: ReaderImage(data: picture, mimeType: "image/png")]
        })
        func message(_ id: Int, _ body: MessageBody) -> MailMessage {
            MailMessage(id: id, sender: "Ari", address: "ari@example.com", timestamp: "", body: body)
        }
        let map = message(1, .html("<p>Our route</p><img src='https://images.example.org/map' alt='Map'>"))
        let directions = String(repeating: "Follow the river down to the lower bridge.\n", count: 160)
        let thread = MailThread(
            id: 1, subject: "Saturday", preview: "", unread: false,
            earlier: [map, message(2, .plain("See you there."))], latest: message(3, .plain(directions)))
        func show(zen: Bool) {
            app.resize(to: zen ? 680 : 324)
            app.host.rootView = AnyView(
                ThreadReader(thread: thread, reading: zen, replying: false)
                    .environment(\.readerServices, services)
                    .environment(\.accessibilityEnabled, true))
            app.host.layoutSubtreeIfNeeded()
        }
        show(zen: false)
        try app.host.historyButton("all earlier messages").control.press()
        try await waitUntil {
            app.host.layoutSubtreeIfNeeded()
            return !app.bodies.isEmpty
        }
        let web = try #require(app.bodies.first)
        let document = try #require(web.navigationDelegate as? ReaderDocument)
        try await app.wait(for: web, condition: "document.images.length === 1")
        try #require(document.remote == .blocked && approvals == 0)
        document.loadRemoteImages()
        try await app.wait(for: web, condition: "document.images[0].naturalHeight === 80")
        let scroll = try #require(web.enclosingScrollView)
        let clip = scroll.contentView
        let away = (clip.documentRect.height - clip.bounds.height) * 0.75
        try #require(away > 3 * clip.bounds.height)
        scroll.beginReaderNavigation()
        clip.scroll(to: CGPoint(x: 0, y: away))
        scroll.reflectScrolledClipView(clip)
        for _ in 0..<8 {
            app.host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(12))
        }
        let scrolledOut =
            web.window == nil || !clip.documentVisibleRect.intersects(web.convert(web.bounds, to: clip.documentView))
        try #require(scrolledOut)
        show(zen: true)
        try await waitUntil {
            app.host.layoutSubtreeIfNeeded()
            return clip.bounds.width > 680 && clip.bounds.minY > clip.bounds.height
        }
        scroll.beginReaderNavigation()
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        try await waitUntil {
            app.host.layoutSubtreeIfNeeded()
            return app.bodies.first?.alphaValue == 1
        }
        let returned = try #require(app.bodies.first)
        try #require(returned.navigationDelegate === document)
        try await app.wait(for: returned, condition: "document.images[0].naturalHeight === 80")
        #expect(document.remote == .unavailable && approvals == 1)
    }

    @Test(arguments: [false, true])
    func imageOnlyMessagesRetainTheirHeightAndImageAction(remote: Bool) async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let source = remote ? "https://images.example.org/drawing" : "cid:drawing"
        let data = try #require(Data(base64Encoded: logo))
        let message = MailMessage(
            id: 1, sender: "Workshop", address: "studio@example.org", timestamp: "Monday",
            body: .html(#"<img height="40" alt="" src="\#(source)">"#),
            inlineImages: remote ? nil : [source: data])
        let thread = MailThread(id: 1, subject: "Drawing", preview: "", unread: false, latest: message)
        let services = ReaderServices(load: { sources, inline, allowed in
            if allowed { return [0: ReaderImage(data: data, mimeType: "image/png")] }
            return await ReaderImages.load(sources, inline: inline, allowRemote: false)
        })
        let view = try app.show(thread, services: services)
        let document = try #require(view.navigationDelegate as? ReaderDocument)
        if remote {
            try await waitUntil { document.remote == .blocked }
            try await app.wait(for: view, condition: "!document.images[0].src")
            document.loadRemoteImages()
        }
        try await app.wait(
            for: view,
            condition: """
                document.images[0].naturalHeight === 80 &&
                document.images[0].getBoundingClientRect().height === 40 &&
                document.images[0].getBoundingClientRect().width === 7
                """)
        #expect(document.failure == nil)
    }

    @Test func replacingContentCancelsRemoteWorkAndRequiresFreshConsent() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let image = try #require(Data(base64Encoded: logo))
        var loads: [Bool] = []
        var cancelled = false
        let services = ReaderServices(load: { _, _, remote in
            loads.append(remote)
            guard remote else { return [:] }
            do { try await Task.sleep(for: .seconds(10)) } catch { cancelled = Task.isCancelled }
            return [0: ReaderImage(data: image, mimeType: "image/png")]
        })
        func thread(_ name: String) -> MailThread {
            let message = MailMessage(
                id: 1, sender: "Reports", address: "reports@example.org", timestamp: "",
                body: .html("<img src=\"https://images.example.org/\(name)\" alt=\"\(name)\">"),
                bodyText: "Fallback for \(name)")
            return MailThread(id: 1, subject: "Report", preview: name, unread: false, latest: message)
        }
        let first = try app.show(thread("First"), services: services)
        let document = try #require(first.navigationDelegate as? ReaderDocument)
        try await waitUntil { document.remote == .blocked }
        document.loadRemoteImages()
        try await waitUntil { loads == [false, true] }
        let second = try app.show(thread("Second"), services: services)
        try await waitUntil { cancelled && loads == [false, true, false] }
        try await app.wait(for: second, condition: "document.images[0]?.alt === 'Second' && !document.images[0].src")
        let current = try #require(second.navigationDelegate as? ReaderDocument)
        #expect(current.remote == .blocked)
        current.webViewWebContentProcessDidTerminate(second)
        #expect(current.failure?.text == "Fallback for Second")
    }

    @Test func excessiveHeightFallsBackToReadingText() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        let tall = String(repeating: "<div style=\"height:2000px\">Row</div>", count: 55)
        let message = MailMessage(
            id: 1, sender: "Reports", address: "reports@example.org", timestamp: "", body: .html(tall),
            bodyText: "Report summary")
        let thread = MailThread(id: 1, subject: "Report", preview: "Summary", unread: false, latest: message)
        let view = try app.show(thread, services: ReaderServices())
        let document = try #require(view.navigationDelegate as? ReaderDocument)
        try await waitUntil { document.failure?.text == "Report summary" }
    }

    @Test func keyboardAndPointerOpenOnlyTheSelectedLink() async throws {
        let app = ReaderWindow()
        defer { app.close() }
        var openings: [URL] = []
        let services = ReaderServices(open: { openings.append($0) })
        let destination = "https://example.org/path"
        let message = MailMessage(
            id: 1, sender: "Reports", address: "reports@example.org", timestamp: "",
            body: .html("<a href=\"\(destination)\">View report</a>"))
        let thread = MailThread(id: 1, subject: "Report", preview: "View report", unread: false, latest: message)
        let view = try app.show(thread, services: services)
        try await app.wait(for: view, condition: "document.links[0]?.title === '\(destination)'")
        #expect(openings.isEmpty)
        try #require(app.window.makeFirstResponder(view))
        _ = try await view.callAsyncJavaScript("document.links[0].focus()", contentWorld: .defaultClient)
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: app.window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36))
        view.keyDown(with: key)
        try await waitUntil { !openings.isEmpty }
        #expect(openings.map(\.absoluteString) == [destination])
        _ = try await view.callAsyncJavaScript("document.links[0].target = '_blank'", contentWorld: .defaultClient)
        let point = view.convert(NSPoint(x: 8, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: app.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        try await waitUntil { openings.count >= 2 }
        #expect(openings.map(\.absoluteString) == [destination, destination])
        #expect(view.url?.absoluteString == "about:blank")
    }

    private func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready(), sourceLocation: sourceLocation)
    }

    @Test func plainLinksKeepOriginalWhitespaceAndOnlyValidatedURLs() async throws {
        let text = "🗓\n\n  https://example.org/path?key=value  \n\nfile:///tmp/test\nhttps://user@example.org"
        let result = await PlainMessage.detectLinks(in: text)
        let linked = try #require(result)
        #expect(String(linked.characters) == text)
        #expect(linked.runs.compactMap { $0.link?.absoluteString } == ["https://example.org/path?key=value"])
    }

    @Test func plainAddressesAndBareDomainsUseDetectedDestinations() async throws {
        let text = "Contact team@example.org or visit www.example.org."
        let value = await PlainMessage.detectLinks(in: text)
        let linked = try #require(value)
        #expect(String(linked.characters) == text)
        let links = linked.runs.compactMap(\.link)
        try #require(links.count == 2)
        #expect(links.first?.absoluteString == "mailto:team@example.org")
        #expect(links.last?.host == "www.example.org")
    }
}

@MainActor
private final class ReaderWindow {
    let window: NSWindow
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    let theme = MailTheme(density: .comfortable)
    var width: CGFloat = 680

    init() {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width + 2 * theme.readerInset, height: 640),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host.sizingOptions = []
        window.contentView = host
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func show(_ thread: MailThread, services: ReaderServices, scheme: ColorScheme = .light, reading: Bool = false)
        throws -> WKWebView
    {
        host.rootView = AnyView(
            ThreadReader(thread: thread, reading: reading, replying: false)
                .environment(\.readerServices, services)
                .environment(\.colorScheme, scheme)
                .environment(\.accessibilityEnabled, true))
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        return try #require(bodies.first)
    }

    var bodies: [WKWebView] {
        func find(in view: NSView) -> [WKWebView] {
            if let web = view as? WKWebView { return [web] }
            return view.subviews.flatMap { find(in: $0) }
        }
        return find(in: host)
    }

    func resize(to width: CGFloat) {
        self.width = width
        window.setContentSize(NSSize(width: width + 2 * theme.readerInset, height: 640))
    }

    private struct Timeout: Error {
        let bounds: CGRect
        let state: String
    }

    func wait(for view: WKWebView, condition: String) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        var state = "Awaiting layout"
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if view.alphaValue > 0, !view.isLoading, view.bounds.width == width {
                let script = """
                    const body = document.querySelector('delight-body');
                    if (!body || !(\(condition))) return "Awaiting content";
                    const measured = Math.ceil(body.getBoundingClientRect().height);
                    if (innerWidth !== width || innerHeight !== height || measured !== height)
                      return [innerWidth, innerHeight, measured].join(',');
                    return "ready";
                    """
                let result = try await view.callAsyncJavaScript(
                    script, arguments: ["width": width, "height": view.bounds.height], contentWorld: .defaultClient)
                state = try #require(result as? String)
                if state == "ready" {
                    let clip = try #require(view.enclosingScrollView?.contentView)
                    let column = view.convert(view.bounds, to: clip)
                    #expect(column.minX - clip.bounds.minX == theme.readerInset)
                    #expect(column.maxX <= clip.bounds.maxX)
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Timeout(bounds: view.bounds, state: state)
    }
}
