import Testing

@testable import MailCore

struct ReaderDarkModeTests {
    private let card = ##"<table class="card" bgcolor="#ffffff"><tr><td>Receipt</td></tr></table>"##

    private func reopened(_ css: String, body: String? = nil) throws -> ReaderHTML {
        let imported = try #require(ReaderHTML.prepare("<style>\(css)</style>\(body ?? card)"))
        let display = try #require(ReaderHTML.prepare(imported.markup, forDisplay: true))
        #expect(display.hasDarkDesign == imported.hasDarkDesign)
        return display
    }

    @Test(arguments: [
        "@media (prefers-color-scheme: dark) { .card { background:#111 !important } }",
        "@media(prefers-color-scheme:dark){.card{background-color:#111!important}}",
        "@media ( prefers-color-scheme : DARK ) { .card { background:#111 } }",
        "@media screen and (prefers-color-scheme: dark) { .card { background:#111 } }",
        "@media only screen and (prefers-color-scheme: dark) { .card { background:#111 } }",
        "@media all and (prefers-color-scheme: dark) { .card { background:#111 } }",
        ".card { @media (prefers-color-scheme:dark) { color:#fff !important; background:#111 } }",
        "@media (prefers-color-scheme: dark) { td[bgcolor=\"#000000\"], a:not([class]), :root { background:#111 } }",
        "@media (prefers-color-scheme: dark) { [data-ogsc] a, a:hover { color:#fff } .card { background:#111 } }",
        ".card { color:#222 } @media (prefers-color-scheme: light) { .card { color:#333 } }"
            + "@media (prefers-color-scheme: dark) { .card { background:#111 } }",
    ])
    func senderDarkColorsSurviveImport(_ css: String) throws {
        let html = try reopened(css)
        #expect(html.hasDarkDesign)
        #expect(html.followsAppearance)
        #expect(html.markup.lowercased().contains("prefers-color-scheme"))
        #expect(html.text == "Receipt")
    }

    @Test(arguments: [
        "@media (prefers-color-scheme: dark) { .card { color:var(--ink) } .note { background:#111 } }",
        "@media (prefers-color-scheme: dark) { .card { background:url(https://bad.example/a) #111; color:#fff } }",
        "@media (prefers-color-scheme: dark) { [style*=\"background:#fff\"] { background:#111 } .card { color:#fff } }",
        "@media (prefers-color-scheme: dark) { .card { color:#fff } }"
            + "@media not (prefers-color-scheme: dark) { .a { color:#000 } }",
        "@media (prefers-color-scheme: dark) { .a { color:#fff } }"
            + ".card { @media (width>=40rem) { @media (prefers-color-scheme:dark) { background:#111 } } }",
        "@media (prefers-color-scheme: dark) { .a { color:#fff }"
            + "@supports (display:grid) { .card { background:#111 } } }",
        "@media (prefers-color-scheme: dark) { td { color:#fff }"
            + ".card { background-image:linear-gradient(var(--a),#111) } }",
        "@media screen and(prefers-color-scheme: dark) { .card { color:#fff } }",
        "/* @media (prefers-color-scheme: dark) { .card { color:#fff } } */",
        ":root { color-scheme: light dark }",
    ])
    func partialDarkDesignsKeepTheLightOne(_ css: String) throws {
        let html = try reopened(css)
        #expect(!html.hasDarkDesign)
        #expect(!html.followsAppearance)
        #expect(!html.markup.contains("prefers-color-scheme"))
    }

    @Test func aStylesheetOverBudgetLeavesNoDarkRulesBehind() throws {
        let dark = "@media (prefers-color-scheme: dark) { .card { color:#fff } }</style><style>"
        let html = try reopened(dark + String(repeating: ".n{color:red}", count: 514))
        #expect(!html.followsAppearance)
        #expect(!html.markup.contains("prefers-color-scheme"))
    }

    @Test func colorsForNarrowWindowsAndImageSwapsAloneDontMakeADarkDesign() throws {
        for css in [
            "@media (prefers-color-scheme: dark) and (max-width: 600px) { .card { color:#fff } }",
            "@media (prefers-color-scheme: dark) { .logo { display:none !important } }",
        ] {
            let html = try reopened(css)
            #expect(html.markup.contains("prefers-color-scheme"))
            #expect(!html.followsAppearance)
        }
    }

    @Test func nestedQueriesDontLeakTheirColorsIntoTheLightDesign() throws {
        let html = try reopened(
            ".card { color:#222; @media (prefers-color-scheme:dark) { color:#fff; background:#111; padding:4px } }")
        #expect(html.markup.contains("[data-reader-body] .card{color:#222}@media (prefers-color-scheme:dark){"))
        #expect(html.markup.contains("{[data-reader-body] .card{color:#fff;background:#111;padding:4px}}"))
    }

