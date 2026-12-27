import Foundation
import Testing

@testable import MailCore

struct ReaderHTMLTests {
    @Test func repairsTableAndPreservesContentAndPresentation() throws {
        let source = """
            <!doctype html><html lang="ar"><head><title>Never index</title><meta charset="iso-8859-1"></head>
            <body dir="rtl" bgcolor="#fefefe"><h2>Résumé&nbsp;&amp; فصل</h2>
            <table width="100%" cellpadding="14" cellspacing="0" align="center"><tr>
            <th scope="row" valign="top">Item<td colspan="2">One<b>Two</b><br>Three</table>
            <p hidden>Hidden</p><p style="display: none">Preheader</p>
            <blockquote><ol start="3"><li>Four</li></ol></blockquote></body></html>
            """
        let result = try #require(ReaderHTML.prepare(source))
        #expect(result.text == "Résumé & فصل Item OneTwo Three Four")
        for token in [
            "lang=\"ar\"", "dir=\"rtl\"", "bgcolor=\"#fefefe\"", "<h2>", "width=\"100%\"", "cellpadding=\"14\"",
            "cellspacing=\"0\"", "align=\"center\"", "scope=\"row\"", "valign=\"top\"", "</th><td colspan=\"2\">",
            "<blockquote><ol start=\"3\">", "&amp;",
        ] {
            #expect(result.markup.contains(token))
        }
        #expect(ReaderHTML.prepare(result.markup, forDisplay: true)?.text == result.text)
    }

