import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReaderSurfaceTests {
    struct Styled: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        let canvas: SampledColor
        let corner: SampledColor

        static let all = [
            Styled(
                testDescription: "text color", markup: "<p style='color:#111111'>Proofs</p>",
                canvas: .gray(255), corner: .gray(255)),
            Styled(
                testDescription: "newsletter",
                markup: "<body style='background:#f4f4f4; color:#111111; padding:20px'>Proofs</body>",
                canvas: .gray(244), corner: .gray(244)),
            Styled(
                testDescription: "dark design",
                markup: """
                    <style>@media (prefers-color-scheme: dark) { body { background:#0a0a0a; color:#ededed } }</style>
                    <body style="padding:20px">Proofs</body>
                    """,
                canvas: .gray(10), corner: .gray(10)),
            Styled(
                testDescription: "black picture",
                markup: """
                    <img width="40" height="40" alt="" src="data:image/png;base64,\
                    iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC">
                    """,
                canvas: .gray(30), corner: .gray(0)),
        ]
    }

    @Test func unstyledMailSharesTheDarkSurfaceBehindIt() async throws {
        let app = MessageWindow("<p>Proofs</p><p><a href='https://example.org'>Contact sheet</a></p>")
        defer { app.close() }
        app.show(dark: true, over: .brown)
        let body = try await app.loadedBody()
        _ = try await body.callAsyncJavaScript("window.kept = true", contentWorld: .defaultClient)
        try #require(app.window.makeFirstResponder(body))
        for (dark, surface) in [(true, NSColor.brown), (true, .darkGray), (false, .white), (true, .brown)] {
            app.show(dark: dark, over: surface)
            try await app.until { $0.canvas == $0.margin && $0.ink.contrast(with: $0.canvas) > 4.5 }
        }

        #expect(app.body === body)
        #expect(app.window.firstResponder === body)
        let kept = try await body.callAsyncJavaScript("return window.kept", contentWorld: .defaultClient)
        #expect(kept as? Bool == true)
    }

    @Test(arguments: Styled.all)
    func mailWithItsOwnColorsOrPicturesKeepsThem(message: Styled) async throws {
        let app = MessageWindow(message.markup)
        defer { app.close() }
        app.show(dark: true, over: .brown)
        _ = try await app.loadedBody()
        try await app.until { $0.canvas == message.canvas && $0.corner == message.corner }
    }

    @Test func replacingUnstyledMailRestoresTheCanvas() async throws {
        let app = MessageWindow("<p>Proofs</p>")
        defer { app.close() }
        app.show(dark: true, over: .brown)
        let body = try await app.loadedBody()
        try await app.until { $0.canvas == $0.margin }
        app.markup = "<p style='color:#111111'>Proofs</p>"
        app.show(dark: true, over: .brown)
        try await app.until { $0.canvas == .gray(255) }
        app.markup = "<p>Proofs</p>"
        app.show(dark: true, over: .brown)
        try await app.until { $0.canvas == $0.margin }
        #expect(app.body === body)
    }
}

extension SampledColor {
    fileprivate static func gray(_ level: Int) -> SampledColor { SampledColor(red: level, green: level, blue: level) }
}

@MainActor
private final class MessageWindow {
    struct Colors {
        let corner: SampledColor
        let canvas: SampledColor
        let margin: SampledColor
        let ink: SampledColor
    }

    private static let size = CGSize(width: 400, height: 240)
    let window: NSWindow
    var markup: String
    private let host = NSHostingView(rootView: AnyView(EmptyView()))

    init(_ markup: String) {
        self.markup = markup
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = host
    }

    var body: MessageWebView? {
        func find(_ view: NSView) -> MessageWebView? {
            view as? MessageWebView ?? view.subviews.lazy.compactMap(find).first
        }
        return find(host)
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func show(dark: Bool, over surface: NSColor) {
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let message = MailMessage(
            id: 1, sender: "Elena", address: "elena@example.org", timestamp: "", body: .html(markup), bodyText: "Proofs"
        )
        host.rootView = AnyView(
            HTMLMessage(message: message, markup: markup)
                .padding(40)
                .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
                .background(Color(nsColor: surface)))
        layout()
    }

    func loadedBody() async throws -> MessageWebView {
        try await wait { self.body.map { $0.alphaValue > 0 && !$0.isLoading } == true }
        return try #require(body)
    }

    func colors(in body: MessageWebView) throws -> Colors {
        let image = try SurfaceImage(host)
        let page = host.convert(body.bounds, from: body)
        let canvas = image.color(at: CGPoint(x: page.maxX - 8, y: page.midY))
        return Colors(
            corner: image.color(at: CGPoint(x: page.minX + 8, y: page.minY + 8)), canvas: canvas,
            margin: image.color(at: CGPoint(x: page.maxX + 8, y: page.midY)),
            ink: image.strongestColor(in: page, on: canvas))
    }

    func until(_ matches: (Colors) -> Bool) async throws {
        try await wait {
            guard let body = self.body, body.alphaValue > 0, !body.isLoading else { return false }
            return matches(try self.colors(in: body))
        }
    }

    private func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    private func wait(for ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            layout()
            if try ready() { return }
            let seen = try body.map(colors)
            try #require(ContinuousClock.now < deadline, "\(String(describing: seen))")
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
