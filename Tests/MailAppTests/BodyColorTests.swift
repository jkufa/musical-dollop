import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct BodyColorTests {
    private nonisolated static let navy = "rgb(32, 53, 74)"
    private nonisolated static let white = "rgb(255, 255, 255)"
    private nonisolated static let black = "rgb(0, 0, 0)"
    private nonisolated static let clear = "rgba(0, 0, 0, 0)"
    private nonisolated static let directions = """
        <div style='padding:16px'><p style='color:white;margin:0'>Walk east for one block.</p>\
        <p>Turn right at the bakery.</p><a href='https://example.org'>View the map</a></div>
        """

    struct Letter: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        var dark = false
        let background: String
        let text: String
    }

    @Test(arguments: [false, true])
    func everyLineIsLegibleOnThePageColor(dark: Bool) async throws {
        let app = try await BodyWindow(
            importing: "<html><body bgcolor='#20354a' text='white'>\(Self.directions)</body></html>", dark: dark)
        defer { app.close() }
        let lines = try await app.frames("p, a")
        try #require(lines.count == 3)
        try await app.wait {
            let image = try app.image()
            return lines.allSatisfy { image.textContrast(in: $0) >= 4.5 }
        }
        let image = try app.image()
        let page = SampledColor(red: 32, green: 53, blue: 74)
        #expect(lines.allSatisfy { image.color(at: CGPoint(x: $0.minX - 8, y: $0.midY)) == page })
        #expect(try await app.style("p + p", "color") == Self.white)
    }

    @Test(arguments: [
        ("<style>a{color:#fc0}</style>", "", "rgb(255, 204, 0)"),
        ("<style>a{color:inherit}</style>", "", "rgb(255, 255, 255)"),
        ("", "style='color:#0000ee'", "rgb(0, 0, 238)"),
    ])
    func aLinkKeepsTheColorItsSenderChose(css: String, attributes: String, color: String) async throws {
        let app = try await BodyWindow(
            importing:
                "\(css)<body bgcolor='#20354a' text='white'><a href='https://example.org' \(attributes)>Map</a></body>")
        defer { app.close() }
        #expect(try await app.style("a", "color") == color)
    }

    @Test(arguments: [
        Letter(
            testDescription: "stylesheet",
            markup: "<style>body{background:#004d45;color:#eee}</style><body bgcolor='#20354a' text='white'>Map</body>",
            background: "rgb(0, 77, 69)", text: "rgb(238, 238, 238)"),
        Letter(
            testDescription: "universal selector",
            markup: "<style>*{color:#eee}</style><body bgcolor='#20354a' text='white'>Map</body>",
            background: navy, text: "rgb(238, 238, 238)"),
        Letter(
            testDescription: "inline style",
            markup: "<body bgcolor='#20354a' text='white' style='background:#fff;color:#111'>Map</body>",
            background: white, text: "rgb(17, 17, 17)"),
        Letter(
            testDescription: "background from a stylesheet",
            markup: "<style>body{background:#004d45}</style><body text='white'>Map</body>",
            background: "rgb(0, 77, 69)", text: white),
        Letter(
            testDescription: "dark design that leaves the page alone",
            markup: "<style>@media (prefers-color-scheme:dark){.card{background:#111}}</style>"
                + "<body bgcolor='#ffffff'>Map</body>",
            dark: true, background: clear, text: white),
    ])
    func theSendersCSSWins(letter: Letter) async throws { try await expectColors(of: letter) }

    @Test(arguments: [
        Letter(
            testDescription: "no text color", markup: "<body bgcolor='Navy'>Map</body>",
            background: "rgb(0, 0, 128)", text: black),
        Letter(
            testDescription: "no page color", markup: "<body text='#704411'>Map</body>", background: clear,
            text: "rgb(112, 68, 17)"),
        Letter(
            testDescription: "unknown text color", markup: "<body bgcolor='#fed' text='inkish'>Map</body>",
            background: "rgb(255, 238, 221)", text: black),
        Letter(
            testDescription: "page picture",
            markup: "<body background='https://example.org/night.png' text='white'>Map</body>", background: clear,
            text: black),
    ])
    func eachMissingColorKeepsItsDefault(letter: Letter) async throws { try await expectColors(of: letter) }

    @Test(arguments: [
        "", "nightfall", "#20354", "#20354a80", "transparent", "currentcolor", "inherit", "url(night)",
        "#000}*{color:red",
    ])
    func whiteTextNeedsThePageColorItWasChosenFor(unsupported: String) async throws {
        try await expectColors(
            of: Letter(
                testDescription: unsupported, markup: "<body bgcolor='\(unsupported)' text='white'>Map</body>",
                background: Self.clear, text: Self.black))
    }

    private func expectColors(of letter: Letter) async throws {
        let app = try await BodyWindow(importing: letter.markup, dark: letter.dark)
        defer { app.close() }
        #expect(try await app.style("delight-message", "backgroundColor") == letter.background)
        #expect(try await app.style("delight-message", "color") == letter.text)
    }

    @Test func aDarkDesignReplacesThePageColorsWithoutReloading() async throws {
        let app = try await BodyWindow(
            importing: """
                <html><head><style>
                @media (prefers-color-scheme: dark) { body { background:#122536; color:#f0f4f8 } }</style>
                </head><body bgcolor='#faeee4' text='#2c110e'>\(Self.directions)</body></html>
                """, dark: true)
        defer { app.close() }
        func shows(_ background: String, _ text: String) async throws -> Bool {
            let colors = [
                try await app.style("delight-message", "backgroundColor"), try await app.style("p + p", "color"),
            ]
            return colors == [background, text]
        }
        let generation = try await app.evaluate("document.body.dataset.generation")
        #expect(try await shows("rgb(18, 37, 54)", "rgb(240, 244, 248)"))
        app.setAppearance(dark: false)
        try await app.wait { try await shows("rgb(250, 238, 228)", "rgb(44, 17, 14)") }
        app.setAppearance(dark: true)
        try await app.wait { try await shows("rgb(18, 37, 54)", "rgb(240, 244, 248)") }
        #expect(try await app.evaluate("document.body.dataset.generation") == generation)
    }
}

