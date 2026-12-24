import MailCore
import SwiftUI
import Testing
import WebKit

@testable import MailApp

@MainActor
struct HTMLPerformanceTests {
    private struct Provider: MailProviderClient {
        let messages: [RemoteMessage]
        func inbox(limit: Int) -> [RemoteMessage] { Array(messages.prefix(limit)) }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    private struct Sample: Encodable {
        let hostUpdateMS: Double
        let asynchronousLayoutMS: Double
        let selectionToReadyMS: Double
    }

    private struct Report: Encodable {
        let os: String
        let wireBytes: Int
        let importAndCacheMS: Double
        let reopenMS: Double
        let cold: Sample
        let warm: [Sample]
        let warmMedianMS: Double
        let warmMaximumMS: Double
        let wideHeight: CGFloat
        let narrowHeight: CGFloat
        let newsletterFilterMSByByteCount: [String: Double]
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELIGHT_BENCHMARK"] == "1"))
    func measureNotifications() async throws {
        let local = URL.currentDirectory().appending(path: ".local")
        let folder = local.appending(path: "tests/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let provider = Provider(messages: (0...10).map(notification))
        let identity = MailIdentity(provider: .gmail, address: "reader@example.invalid")
        func store() -> ConnectedStore { ConnectedStore(identity: identity, client: provider, folder: folder) }
        let start = ContinuousClock.now
        _ = try await store().refresh(keeping: [])
        let cached = ContinuousClock.now
        let threads = try await store().cached()
        let reopened = ContinuousClock.now
        try #require(threads.count == provider.messages.count)
        try #require(threads == WireMail.threads(provider.messages, account: identity.address))

        _ = NSApplication.shared
        let theme = MailTheme(density: .comfortable)
        let width = theme.readerWidth
        let insets = 2 * theme.readerInset
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width + insets, height: 720), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView<ThreadReader?>(rootView: nil)
        host.sizingOptions = []
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        try #require(!window.isVisible)
        var samples: [Sample] = []
        for thread in threads {
            let selected = ContinuousClock.now
            host.rootView = ThreadReader(thread: thread, reading: false, replying: false)
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            let updated = ContinuousClock.now
            _ = try await readyView(in: host, thread: thread, width: width)
            let ready = ContinuousClock.now
            samples.append(
                Sample(
                    hostUpdateMS: (updated - selected) / .milliseconds(1),
                    asynchronousLayoutMS: (ready - updated) / .milliseconds(1),
                    selectionToReadyMS: (ready - selected) / .milliseconds(1)))
        }

        let last = try #require(threads.last)
        let wide = try #require(webView(in: host)).bounds.height
        window.setContentSize(NSSize(width: 320 + insets, height: 720))
        let narrow = try await readyView(in: host, thread: last, width: 320).bounds.height
        try #require(narrow > wide)
        window.setContentSize(NSSize(width: width + insets, height: 720))
        let reader = try await readyView(in: host, thread: last, width: width)
        try #require(reader.bounds.height == wide)

        let cold = samples.removeFirst()
        let durations = samples.map(\.selectionToReadyMS).sorted()
        let median = (durations[(durations.count - 1) / 2] + durations[durations.count / 2]) / 2
        let report = Report(
            os: ProcessInfo.processInfo.operatingSystemVersionString,
            wireBytes: provider.messages.reduce(0) { $0 + $1.raw.count },
            importAndCacheMS: (cached - start) / .milliseconds(1), reopenMS: (reopened - cached) / .milliseconds(1),
            cold: cold, warm: samples, warmMedianMS: median,
            warmMaximumMS: try #require(durations.last), wideHeight: wide, narrowHeight: narrow,
            newsletterFilterMSByByteCount: try await Self.newsletterTimings())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: local.appending(path: "html-performance.json"), options: .atomic)

        let snapshot = try await reader.takeSnapshot(configuration: nil)
        let bitmap = try #require(snapshot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: local.appending(path: "reader-notification.png"), options: .atomic)
    }

