import Foundation
import Testing

@testable import MailCore

struct MIMETests {
    private struct FixtureClient: MailProviderClient {
        let message: RemoteMessage
        func inbox(limit _: Int) -> [RemoteMessage] { [message] }
        func submit(_: OutgoingMail) throws { throw ProviderError.refused }
    }

    private let account = "reader@example.com"
    private let logo = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="

    private func multipart(_ type: String, _ parts: [String], boundary: String = "group", start: String = "") -> String
    {
        let parameter = start.isEmpty ? "" : "; start=\"<\(start)>\""
        let content = parts.map { "--\(boundary)\n" + $0 + "\n" }.joined()
        return "Content-Type: multipart/\(type); boundary=\"\(boundary)\"\(parameter)\n\n\(content)--\(boundary)--"
    }

    private func html(_ markup: String) -> String { "Content-Type: text/html\n\n" + markup }

    private func image(_ name: String, encoded: String, disposition: String = "attachment") -> String {
        """
        Content-Type: image/png
        Content-ID: <\(name)>
        Content-Disposition: \(disposition); filename="badge.png"
        Content-Transfer-Encoding: base64

        \(encoded)
        """
    }

    private func remote(_ raw: String, id: String = "example") -> RemoteMessage {
        RemoteMessage(id: id, raw: Data(raw.replacingOccurrences(of: "\n", with: "\r\n").utf8), unread: true)
    }

    private func notification() -> RemoteMessage {
        let markup = """
            <head><style>.saffron { color: #884411; }</style></head>
            <table cellpadding="18"><tr><td class="saffron">
            <img src="cid:badge%40example.com" alt="Workshop">
            <p>Paint &amp; paper</p><p>Reservation confirmed</p>
            <img src="cid:badge%40example.com">
            <img src="https://tracker.example.com/pixel">
            </td></tr></table>
            <footer><a href="https://example.com/secret-token">View receipt</a></footer>
            """
        let related = multipart(
            "related",
            [
                image("badge@example.com", encoded: logo),
                "Content-ID: <notice>\n" + html(markup),
                image("unused", encoded: "AQID"),
            ], boundary: "assets", start: "notice")
        let plain = "Content-Type: text/plain\n\n\n\n     Teletype only\n\n\n"
        return remote("Subject: Registration\n" + multipart("alternative", [plain, related]))
    }

