import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct LinkInkTests {
    private nonisolated static let link = "<a href='https://example.org/open'>Read the story</a>"
    private nonisolated static let story =
        "<b>The reading room</b><p>At first light the bakery is already open.</p>\(link)"
    private static let day = "rgb(0, 0, 238)"
    private static let night = "rgb(158, 158, 255)"

    struct Letter: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String

        init(_ testDescription: String, _ markup: String) {
            self.testDescription = testDescription
            self.markup = markup
        }
    }

    private nonisolated static let backed = [
        Letter("white text on green", "<div style='background-color:#004d45;color:white;padding:16px'>\(story)</div>"),
        Letter(
            "white text on a navy page",
            "<html><body style='color:#ffffff;background-color:#20354a'><div style='padding:16px'>\(story)</div></body>"
                + "</html>"),
        Letter(
            "text colored apart from its link",
            "<table bgcolor='#20354a' cellpadding='16'><tr><td><p style='color:#fff'>Hello</p>\(link)</td></tr></table>"
        ),
        Letter(
            "white card inside a dark page",
            "<body style='background:#111;color:#eee;padding:16px'><div style='background:#fff'>\(link)</div></body>"),
        Letter(
            "clear box inside a dark one",
            "<style>.card{background:#004d45}.card div{background:none}</style>"
                + "<div class='card'><div style='padding:16px'>\(link)</div></div>"),
        Letter(
            "stylesheet over a table attribute",
            "<style>td{background:#20354a !important}</style>"
                + "<table><tr><td bgcolor='#ffffff' style='background:#fff;padding:16px'>\(link)</td></tr></table>"),
        Letter(
            "light section in a dark design",
            "<style>@media (prefers-color-scheme: dark){body{background:#122536;color:#eee}}</style>"
                + "<body><div style='background:#faeee4;color:#2c110e;padding:16px'>\(link)</div></body>"),
        Letter(
            "button without a text color",
            "<p style='color:#111'>Hello</p>"
                + "<a href='https://example.org' style='background:#004d45;padding:8px'>Read the story</a>"),
        Letter("highlighted words", "<p><mark>\(link)</mark></p>"),
        Letter(
            "white text on a gradient",
            "<div style='background:linear-gradient(#004d45,#20354a);color:#fff;padding:16px'>\(story)</div>"),
        Letter(
            "white text on a nearly solid fill",
            "<div style='background:rgba(0,77,69,.97);color:#fff;padding:16px'>\(story)</div>"),
        Letter(
            "white text on a translucent fill",
            "<div style='background:rgba(0,0,0,.8);color:#fff;padding:16px'>\(story)</div>"),
    ]

    @Test(arguments: backed, [false, true])
    func linksWithoutAColorStandOutFromTheirBacking(letter: Letter, dark: Bool) async throws {
        let app = try await LinkWindow(letter.markup, dark: dark)
        defer { app.close() }
        #expect(try await app.settledTextContrast() >= 4.5)
        #expect(try await app.style("textDecorationLine") == "underline")
    }

    @Test(arguments: [
        "#000", "#2d2d2d", "#666", "#757575", "#777", "#888", "#b0b0b0", "#c00", "#e8590c", "#0a0", "#00f",
    ])
    func everyBackingLeavesRoomForALegibleLink(color: String) async throws {
        let app = try await LinkWindow("<div style='background:\(color);padding:16px'>\(Self.link)</div>")
        defer { app.close() }
        #expect(try await app.settledTextContrast() >= 4.5)
    }

    @Test(arguments: [
        Letter("plain mail", "<p>Hello</p>\(link)"),
        Letter("white page", "<body style='background:#fff;color:#111'>\(link)</body>"),
        Letter("pale tint", "<body style='background:rgba(0,0,0,.04);color:#111'>\(link)</body>"),
        Letter("colored words", "<div style='color:#704411'>\(link)</div>"),
    ])
    func legibleLinksKeepTheSystemColor(letter: Letter) async throws {
        let app = try await LinkWindow(letter.markup)
        defer { app.close() }
        #expect(try await app.colorInSRGB() == Self.day)
    }

    @Test(arguments: [
        ("<style>a{color:#0a5}</style>", "", "rgb(0, 170, 85)"),
        ("<style>a:link{color:#fc0;text-decoration:none}</style>", "", "rgb(255, 204, 0)"),
        ("<style>div *{color:#abc}</style>", "", "rgb(170, 187, 204)"),
        ("<style>a{color:inherit}</style>", "", "rgb(255, 255, 255)"),
        ("<style>@media (min-width:1px){.go{color:#fc0}}</style>", "class='go'", "rgb(255, 204, 0)"),
        ("", "style='color:inherit;text-decoration:none'", "rgb(255, 255, 255)"),
        ("", "style='color:#0000ee'", "rgb(0, 0, 238)"),
        ("", "style='color:#004d45'", "rgb(0, 77, 69)"),
    ])
    func theSendersColorWins(css: String, attributes: String, color: String) async throws {
        let link = "<a href='https://example.org' \(attributes)>Read</a>"
        let app = try await LinkWindow("\(css)<div style='background:#004d45;color:#fff'>\(link)</div>")
        defer { app.close() }
        #expect(try await app.colorInSRGB() == color)
        let removesLine = (css + attributes).contains("text-decoration:none")
        #expect(try await app.style("textDecorationLine") == (removesLine ? "none" : "underline"))
    }

    @Test func linksFollowTheAppearanceAndWidthWithoutReloading() async throws {
        let css = """
            <style>
            @media (prefers-color-scheme: dark) { .page { background:#122536 !important; color:#f0f4f8 !important } }
            @media (max-width: 400px) { .page { background:#004d45 !important; color:#fff !important } }
            </style>
            """
        let app = try await LinkWindow(
            "\(css)<div class='page' style='background:#faeee4;color:#2c110e;padding:16px'>\(Self.story)</div>")
        defer { app.close() }
        let generation = try await app.evaluate("document.body.dataset.generation")
        #expect(try await app.colorInSRGB() == Self.day)
        app.setAppearance(dark: true)
        try await app.wait { try await app.colorInSRGB() == Self.night }
        #expect(try await app.settledTextContrast() >= 4.5)
        app.setAppearance(dark: false)
        try await app.wait { try await app.colorInSRGB() == Self.day }
        app.resize(to: 380)
        try await app.wait { try await app.colorInSRGB() != Self.day }
        #expect(try await app.settledTextContrast() >= 4.5)
        #expect(try await app.evaluate("document.body.dataset.generation") == generation)
    }

    @Test func plainMailKeepsTheSystemColorInDarkMode() async throws {
        let app = try await LinkWindow("<p>Hello</p>\(Self.link)", dark: true)
        defer { app.close() }
        #expect(try await app.colorInSRGB() == Self.night)
    }

    @Test func aColorOnlyChangesTheInkOfALink() async throws {
        let frames =
            "JSON.stringify([...document.querySelectorAll('delight-body *')].map(e => e.getBoundingClientRect()))"
        func layout(_ style: String) async throws -> String {
            let app = try await LinkWindow(
                "<div style='background:#004d45;color:#fff;padding:16px'>\(Self.story)</div>"
                    .replacing("<a ", with: "<a \(style) "))
            defer { app.close() }
            return try await app.evaluate(frames)
        }
        #expect(try await layout("") == layout("style='color:#0000ee'"))
    }
}