    @concurrent
    private static func newsletterTimings() async throws -> [String: Double] {
        let row = """
            <tr><td style="padding: 12px 20px; font:normal 16px/24px 'Helvetica Neue', Arial, sans-serif; \
            background-color: #fff;" align="left">
            <img width="24" height="24" src="https://images.example.invalid/icon.png" alt="">
            <p>New requests are available. Check <a style="text-decoration:none; color:#0066cc;" \
            href="https://example.org/links?foo=1&amp;bar=2">your dashboard</a> for details.</p></td></tr>
            """
        var medians: [String: Double] = [:]
        for count in [260, 1_000] {
            let source = """
                <!DOCTYPE html><html><head><meta charset="UTF-8"><style type="text/css">
                /* webmail reset */
                table { border-collapse: collapse; }
                p { margin: 0 0 12px; color: #1d1d1f; font-size: 17px; line-height: 25px; }
                .logo { text-align:right; padding-bottom:20px; }
                @media only screen and (max-width: 620px) { .grid { width: 100% !important; min-width:0 !important; } }
                </style></head>
                <body style="margin:0; padding:0"><div style="display:none; max-height:0;overflow:hidden;">\
                Hidden preview</div>
                <table width="600" class="grid" cellspacing="0" cellpadding="0" role="presentation">
                \(String(repeating: row, count: count))
                </table></body></html>
                """
            var durations: [Double] = []
            for index in 0...5 {
                let start = ContinuousClock.now
                let result = ReaderHTML.prepare(source, forDisplay: true)
                let elapsed = ContinuousClock.now - start
                let html = try #require(result)
                try #require(html.images.count == 1 && html.markup.contains("padding:12px 20px"))
                if index > 0 { durations.append(elapsed / .milliseconds(1)) }
            }
            medians[String(source.utf8.count)] = durations.sorted()[durations.count / 2]
        }
        return medians
    }

    private func webView(in view: NSView) -> WKWebView? {
        if let reader = view as? WKWebView { return reader }
        return view.subviews.lazy.compactMap { webView(in: $0) }.first
    }

    private func readyView(in host: NSView, thread: MailThread, width: CGFloat) async throws -> WKWebView {
        let id = try #require(thread.latest.remoteID)
        let probe = """
            const cell = document.querySelector("td");
            const link = document.querySelector("a");
            const image = document.querySelector("img");
            const paragraphs = document.querySelectorAll("p");
            if (!cell || !link || !image || paragraphs.length !== 2) return "missing content";
            if (link.href !== expected || link.getBoundingClientRect().width <= 0) return "link";
            if (getComputedStyle(cell).paddingLeft !== "20px" ||
                getComputedStyle(paragraphs[0]).marginBottom !== "6px") return "styles";
            if (!image.complete || image.naturalWidth !== 24 || image.naturalHeight !== 24) return "logo";
            await image.decode();
            const table = document.querySelector("table").getBoundingClientRect();
            if (innerWidth !== width || document.documentElement.scrollWidth > width) return "width";
            if (innerHeight !== height || Math.abs(table.height - height) > 1) return "height";
            if (link.getBoundingClientRect().bottom > height) return "clipped footer";
            return "ready";
            """
        let deadline = ContinuousClock.now + .seconds(10)
        var state = "waiting for WebKit"
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if let reader = webView(in: host), reader.bounds.width == width, !reader.isLoading, reader.alphaValue > 0 {
                let result = try await reader.callAsyncJavaScript(
                    probe,
                    arguments: [
                        "expected": "https://example.invalid/reports/\(id)", "width": width,
                        "height": reader.bounds.height,
                    ],
                    contentWorld: .defaultClient)
                state = try #require(result as? String)
                if state == "ready" { return reader }
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw TimeoutError(state: state, frame: webView(in: host)?.frame)
    }

    private struct TimeoutError: Error {
        let state: String
        let frame: CGRect?
    }

    private func notification(_ index: Int) -> RemoteMessage {
        let raw = """
            From: Activity Reports <reports@example.invalid>
            To: reader@example.invalid
            Subject: Weekly report \(index)
            Message-ID: <report-\(index)@example.invalid>
            MIME-Version: 1.0
            Content-Type: multipart/alternative; boundary=choices

            --choices
            Content-Type: text/plain; charset=utf-8

            Weekly report \(index)\(String(repeating: "\n", count: 24))Your report is ready.
            --choices
            Content-Type: multipart/related; boundary=notice

            --notice
            Content-Type: text/html; charset=utf-8

            <table width="100%" cellspacing="0"><tr><td style="padding:20px;background-color:#f2f5fb;color:#182640">
            <img src="cid:logo-\(index)@example.invalid" alt="Activity Reports">
            <p style="margin:8px 0 6px"><strong>Your weekly report is ready</strong></p>
            <p style="margin:0 0 6px">See what changed across your projects this week and review open requests.</p>
            <a href="https://example.invalid/reports/\(index)">View report \(index)</a>
            </td></tr></table>
            --notice
            Content-Type: image/png
            Content-Transfer-Encoding: base64
            Content-ID: <logo-\(index)@example.invalid>

            iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAZklEQVR4nGPQCltFFcQwwg36//8/
            FQz6DwMUGfQfFZBp0H9sgGSD0DQTNAu7QVi14TcLi0F4NOCRQjeIoBdwKWAgyRQ8ymjjImqGETVj
            jZrpCNMsgpFAl7yGZhZ+ZXQsj4hEg88gACv1XGZOF7aFAAAAAElFTkSuQmCC
            --notice--
            --choices--

            """
        return RemoteMessage(id: String(index), raw: Data(raw.replacing("\n", with: "\r\n").utf8), unread: true)
    }
}