    @Test func notificationSurvivesAccountCacheWithoutDuplicatingResources() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let identity = MailIdentity(provider: .gmail, address: account)
        let client = FixtureClient(message: notification())
        let store = ConnectedStore(identity: identity, client: client, folder: folder)
        let refreshed = try await store.refresh(keeping: [])
        let thread = try #require(refreshed?.inbox.selected)
        guard case .html(let markup) = thread.latest.body else {
            Issue.record("Expected the related HTML alternative")
            return
        }
        #expect(markup.contains("cellpadding=\"18\""))
        #expect(markup.contains("https://tracker.example.com/pixel"))
        #expect(markup.contains("https://example.com/secret-token"))
        let data = try #require(Data(base64Encoded: logo))
        #expect(thread.latest.inlineImages == ["cid:badge%40example.com": data])
        #expect(thread.preview == "Workshop Paint & paper Reservation confirmed View receipt")
        #expect(thread.latest.bodyText == thread.preview)
        let reopened = ConnectedStore(identity: identity, client: client, folder: folder)
        let cached = try await reopened.cached()
        #expect(cached == [thread])
        let bytes = try Data(contentsOf: folder.appending(path: "inbox.json"))
        let snapshot = try #require(String(data: bytes, encoding: .utf8))
        #expect(snapshot.components(separatedBy: logo).count == 2)
        try FileManager.default.removeItem(at: folder)
        let catalog = MailCatalog(cached)
        #expect(catalog.matching("paint reservation receipt", in: .work) == cached)
        for query in ["saffron", "884411", "cellpadding", "secret-token", "tracker", "badge", "Teletype", "iVBORw0KG"] {
            #expect(catalog.matching(query, in: .work).isEmpty)
            #expect(!MailQuery(query, in: .work).matches(thread))
        }
    }

    @Test func oldSnapshotIgnoresStalePreviewAndSearchesVisibleText() throws {
        let markup = """
            <style>.private-class { color: #444; }</style><p>Before</p><p>after &amp; beyond</p>
            <img src="data:image/png;base64,\(logo)"><img src="https://tracker.example.com/pixel">
            """
        let message = MailMessage(
            id: 1, sender: "Workshop", address: account, timestamp: "", body: .html(markup), remoteID: "old")
        let legacy: [String: Any] = [
            "id": 1, "subject": "Notice", "unread": false, "preview": "private-class tracker",
            "messages": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(message))],
            "latest": try JSONSerialization.jsonObject(with: JSONEncoder().encode(message)),
        ]
        let thread = try JSONDecoder().decode(MailThread.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(thread.latest.inlineImages == nil)
        #expect(thread.preview == "Before after & beyond")
        #expect(MailQuery("beyond", in: .work).matches(thread))
        for term in ["style", "tracker", "private-class", "iVBORw0KG", "amp;"] {
            #expect(!MailQuery(term, in: .work).matches(thread))
        }
    }

    @Test func alternativeSkipsUnusablePartsAndPreservesPlainSpacing() throws {
        let body = "One\n\n\n   Two  \n"
        let original = "Content-Type: text/plain\n\n" + body
        let broken = [
            html("<style>p { color: red }</style><script>text()</script>"),
            html("<img src='cid:unresolved'>"), html("<p>&nbsp;</p>"), html("<p>\u{0}</p>"),
            "Content-Type: text/plain\n\n  \t\n",
            "Content-Type: text/html\nContent-Transfer-Encoding: base64\n\n%%%!",
            "Content-Type: text/html\nContent-Transfer-Encoding: base64\n\nQQ======",
            "Content-Type: text/html\nContent-Transfer-Encoding: quoted-printable\n\nBad=xx",
            "Content-Type: text/html; charset=unknown-invalid\n\n<p>unreadable</p>",
            "Content-Type: text/html; charset=utf-8\nContent-Transfer-Encoding: base64\n\n/w==",
            "Content-Disposition: attachment\n" + html("<p>Other</p>"),
            multipart("related", [html("Other")], boundary: "lost", start: "absent"),
            multipart("related", [image("logo", encoded: logo), html("Not the root")], boundary: "wrong"),
            html(String(repeating: "x", count: 2_000_001)),
        ]
        for candidate in broken {
            let raw = remote(multipart("alternative", [original, candidate]))
            #expect(try MessageContent.decode(raw.raw) == .plain(body))
        }
        let truncated = multipart("alternative", [original, html("<p>Partial")]).dropLast("--group--".count)
        #expect(try MessageContent.decode(remote(String(truncated)).raw) == .plain(body))
        for content in ["<img alt='Proof'>", "<img src='https://example.com/proof.png'>"] {
            let raw = remote(multipart("alternative", [original, html(content)]))
            guard case .html = try MessageContent.decode(raw.raw) else {
                Issue.record("Expected the image alternative")
                return
            }
        }
    }

    @Test func mixedSkipsAttachedSubtreesAndSignedReadsOnlyTheFirstPart() throws {
        let attached =
            "Content-Disposition: ATTACHMENT\n" + multipart("alternative", [html("Other")], boundary: "files")
        let signature = "Content-Type: text/plain\n\nNot a body"
        let signed = multipart(
            "signed", ["Content-Type: application/octet-stream\n\nOpaque", signature], boundary: "sig")
        let raw = multipart("mixed", [attached, signed, "Content-Type: text/plain\n\nSelected", html("Later")])
        #expect(try MessageContent.decode(remote(raw).raw) == .plain("Selected"))
        #expect(throws: MailStoreError.malformed) { try MessageContent.decode(remote(signed).raw) }
    }

    @Test func mislabeledTextRecoversUTF8AndWindowsPunctuation() throws {
        for charset in ["us-ascii", "x-unknown"] {
            let raw = remote("Content-Type: text/html; charset=\(charset)\n\n<p>Café 🌉</p>")
            #expect(WireMail.threads([raw], account: account).first?.preview == "Café 🌉")
        }
        for parameter in ["", "; charset=utf-8", "; charset=x-unknown"] {
            let bytes = remote("Content-Type: text/plain\(parameter)\n\nIt").raw + Data([0x92]) + Data("s ready".utf8)
            #expect(try MessageContent.decode(bytes) == .plain("It’s ready"))
        }
        let oversized =
            remote("Content-Type: text/plain; charset=utf-8\n\n").raw + Data(repeating: 0x92, count: 700_000)
        #expect(throws: MailStoreError.malformed) { try MessageContent.decode(oversized) }
    }

    @Test func quotedTextRecoversLiteralEqualsAndPaddedSoftBreaksOnlyAsFallback() throws {
        let header = "Content-Type: text/html\nContent-Transfer-Encoding: quoted-printable\n\n"
        let body = header + "<a href=\"https://example.com/?id=workshop\">Caf=C3=A9 re= \t\nceipt</a>"
        let message = try #require(WireMail.threads([remote(body)], account: account).first?.latest)
        #expect(message.bodyText == "Café receipt")
        guard case .html(let markup) = message.body else {
            Issue.record("Expected a recovered link")
            return
        }
        #expect(markup.contains("href=\"https://example.com/?id=workshop\""))
        let clean = "Content-Type: text/plain\n\nClean"
        let damaged = [
            header + "Find ?id=workshop", header + "Hello= \nthere",
            "Content-Type: text/plain; charset=us-ascii\n\nCafé",
            multipart("related", [body], boundary: "receipt"),
        ]
        for part in damaged {
            let content = multipart("alternative", [clean, part])
            #expect(try MessageContent.decode(remote(content).raw) == .plain("Clean"))
        }
        let alternatives = multipart("alternative", [damaged[0], body])
        #expect(try MessageContent.decode(remote(alternatives).raw) == message.body)
    }

    @Test func textRecoveryDoesNotRelaxEncodedWordsImagesOrBase64() throws {
        for word in ["=?UTF-8?Q?bad=xx?=", "=?UTF-8?Q?it=92s?=", "=?x-unknown?Q?text?=", "=?UTF-8?B?%%%!?="] {
            #expect(WireHeaders.decoded(word) == word)
        }
        for payload in ["%%%!", "SGVs!!bG8=", "QQ======", "QQ==YWJj"] {
            let raw = remote("Content-Type: text/plain\nContent-Transfer-Encoding: base64\n\n" + payload)
            #expect(throws: MailStoreError.malformed) { try MessageContent.decode(raw.raw) }
        }
        let header = "Content-Type: image/png\nContent-ID: <badge>\nContent-Transfer-Encoding: quoted-printable\n\n"
        for payload in ["a=xx", "a= \nb"] {
            let raw = multipart("related", [html("Receipt<img src='cid:badge'>"), header + payload])
            let message = try #require(WireMail.threads([remote(raw)], account: account).first?.latest)
            #expect(message.bodyText == "Receipt")
            #expect(message.inlineImages == nil)
        }
    }

    @Test func reportsReadOnlyTheExplanationAndUnknownMultipartsFollowMixedOrder() throws {
        let reason = "Content-Type: text/plain\n\nMailbox full"
        let report = multipart("report", [reason, "Content-Type: message/delivery-status\n\nStatus: 5.2.2"])
        #expect(try MessageContent.decode(remote(report).raw) == .plain("Mailbox full"))
        let attached = "Content-Disposition: attachment\n" + html("Original message")
        let unknown = multipart("x-provider", [attached, reason, html("Another section")])
        #expect(try MessageContent.decode(remote(unknown).raw) == .plain("Mailbox full"))
        for type in ["report", "digest", "encrypted"] {
            let raw = remote(multipart(type, [attached, html("Private copy")]))
            #expect(throws: MailStoreError.malformed) { try MessageContent.decode(raw.raw) }
        }
    }

    @Test func mixedResolvesOnlyUnambiguousInlineRasterSiblingsOnTheSelectedPath() throws {
        func inline(_ name: String) -> String { image(name, encoded: logo, disposition: "Inline") }
        let body = html(
            """
            Receipt<img src="cid:logo"><img src="cid:attached"><img src="cid:ambiguous">
            <img src="cid:other"><img src="cid:hidden"><img src="cid:vector">
            """)
        let rejected = multipart("mixed", [html("Unused"), inline("other")], boundary: "other")
        let chosen = multipart("alternative", [rejected, body], boundary: "choose")
        let subtree = "Content-Disposition: attachment\n" + multipart("mixed", [inline("hidden")], boundary: "hidden")
        let raw = multipart(
            "mixed",
            [
                subtree, chosen, inline("logo"), inline("unused"), image("attached", encoded: logo),
                inline("ambiguous"), image("ambiguous", encoded: logo),
                inline("vector").replacingOccurrences(of: "image/png", with: "image/svg+xml"),
            ])
        let message = try #require(WireMail.threads([remote(raw)], account: account).first?.latest)
        let data = try #require(Data(base64Encoded: logo))
        #expect(message.bodyText == "Receipt")
        #expect(message.inlineImages == ["cid:logo": data])
    }

    @Test func relatedImagesAreLocalToTheChosenPathAndDecodedOnce() throws {
        let markup = """
            <p>Receipt</p><img src="cid:inside"><img src="cid:outside"><img src="cid:other">
            <img src="cid:duplicate"><img src="cid:broken"><img src="cid:encoded%2540name">
            """
        let other = multipart("related", [html("Rejected"), image("other", encoded: logo)], boundary: "other")
        let group = multipart(
            "related",
            [
                html(markup), image("inside", encoded: "AQ=="), image("duplicate", encoded: "Ag=="),
                image("duplicate", encoded: "Aw=="), image("broken", encoded: "!!!"),
                image("encoded@name", encoded: "BA=="), image("encoded%40name", encoded: "BQ=="),
            ], boundary: "inner")
        let alternative = multipart("alternative", [other, group], boundary: "choose")
        let outer = multipart("related", [alternative, image("outside", encoded: "Bg==")])
        let separate = multipart("related", [html(markup), image("inside", encoded: "Bw==")])
        let threads = WireMail.threads([remote(outer), remote(separate, id: "second")], account: account)
        let first = try #require(threads.first?.latest)
        #expect(
            first.inlineImages == [
                "cid:inside": Data([1]), "cid:outside": Data([6]), "cid:encoded%2540name": Data([5]),
            ])
        #expect(threads.last?.latest.inlineImages == ["cid:inside": Data([7])])
    }

    @Test func byteBoundariesPreserveRawImagesAndDecodeEachCharsetSeparately() throws {
        let binary = Data([0, 255, 13, 10, 10, 0xA0, 13, 10])
        let head = """
            Content-Type: multipart/related; boundary="parts"

            --parts
            Content-Type: text/html; charset=windows-1252

            <img src="cid:picture"><p>Price:
            """
        let tail = """
            </p>
            --parts
            Content-Type: image/png
            Content-Transfer-Encoding: binary
            Content-ID: <picture>

            """
        let raw = remote(head).raw + Data([0x80]) + remote(tail + "\n").raw + binary + remote("\n--parts--").raw
        let message = RemoteMessage(id: "bytes", raw: raw, unread: false)
        let thread = try #require(WireMail.threads([message], account: account).first)
        #expect(thread.latest.inlineImages == ["cid:picture": binary])
        #expect(thread.preview == "Price:€")
        let quoted = "Content-Type: text/plain; charset=iso-8859-1\nContent-Transfer-Encoding: quoted-printable\n\n"
        let bytes = remote(quoted + "Caf=\n=E9 ").raw + Data([0xE9])
        #expect(try MessageContent.decode(bytes) == .plain("Café é"))
    }
    @Test func malformedAndAmbiguousRootsCannotPromoteAnotherPart() throws {
        let named = "Content-ID: <root>\n" + html("Wrong")
        let cases = [
            multipart("related", [named, named], boundary: "assets", start: "root"),
            multipart("related", ["malformed\n\nBad", html("Other")], boundary: "assets"),
            multipart("signed", ["malformed\n\nBad", html("Signature")], boundary: "signature"),
        ]
        for content in cases {
            let raw = multipart("alternative", ["Content-Type: text/plain\n\nBackup", content])
            #expect(try MessageContent.decode(remote(raw).raw) == .plain("Backup"))
        }
    }

    @Test func limitsRejectNestedCandidatesAndSkipOversizedResources() throws {
        let padding = "Content-Type: application/octet-stream\n\nIgnored"
        let children = Array(repeating: padding, count: 90)
        let nested = (1...3).reduce(html("Beyond the part budget")) { content, index in
            multipart("mixed", [content] + children, boundary: "parts\(index)")
        }
        let deep = (1...8).reduce(html("Too deep")) { content, index in
            multipart("mixed", [content], boundary: "depth\(index)")
        }
        let tooLong = "X-Note: " + String(repeating: "x", count: 65_536) + "\n" + html("Too many headers")
        for content in [nested, deep, tooLong] {
            let raw = multipart("alternative", ["Content-Type: text/plain\n\nBackup", content])
            #expect(try MessageContent.decode(remote(raw).raw) == .plain("Backup"))
        }
        let body = html("<p>Receipt</p><img src='cid:large'><img src='cid:tiny'>")
        let oversized = "Content-Type: image/png\nContent-ID: <large>\n\n" + String(repeating: "x", count: 3_000_001)
        let raw = multipart("related", [body, oversized, image("tiny", encoded: "AQ==")])
        let thread = try #require(WireMail.threads([remote(raw)], account: account).first)
        #expect(thread.preview == "Receipt")
        #expect(thread.latest.inlineImages == ["cid:tiny": Data([1])])
    }
}