    @Test func darkTextAloneOnlySuitsMailWithoutItsOwnLightColors() throws {
        let link = "@media (prefers-color-scheme: dark) { a { color:#9cf !important } }"
        let body = "Hello <a href='https://example.org'>Link</a>"
        #expect(try reopened(link, body: body).followsAppearance)
        for colors in ["background:white", "color:black"] {
            #expect(try !reopened(link, body: "<div style='\(colors)'>\(body)</div>").followsAppearance)
        }
        #expect(try !reopened("p { color:#222 } \(link)", body: body).followsAppearance)
    }

    @Test func documentRulesReachTheSendersDocument() throws {
        let source = ##"""
            <html style="color:#000"><head>
            <style>html, :root body.mail, BODY > table, .body { color:#fff }</style></head>
            <body class="mail" style="background:#fff">Receipt</body></html>
            """##
        let imported = try #require(ReaderHTML.prepare(source))
        let html = try #require(ReaderHTML.prepare(imported.markup, forDisplay: true))
        for token in [
            ##"<delight-html style="color:#000">"##,
            ##"<delight-message class="mail" style="background:#fff">Receipt"##,
            "[data-reader-body] delight-html,",
            "[data-reader-body] :is(delight-html,[data-root]) delight-message.mail,",
            "[data-reader-body] delight-message > table,[data-reader-body] delight-message > delight-table > table,",
            "[data-reader-body] .body{",
        ] {
            #expect(html.markup.contains(token))
        }
    }

    private func trackers(rule: String, hidden: String, design: String = "body { background:#111 }") throws -> Set<Int>
    {
        let logo = "<img src='https://images.example.org/dark' alt='Studio' \(hidden)>"
        let css = "@media (prefers-color-scheme: dark) { \(rule) \(design) }"
        let body = "<p style='color:#222'>Hello</p>\(logo)"
        return ImagePolicy.trackers(in: try reopened(css, body: body))
    }

    @Test(arguments: [
        (".logo { display:block !important }", "class='logo wide' style='display:none'"),
        (
            ".logo { display:block !important } }"
                + "@media (prefers-color-scheme: light) { .logo { display:none !important } }"
                + "@media (prefers-color-scheme: dark) {",
            "class='logo' style='display:none'"
        ),
        ("*.logo { display:block !important }", "class='logo' style='display:none'"),
        ("img.logo.alt { display:inline !important }", "class='alt logo' style='display:none'"),
        (
            ".logo { display:block !important; visibility:visible !important }",
            "class='logo' style='display:none;visibility:hidden'"
        ),
    ])
    func imagesRevealedInDarkModeAreNotTrackers(rule: String, hidden: String) throws {
        #expect(try trackers(rule: rule, hidden: hidden).isEmpty)
        #expect(try trackers(rule: rule, hidden: hidden, design: "") == [0])
        #expect(try trackers(rule: rule, hidden: hidden + " width='1'") == [0])
    }

    @Test(arguments: [
        (".logo.alt { display:block !important }", "class='logo' style='display:none'"),
        ("div.logo { display:block !important }", "class='logo' style='display:none'"),
        (".night .logo { display:block !important }", "class='logo' style='display:none'"),
        (".logo { display:block }", "class='logo' style='display:none'"),
        (".logo { display:block !important }", "class='logo' style='display:none !important'"),
        (".logo { display:block !important }", "class='logo' style='display:none;visibility:hidden'"),
        (
            ".logo { display:block !important } } img.logo { display:none !important } @media (max-width:1px) {",
            "class='logo' style='display:none'"
        ),
        (
            ".logo { display:block !important } td #mark { display:none !important }",
            "id='mark' class='logo' style='display:none'"
        ),
        (".logo { background:#111 !important }", "class='logo' style='display:none'"),
    ])
    func imagesDarkModeCannotRevealStayTrackers(rule: String, hidden: String) throws {
        #expect(try trackers(rule: rule, hidden: hidden) == [0])
    }

    @Test func darkModeImagesStayOutOfSearch() throws {
        let body = """
            <img class="light" src="https://images.example.org/light" alt="Studio">
            <div class="dark" style="display:none;overflow:hidden;max-height:0px">
              <img src="https://images.example.org/dark" alt="Studio"></div>
            """
        let html = try reopened(
            """
            @media (prefers-color-scheme: dark) {
              .light { display:none !important } .dark { display:block !important; max-height:none !important }
              body { background:#111 }
            }
            """, body: body)
        #expect(html.text == "Studio")
        #expect(ImagePolicy.trackers(in: html).isEmpty)
    }
}
