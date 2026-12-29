import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct LinkInkTests {
    private nonisolated static let link = "<a href='https://example.org/open'>Read the story</a>"
    private nonisolated static let anchor = "<a href='https://example.org'>"
    private nonisolated static let story =
        "<b>The reading room</b><p>At first light the bakery is already open.</p>\(link)"
    private static let day = "rgb(0, 0, 238)"
    private static let night = "rgb(158, 158, 255)"

    struct Letter: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        let words: String

        init(_ testDescription: String, _ markup: String, words: String = "a") {
            self.testDescription = testDescription
            self.markup = markup
            self.words = words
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

    private nonisolated static let labels = [
        Letter(
            "dark label on a white page",
            "<div style='background:#fff'>\(anchor)<span style='background:#20354a'>Browse maps</span></a></div>",
            words: "a span"),
        Letter(
            "dark label in plain mail", "<p>Hello</p>\(anchor)<b style='background:#004d45'>Browse maps</b></a>",
            words: "a b"),
        Letter(
            "words beside a white label",
            "<div style='background:#333'>\(anchor)<b>Read</b> <span style='background:#fff'>now</span></a></div>",
            words: "a b"),
        Letter(
            "white label beside words",
            "<div style='background:#333'>\(anchor)<b>Read</b> <span style='background:#fff'>now</span></a></div>",
            words: "a span"),
        Letter(
            "white label before the link’s own words",
            "<div style='background:#333'>\(anchor)<i style='background:#fff'>New</i> <b>read</b> it</a></div>",
            words: "a b"),
        Letter(
            "dark label inside a white label",
            "<div style='background:#333'>\(anchor)Read <span style='background:#fff'>the "
                + "<b style='background:#004d45'>news</b></span></a></div>",
            words: "a b"),
        Letter(
            "name of a blocked picture",
            "<div style='background:#004d45;padding:16px'>\(anchor)"
                + "<img src='https://images.example.org/shop' alt='Shop now' width='200' height='40'></a></div>",
            words: "a img"),
        Letter(
            "dark gradient declared apart from a white fill",
            "<style>.card{background-image:linear-gradient(#004d45,#20354a)}</style>"
                + "<div class='card' style='background-color:#fff;padding:16px'>\(link)</div>"),
        Letter(
            "dark gradient that doesn’t repeat",
            "<div style='background:linear-gradient(#004d45,#20354a) no-repeat;padding:16px'>\(link)</div>"),
        Letter(
            "dark row under a cell that spans two",
            "<table style='background:#fff'><tr style='background:#004d45'><td rowspan='2'>\(link)</td><td>1</td></tr>"
                + "<tr><td style='height:80px'>2</td></tr></table>"),
        Letter(
            "dark cell in a white column",
            "<table><colgroup><col style='background:white'></colgroup>"
                + "<tr><td style='background:#20354a'>\(link)</td></tr></table>"),
        Letter(
            "gray label before clear words",
            "<p>Hello</p>\(anchor)<span style='background:#707070'>Read</span> <b>now</b></a>", words: "a span"),
        Letter(
            "dark fill under a stripe",
            "<div style='background:linear-gradient(#06c,#06c) no-repeat 0 100%/100% 2px,#20354a;padding:16px'>"
                + "\(link)</div>"),
        Letter(
            "translucent layers",
            "<div style='background:#fff'><div style='background:rgba(0,0,0,.6)'>"
                + "<div style='background:rgba(0,0,0,.6);padding:16px'>\(link)</div></div></div>"),
    ]

    @Test(arguments: backed + labels, [false, true])
    func linksWithoutAColorStandOutFromTheirBacking(letter: Letter, dark: Bool) async throws {
        let app = try await LinkWindow(letter.markup, dark: dark)
        defer { app.close() }
        let contrast = try await app.settledTextContrast(of: letter.words)
        #expect(contrast >= 4.5)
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
        Letter(
            "white label in a gray box",
            "<div style='background:#707070'>\(anchor)<span style='background:#fff'>Open</span></a></div>",
            words: "a span"),
        Letter(
            "light gradient button in a dark box",
            "<div style='background:#333;color:white'><a href='https://example.org' "
                + "style='background:linear-gradient(#fff,#eee)'>Open</a></div>"),
        Letter(
            "nearly white button in a dark box",
            "<div style='background:#333;color:white'><a href='https://example.org' "
                + "style='background:rgba(255,255,255,.98)'>Open</a></div>"),
        Letter(
            "white fill that beats an inline gray one",
            "<style>.card{background-color:white!important}</style><div class='card' "
                + "style='background-color:#707070;background-image:none!important'>\(anchor)Open</a></div>"),
        Letter(
            "light gradient box inside a dark one",
            "<div style='background:#333;color:white'><div style='background:linear-gradient(#fff,#eee)'>\(link)</div>"
                + "</div>"),
        Letter(
            "dark box that collapsed around a float",
            "<div style='background:#333'><a href='https://example.org' style='float:left'>Open</a></div>"),
        Letter(
            "words past the end of a short dark box",
            "<div style='background:#333;height:4px'><p style='margin:0;padding:12px 0'>\(link)</p></div>"),
        Letter(
            "clear words after a gray label",
            "<p>Hello</p>\(anchor)<span style='background:#707070'>Read</span> <b>now</b></a>", words: "a b"),
        Letter(
            "dark stripe below the words",
            "<div style='background:linear-gradient(#000,#000) no-repeat 0 100%/100% 2px,#eee;padding:16px;color:#111'>"
                + "\(link)</div>"),
        Letter(
            "white patch over a dark fill",
            "<div style='background:linear-gradient(#fff,#fff) no-repeat 0 0/100% 60px,#333;padding:16px'>\(link)"
                + "</div>"),
        Letter(
            "dark gradient that starts below the words",
            "<div style='background:linear-gradient(#000,#000) no-repeat 0 60px,#eee;padding:16px 16px 60px'>\(link)"
                + "</div>"),
        Letter(
            "white column in a gray table",
            "<table style='background:#707070'><colgroup><col style='background:white'></colgroup>"
                + "<tr><td>\(link)</td></tr></table>"),
        Letter(
            "white column group in a dark table",
            "<table style='background:#333'><colgroup span='2' style='background:white'></colgroup>"
                + "<tr><td>Hello</td><td>\(link)</td></tr></table>"),
        Letter(
            "clear words after a gray label in a white column",
            "<table style='background:#707070'><colgroup><col style='background:white'></colgroup><tr><td>"
                + "\(anchor)<span style='background:#333'>Read</span> <b>now</b></a></td></tr></table>",
            words: "a b"),
        Letter(
            "white row under a cell that spans two",
            "<table style='background:#333'><tr style='background:#fff'><td rowspan='2'>\(link)</td><td>1</td></tr>"
                + "<tr><td style='height:80px'>2</td></tr></table>"),
        Letter(
            "dark box that is hidden",
            "<style>.off{visibility:hidden}.off p{visibility:visible}</style>"
                + "<div class='off' style='background:#333'><p>\(link)</p></div>"),
        Letter("plain mail", "<p>Hello</p>\(link)"),
        Letter("white page", "<body style='background:#fff;color:#111'>\(link)</body>"),
        Letter("pale tint", "<body style='background:rgba(0,0,0,.04);color:#111'>\(link)</body>"),
        Letter("colored words", "<div style='color:#704411'>\(link)</div>"),
    ])
    func legibleLinksKeepTheSystemColor(letter: Letter) async throws {
        let app = try await LinkWindow(letter.markup)
        defer { app.close() }
        #expect(try await app.colorInSRGB(of: letter.words) == Self.day)
        #expect(try await app.settledTextContrast(of: letter.words) >= 4.5)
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

    @Test(arguments: [
        ("style='background:#fff;color:#005450'", "style='background:#fff'"),
        ("style='color:#005450'", "style='background:#111'"),
        ("", "style='background:#fff;color:#005450'"),
    ])
    func theSendersColorWinsInsideALinkToo(link: String, label: String) async throws {
        let app = try await LinkWindow(
            "<div style='background:#262626'><a href='https://example.org' \(link)>"
                + "<span \(label)>Opening hours</span></a></div>")
        defer { app.close() }
        #expect(try await app.colorInSRGB(of: "a span") == "rgb(0, 84, 80)")
    }

    @Test func aLinkSuitsTheBoxItScrollsAcross() async throws {
        let app = try await LinkWindow(
            "<div style='background:#20354a;color:#fff'><table style='width:1600px;max-width:none'><tr>"
                + "<td style='width:1400px'>Hello</td><td>\(Self.link)</td></tr></table></div>")
        defer { app.close() }
        #expect(try await app.evaluate("String(document.links[0].getBoundingClientRect().left > innerWidth)") == "true")
        #expect(try await app.colorInSRGB() == Self.night)
    }

    @Test func aLabelKeepsAVisibleUnderline() async throws {
        let app = try await LinkWindow(
            "<div style='background:#333;font-size:40px'>\(Self.anchor)Read "
                + "<span style='background:#fff'>now</span></a></div>")
        defer { app.close() }
        #expect(try await app.settledTextContrast(of: "a span", lowerPart: 0.2) >= 4.5)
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

    func colorInSRGB(of selector: String = "a") async throws -> String {
        try await evaluate(
            """
            (() => {
              const canvas = document.createElement('canvas').getContext('2d');
              canvas.fillStyle = getComputedStyle(document.querySelector('delight-body \(selector)')).color;
              canvas.fillRect(0, 0, 1, 1);
              return `rgb(${[...canvas.getImageData(0, 0, 1, 1).data].slice(0, 3).join(', ')})`;
            })()
            """)
    }

    func settledTextContrast(of selector: String = "a", lowerPart: CGFloat = 1) async throws -> Double {
        let frame = try await evaluate(
            """
            (() => {
              const {x, y, width, height} = document.querySelector('delight-body \(selector)').getBoundingClientRect();
              return [x, y, width, height].join();
            })()
            """)
        let sides = frame.split(separator: ",").compactMap { Double($0) }
        try #require(sides.count == 4)
        let words = CGRect(
            x: sides[0], y: sides[1] + sides[3] * (1 - lowerPart), width: sides[2], height: sides[3] * lowerPart)
        let paintDeadline = ContinuousClock.now + .seconds(3)
        let unpainted = 1.0
        var samples: [Double] = []
        try await wait {
            samples.append(try SurfaceImage(host).textContrast(in: host.convert(words, from: web)))
            let latest = Set(samples.suffix(3))
            let isSteady = samples.count >= 3 && latest.count == 1 && latest != [unpainted]
            return isSteady || ContinuousClock.now > paintDeadline
        }
        return try #require(samples.last)
    }
}
