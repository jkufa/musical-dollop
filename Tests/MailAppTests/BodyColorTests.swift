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
        let lines = try await app.lines()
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
            dark: true, background: white, text: black),
        Letter(
            testDescription: "text color from a stylesheet",
            markup: "<style>body{color:#fc0}</style><body bgcolor='#000000'>Map</body>",
            background: black, text: "rgb(255, 204, 0)"),
    ])
    func theSendersCSSWins(letter: Letter) async throws { try await expectColors(of: letter) }

    @Test(arguments: [
        Letter(
            testDescription: "no text color", markup: "<body bgcolor='Navy'>Map</body>",
            background: "rgb(0, 0, 128)", text: white),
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

    struct Page: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String

        init(_ testDescription: String, _ markup: String) {
            self.testDescription = testDescription
            self.markup = markup
        }
    }

    private nonisolated static let route = """
        <div style='padding:16px'><p style='margin:0'>Meet outside the bakery at nine.</p>\
        <a href='https://example.org/tour'>Details of the route</a></div>
        """
    private nonisolated static let card = "<tr><td>Bring a paper map.</td></tr></table>"

    private nonisolated static func darkDesign(_ rules: String, _ body: String) -> String {
        "<style>@media (prefers-color-scheme:dark){\(rules)}</style>\(body)"
    }

    @Test(
        arguments: [
            Page("plain mail", route),
            Page("dark page", "<body bgcolor='#000000'>\(route)</body>"),
            Page(
                "dark page around a white card",
                "<body bgcolor='#333333'><table bgcolor='#ffffff'>\(card)<p style='color:#ccc'>North Pier</p></body>"),
            Page(
                "dark page above a white card", "<body bgcolor='#333333'>\(route)<table bgcolor='#fff'>\(card)</body>"),
            Page(
                "dark page above a white card from a stylesheet",
                "<style>.card{background:#fff}</style><body bgcolor='#000'>\(route)<table class='card'>\(card)</body>"),
            Page("dark page above a dark card", "<body bgcolor='#000'>\(route)<table bgcolor='#222'>\(card)</body>"),
        ], [false, true])
    func aPageColorWithoutATextColorKeepsWordsLegible(page: Page, dark: Bool) async throws {
        try await expectLegibleWords(in: page, dark: dark)
    }

    @Test(
        arguments: [
            Page("white text alone", "<body text='white'>\(route)</body>"),
            Page(
                "white text without its picture",
                "<body text='white' style='background:#000 url(https://example.org/night.png)'>\(route)</body>"),
            Page("white text on a navy table", "<body text='white'><table bgcolor='navy'>\(card)</body>"),
            Page(
                "white text on a page that CSS turns white",
                "<body bgcolor='#000000' text='white' style='background:#fff'>\(route)</body>"),
        ], [false, true])
    func aTextColorWithoutItsBackgroundKeepsWordsLegible(page: Page, dark: Bool) async throws {
        try await expectLegibleWords(in: page, dark: dark)
    }

    private nonisolated static let whitePage = "<body bgcolor='white' text='black'>"
    private nonisolated static let footer = "<div class='footer'>North Pier</div></body>"

    @Test(
        arguments: [
            Page(
                "dark footer",
                darkDesign(
                    ".footer{background:#111;color:#fff}",
                    "\(whitePage)<div style='background:white'>\(route)</div>\(footer)")),
            Page(
                "dark footer without a page text color",
                darkDesign(
                    ".footer{background:#111} .footer b{color:#eee}",
                    "<body bgcolor='white'><div style='background:white'>\(route)</div>\(footer)")),
            Page(
                "dark footer without a text color",
                darkDesign(".footer{background:#111}", "\(whitePage)<p style='color:#222'>Hello</p>\(route)\(footer)")),
            Page(
                "dark footer in a narrow window",
                "<style>@media (prefers-color-scheme:dark) and (max-width:300px){.footer{background:#111}}</style>"
                    + darkDesign(".map{background:#111}", "\(whitePage)\(route)\(footer)")),
            Page(
                "light words for a dark page",
                darkDesign(".footer{background:#111} p{color:#eee}", "\(whitePage)\(route)\(footer)")),
            Page(
                "dark page",
                darkDesign("body{background:#142138;color:#fff}", "\(whitePage)\(route)\(footer)")),
            Page(
                "dark page from a class",
                darkDesign(
                    ".mail{background:#142138}", "<body class='mail' bgcolor='white' text='black'>\(route)\(footer)")),
        ], [false, true])
    func aDarkDesignKeepsWordsLegible(page: Page, dark: Bool) async throws {
        try await expectLegibleWords(in: page, dark: dark)
    }

    @Test(
        arguments: [
            Page(
                "attribute selector for links",
                "<style>[href]{color:#fc0}</style><body bgcolor='#000000'>Directions "
                    + "<a href='https://example.org'>Map</a></body>"),
            Page(
                "white page behind a filtered picture",
                "<body text='white' style='background:rgb(255,255,255);"
                    + "background:#000 url(https://example.org/night.png)'>Directions</body>"),
            Page(
                "black card from a stylesheet",
                "<style>.card{background:black}</style><body text='white'><div class='card'>Directions</div></body>"),
            Page(
                "green card selected by ID",
                "<style>#postcard{background:#004d45}</style><body text='white'>"
                    + "<div id='postcard'>\(route)</div></body>"),
            Page(
                "dark footer with a separate link color",
                darkDesign(
                    ".footer{background:#111;color:white} a{color:#9cf}",
                    "\(whitePage)<div style='background:white'>Directions</div>"
                        + "<div class='footer'>North Pier <a href='https://example.org'>Map</a></div></body>")),
            Page(
                "inline background over a dark footer",
                darkDesign(
                    ".footer{background:#111}",
                    "<body bgcolor='white' style='color:black'><div class='footer' style='background:white'>"
                        + "Directions</div></body>")),
        ], [false, true])
    func theReaderJudgesWhatWebKitPaints(page: Page, dark: Bool) async throws {
        try await expectLegibleWords(in: page, dark: dark)
    }

    @Test(arguments: [
        ("<body bgcolor='#333333'>Intro<table bgcolor='#ffffff'><tr><td>Map</td></tr></table></body>", white, black),
        (
            "<style>.card{background:#004d45}</style><body text='#eee'>Intro<table class='card'><tr><td>Map</table>",
            black, "rgb(238, 238, 238)"
        ),
        (
            "<body bgcolor='#ffffff' text='#888888'>Intro<table><tr><td>Map</td></tr></table></body>",
            "rgb(136, 136, 136)", "rgb(136, 136, 136)"
        ),
        (
            "<body bgcolor='#20354a' text='white'>Intro<table bgcolor='navy'><tr><td><font color='#0000ee'>Map</font>"
                + "</td></tr></table></body>", white, white
        ),
    ])
    func onlyWordsThatWouldVanishChangeColor(markup: String, intro: String, card: String) async throws {
        let app = try await BodyWindow(cached: markup, dark: false)
        defer { app.close() }
        #expect(try await app.style("delight-message", "color") == intro)
        #expect(try await app.style("td", "color") == card)
    }

    private nonisolated static func layered(_ gradient: String, times: Int, _ words: String) -> String {
        String(repeating: "<div style='background:linear-gradient(\(gradient))'>", count: times) + words
            + String(repeating: "</div>", count: times)
    }

    private nonisolated static let veil = (1...8).map { "rgba(0,\($0 * 8),\($0 * 6),.3)" }.joined(separator: ",")

    @Test(
        arguments: [
            Page(
                "gradient page",
                "<body text='white' style='background:linear-gradient(#004d45,#20354a)'>\(route)</body>"),
            Page("light gradient", "<body bgcolor='#000'>\(layered("#fff,#eee", times: 1, "Directions"))</body>"),
            Page(
                "dark gradients in one box",
                "<body bgcolor='#fff'>"
                    + "<div style='background:linear-gradient(rgba(255,255,255,.1),rgba(255,255,255,.2)),"
                    + "linear-gradient(#000,#111)'>Directions</div></body>"),
            Page("many layers", "<body bgcolor='#fff' text='#000'>\(layered(veil, times: 24, "Directions"))</body>"),
        ], [false, true])
    func gradientsAreJudgedByEverythingTheyShow(page: Page, dark: Bool) async throws {
        try await expectLegibleWords(in: page, dark: dark)
    }

    @Test(arguments: [
        ("<p style='color:#222'>Directions</p><table bgcolor='#20354a'><tr><td>Map</td></tr></table>", "0 canvases"),
        ("<body bgcolor='#20354a'>Directions</body>", "1 canvases"),
    ])
    func onlyMailWithPageColorsNeedsACanvas(markup: String, canvases: String) async throws {
        let app = try await BodyWindow(cached: markup, dark: false)
        defer { app.close() }
        let made = try await app.evaluate(
            """
            (() => {
              const create = document.createElement;
              let count = 0;
              document.createElement = name => {
                if (name === 'canvas') count += 1;
                return create.call(document, name);
              };
              \(PageColors.script)
              delete document.createElement;
              return `${count} canvases`;
            })()
            """)
        #expect(made == canvases)
    }

    @Test func aNarrowerWindowIsJudgedAgain() async throws {
        let app = try await BodyWindow(
            cached: "<style>@media (max-width:400px){.card{background:#111}}</style>"
                + "\(Self.whitePage)<p class='card'>Directions</p></body>", dark: false)
        defer { app.close() }
        #expect(try await app.style("p", "color") == Self.black)
        app.resize(to: 380)
        try await app.wait { try await app.style("p", "color") == Self.white }
        app.resize(to: 640)
        try await app.wait { try await app.style("p", "color") == Self.black }
    }

    private func expectLegibleWords(in page: Page, dark: Bool) async throws {
        let app = try await BodyWindow(cached: page.markup, dark: dark)
        defer { app.close() }
        let lines = try await app.lines()
        try #require(!lines.isEmpty)
        var contrasts: [Double] = []
        for _ in 0..<40 where contrasts.isEmpty || contrasts.contains(where: { $0 < 4.5 }) {
            try await Task.sleep(for: .milliseconds(25))
            let image = try app.image()
            contrasts = lines.map(image.textContrast)
        }
        #expect(contrasts.allSatisfy { $0 >= 4.5 })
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

    convenience init(importing markup: String, dark: Bool = false) async throws {
        let raw = """
            From: Walks <walks@example.org>
            Subject: Directions
            Content-Type: text/html; charset=utf-8

            \(markup)
            """
        let message = RemoteMessage(id: "directions", raw: Data(raw.utf8), unread: false)
        try await self.init(#require(WireMail.threads([message], account: "reader@example.org").first), dark: dark)
    }

    convenience init(cached markup: String, dark: Bool) async throws {
        let message = MailMessage(
            id: 1, sender: "Walks", address: "walks@example.org", timestamp: "", body: .html(markup),
            bodyText: "Directions")
        try await self.init(
            MailThread(id: 1, subject: "Directions", preview: "", unread: false, latest: message), dark: dark)
    }

    private init(_ thread: MailThread, dark: Bool) async throws {
        _ = NSApplication.shared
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

    func lines() async throws -> [CGRect] {
        let boxes = try await evaluate(
            """
            (() => {
              const words = document.createTreeWalker(document.querySelector('delight-html'), NodeFilter.SHOW_TEXT);
              const boxes = [];
              while (words.nextNode()) {
                if (words.currentNode.parentElement.closest('style') || !words.currentNode.data.trim()) continue;
                const range = new Range();
                range.selectNodeContents(words.currentNode);
                const {x, y, width, height} = range.getBoundingClientRect();
                boxes.push([x, y, width, height].join());
              }
              return boxes.join(';');
            })()
            """)
        return boxes.split(separator: ";").compactMap { box in
            let sides = box.split(separator: ",").compactMap { Double($0) }
            guard sides.count == 4 else { return nil }
            return host.convert(CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]), from: web)
        }
    }
}