@MainActor
private final class LinkWindow {
    private struct Timeout: Error {}

    private let window: NSWindow
    private let host: NSHostingView<AnyView>
    private let web: MessageWebView

    init(_ markup: String, dark: Bool = false) async throws {
        _ = NSApplication.shared
        let message = MailMessage(
            id: 1, sender: "June Park", address: "june@example.org", timestamp: "", body: .html(markup),
            bodyText: "Morning editions")
        let thread = MailThread(id: 1, subject: "Morning editions", preview: "", unread: false, latest: message)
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

    func resize(to width: CGFloat) { window.setContentSize(CGSize(width: width, height: 480)) }

    func wait(until ready: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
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

    func style(_ property: String) async throws -> String {
        try await evaluate("getComputedStyle(document.links[0]).\(property)")
    }

    func colorInSRGB() async throws -> String {
        try await evaluate(
            """
            (() => {
              const canvas = document.createElement('canvas').getContext('2d');
              canvas.fillStyle = getComputedStyle(document.links[0]).color;
              canvas.fillRect(0, 0, 1, 1);
              return `rgb(${[...canvas.getImageData(0, 0, 1, 1).data].slice(0, 3).join(', ')})`;
            })()
            """)
    }

    func settledTextContrast() async throws -> Double {
        let frame = try await evaluate(
            """
            (() => {
              const {x, y, width, height} = document.links[0].getBoundingClientRect();
              return [x, y, width, height].join();
            })()
            """)
        let sides = frame.split(separator: ",").compactMap { Double($0) }
        try #require(sides.count == 4)
        let link = CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
        var last = -1.0
        var contrast = 0.0
        try await wait {
            last = contrast
            contrast = try SurfaceImage(host).textContrast(in: host.convert(link, from: web))
            return contrast == last
        }
        return contrast
    }
}