@MainActor
private final class BodyWindow {
    private struct Timeout: Error {}

    private let window: NSWindow
    private let host: NSHostingView<AnyView>
    private let web: MessageWebView

    init(importing markup: String, dark: Bool = false) async throws {
        _ = NSApplication.shared
        let raw = """
            From: Walks <walks@example.org>
            Subject: Directions
            Content-Type: text/html; charset=utf-8

            \(markup)
            """
        let message = RemoteMessage(id: "directions", raw: Data(raw.utf8), unread: false)
        let thread = try #require(WireMail.threads([message], account: "reader@example.org").first)
        host = NSHostingView(rootView: AnyView(ThreadReader(thread: thread, reading: false, replying: false)))
        host.sizingOptions = []
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 640, height: 480), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        web = try #require(Self.reader(in: host))
        try await wait { [web] in web.alphaValue > 0 && !web.isLoading }
    }

    private static func reader(in view: NSView) -> MessageWebView? {
        view as? MessageWebView ?? view.subviews.lazy.compactMap { reader(in: $0) }.first
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func setAppearance(dark: Bool) { window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }

    func image() throws -> SurfaceImage { try SurfaceImage(host) }

    func wait(until ready: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while try await !ready() {
            guard ContinuousClock.now < deadline else { throw Timeout() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func evaluate(_ expression: String) async throws -> String {
        try #require(
            try await web.callAsyncJavaScript("return \(expression)", contentWorld: .defaultClient) as? String)
    }

    func style(_ selector: String, _ property: String) async throws -> String {
        try await evaluate("getComputedStyle(document.querySelector('\(selector)')).\(property)")
    }

    func frames(_ selector: String) async throws -> [CGRect] {
        let boxes = try await evaluate(
            """
            [...document.querySelectorAll('\(selector)')].map(element => {
              const range = new Range();
              range.selectNodeContents(element);
              const {x, y, width, height} = range.getBoundingClientRect();
              return [x, y, width, height].join();
            }).join(';')
            """)
        return boxes.split(separator: ";").compactMap { box in
            let sides = box.split(separator: ",").compactMap { Double($0) }
            guard sides.count == 4 else { return nil }
            return host.convert(CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]), from: web)
        }
    }
}