    @Test func imagesAreDecodedOnceAndRewrittenByFirstUse() throws {
        let source = """
            <img src="cid:logo%2540mail" alt="Local &amp; Co">
            <img src="https://images.example/logo?a=1&amp;b=2" srcset="https://private.example/">
            <img src="cid:logo%2540mail"><img src="data:image/png;base64,YWJj">
            <img alt="Fallback" src="http://private.example/"><img src="data:image/svg+xml;base64,YWJj">
            <img src="https://127.0.0.1/"><img src="https://private.example:8080/icon">
            <img src="file:///private"><img src="cid:"><img src="data:image/png;base64,??">
            <img data-image="42" src="delight-image://asset/1"><img src="//private.example/">
            """
        let cached = try #require(ReaderHTML.prepare(source))
        let display = try #require(ReaderHTML.prepare(cached.markup, forDisplay: true))
        #expect(
            cached.images == ["cid:logo%2540mail", "https://images.example/logo?a=1&b=2", "data:image/png;base64,YWJj"])
        #expect(display.images == cached.images)
        #expect(cached.markup.contains("src=\"https://images.example/logo?a=1&amp;b=2\""))
        #expect(!cached.markup.contains("private"))
        #expect(display.text == "Local & Co Fallback")
        #expect(display.markup.components(separatedBy: "data-image=\"0\"").count == 3)
        #expect(display.markup.contains("data-image=\"1\""))
        #expect(display.markup.contains("data-image=\"2\""))
        #expect(display.markup.components(separatedBy: "data-image=").count == 5)
        for token in ["cid:", "https:", "data:", "srcset", "src=", "YWJj", "delight-image:"] {
            #expect(!display.markup.contains(token))
        }
    }

    @Test func onlyInertTextAndDeliberateLinksSurvive() throws {
        let source = """
            <base href="https://bad.example/"><meta http-equiv="refresh" content="0; https://bad.example">
            <script>alert(1)</script><link rel="preconnect" href="https://bad.example">
            <iframe srcdoc="evil">Frame</iframe><object>Object</object><svg><text>SVG</text></svg>
            <form><input autofocus><button>Read</button></form>
            <a href="javascript&#58;alert(1)" tabindex="1">Here</a>
            <a href="https://good.example/?a=1&amp;b=2" ping="https://bad.example" download target="_blank">Web</a>
            <a href="#part">Jump</a> <a name="part"></a><a href="mailto:me@example.org?subject=Hi">Mail</a>
            <p onclick="bad()" contenteditable draggable="true" style="position:fixed" title="A&quot;&gt;&lt;img&gt;">
            &lt;script&gt; &amp; &lt;́img&gt;</p>
            """
        let result = try #require(ReaderHTML.prepare(source, forDisplay: true))
        #expect(result.text == "Read Here Web Jump Mail <script> & <́img>")
        for token in [
            "bad", "alert", "target", "download", "ping=", "tabindex", "autofocus", "onclick", "contenteditable",
            "<form", "<button", "<input", "<object", "<iframe", "<svg", "<script", "<img", "<base", "<meta",
        ] {
            #expect(!result.markup.contains(token))
        }
        #expect(result.markup.contains("title=\"A&quot;&gt;&lt;img&gt;\""))
        #expect(result.markup.contains("href=\"https://good.example/?a=1&amp;b=2\""))
        #expect(result.markup.contains("href=\"#part\""))
        #expect(result.markup.contains("id=\"part\""))
        #expect(result.markup.contains("href=\"mailto:me@example.org?subject=Hi\""))
    }

    @Test func embeddedStylesAreScopedAndResourceFree() throws {
        let source = #"""
            <style>
              @import 'https://bad.example/sheet';
              html, body, .note { color:#333; background-image:url(https://bad.example/image) }
              @font-face { font-family:bad; src:url(https://bad.example/font) }
              /* Narrow viewports */
              @media only screen and (max-width:480px) {
                .stack, table .column { width:100%!important;display:block!important;position:fixed }
              }
              * { cursor:pointer; animation:spin 1s; z-index:99; padding:1e9px; margin:-100px; height:900000px }
              .evil {color: red; background: -webkit-image-set("bad" 1x); font-family:"</STYLE><script>evil</script>
            </style><div class="note" style="padding: 10px 12px; background:u\72l(bad); width:expression(bad);
            height:100vh; color:rgb(12, 45, 67); background-image:u/**/rl(bad); transform:scale(200)">Safe</div>
            """#
        let result = try #require(ReaderHTML.prepare(source))
        let display = try #require(ReaderHTML.prepare(result.markup, forDisplay: true))
        #expect(display.text == "Safe")
        for token in [
            "[data-reader-body] .note", "color:#333", "@media only screen and (max-width:480px)",
            "[data-reader-body] .stack", "width:100% !important", "display:block !important", "padding:10px 12px",
            "color:rgb(12, 45, 67)",
        ] {
            #expect(display.markup.contains(token))
        }
        for token in [
            "@import", "bad", "url(", "font-face", "fixed", "cursor", "animation", "index", "transform", "expression",
            "900000", "100vh", "-100px", "1e9", "<script", "</STYLE",
        ] {
            #expect(!display.markup.contains(token))
        }
    }

    @Test func newsletterUsesTheSameFilter() throws {
        let result = try #require(ReaderHTML.prepare(SampleMail.newsletter + "<script>Bad</script>", forDisplay: true))
        for token in ["radial-gradient(", "linear-gradient(", "font:normal 2.6em/1.05 Georgia,serif", "border-block:"] {
            #expect(result.markup.contains(token))
            #expect(!result.text.contains(token))
        }
        #expect(result.text.contains("A city before sunrise"))
        #expect(!result.markup.contains("Bad"))
    }

    @Test func emptyAndExcessiveMarkupFallsBack() throws {
        for source in [
            "", "<br>&nbsp;&#8203;", "<script>secret</script>", "<style>body{color:red}</style>", "<p hidden>Hi</p>",
            "<img src='cid:pixel' style='display:none'>", "&#8203; &#8203;", "<img src='file:///bad'>", "abc\u{0}xyz",
            String(repeating: "a", count: 2_000_001),
            String(repeating: "<div>", count: 100) + "Deep", "Flat" + String(repeating: "<br>", count: 25_000),
        ] {
            #expect(ReaderHTML.prepare(source) == nil)
        }
        #expect(ReaderHTML.prepare("<img alt='Picture'>")?.text == "Picture")
        #expect(ReaderHTML.prepare("<img src='cid:picture'>")?.images == ["cid:picture"])
        let many = (0...100).map { "<img src='cid:\($0)'>" }.joined() + "<p>Receipt</p>"
        let result = try #require(ReaderHTML.prepare(many))
        #expect(result.images.count == 64)
        #expect(result.text == "Receipt")
    }

    @Test func oversizedStylesNeverDiscardTheBody() throws {
        let receipt = #"<p style="padding:10px"><a href=" https://example.org/ ">Receipt</a></p>"#
        for css in [
            String(repeating: ".n{color:red}", count: 514),
            String(repeating: "@list l1:level1{color:red}", count: 550) + "p{font-weight:bold}",
            String(repeating: " ", count: 256_001),
        ] {
            let html = try #require(ReaderHTML.prepare("<style>" + css + "</style>" + receipt))
            #expect(html.text == "Receipt")
            #expect(html.markup.contains(#"href="https://example.org/""#))
            #expect(ReaderHTML.prepare(html.markup, forDisplay: true)?.text == html.text)
        }
    }

    @Test func clippedPreheadersStayOutOfSearchAndUnstyledMailCanFollowAppearance() throws {
        let notice = """
            <div style="max-height:0px;overflow:hidden;">Hidden preheader</div>
            <p style="margin:0">Shown</p>
            """
        let prepared = try #require(ReaderHTML.prepare(notice))
        #expect(prepared.text == "Shown")
        #expect(!prepared.hasAuthorColors)
        for template in [
            "<font color='red'>Content</font>", "<style>p{color:#123}</style><p>Content</p>",
            "<table bgcolor='#eee'><tr><td>Content</td></tr></table>", "<p style='background:white'>Content</p>",
        ] {
            #expect(ReaderHTML.prepare(template)?.hasAuthorColors == true)
        }
    }

    @Test func reportsImagesNobodyIsMeantToSee() throws {
        let image = "https://images.example.org"
        let html = try #require(
            ReaderHTML.prepare(
                """
                <img src="\(image)/attributes" width="1" height="1"><img src="\(image)/style" style="width:1px">
                <div style="display:none"><img src="\(image)/hidden"></div>
                <img src="\(image)/both" width="1"><img src="\(image)/both" width="600">
                <img src="\(image)/percent" width="100%"><img src="\(image)/plain">
                <img src="\(image)/zero" width="0%">
                <img src="\(image)/important" style="width:1px !important;height:1px !important">
                <img src="\(image)/relative" style="width:2em">
                <img src="\(image)/pixels" width="1px" height=" 1.5PX "><img src="\(image)/wide" width="640px">
                <img src="\(image)/short" height="1px">
                """))
        #expect(
            html.images.map { String($0.dropFirst(image.count + 1)) }
                == [
                    "attributes", "style", "hidden", "both", "percent", "plain", "zero", "important",
                    "relative", "pixels", "wide", "short",
                ])
        #expect(html.invisibleImages == [0, 1, 2, 6, 7, 9, 11])
        #expect(html.markup.contains("width=\"640\""))
        #expect(ReaderHTML.prepare(html.markup, forDisplay: true)?.invisibleImages == [0, 1, 2, 6, 7, 9, 11])
    }

    @Test func destinationsAcceptOnlyDeliberateWebAndMailActions() {
        for value in [
            "https://example.test", "http://[::1]:8080/path#anchor", "HTTPS://example.test/日本?x=1&y=2",
            "mailto:a+tag@example.test,b@example.test?subject=Hi%20there&body=Hello", "mailto:hello@example.test",
        ] {
            #expect(ReaderLink.destination(value) != nil)
        }
        for value in [
            "file:///tmp/file", "//example.test", "#here", "data:image/png;base64,YQ==", "javascript:alert(1)",
            "https:///path", "https://user:password@example.test/", "https://@example.test", "https://example.test:0",
            "https://example.test:9999999999999999999999/", "https://[bad]", "http://bad%2ftest/",
            "https://example.test/%0D%0a", "https://example.test/a\nb", "https://example.test\\@other.test",
            "mailto:", "mailto:a@bad", "mailto:bad@@example.org", "mailto:a@example.org?bcc=secret@example.org",
            "mailto:a@example.org?subject=Hi%0aBcc:secret@example.org", "mailto:a@example.org?body=a&Body=b",
            "mailto:a@example.org?attach=file:///tmp", "mailto://example.org", "mailto:a@example.org#other",
        ] {
            #expect(ReaderLink.destination(value) == nil)
        }
    }
}
