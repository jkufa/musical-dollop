import Foundation
import Testing

@testable import MailCore

struct WireMailTests {
    private let account = "me@example.com"

    private func message(_ id: String, extra: String = "", body: String = "Text", thread: String? = nil)
        -> RemoteMessage
    {
        let raw =
            "From: =?UTF-8?Q?Zo=C3=AB_Bell?= <zoe@example.com>\r\n"
            + "To: Me <ME@example.com>, Sam <sam@example.com>\r\n"
            + "Cc: sam@example.com, \"Rivera, A.\" <ari@example.com>\r\n"
            + "Subject: =?ISO-8859-1?Q?Caf=E9?=\r\n =?UTF-8?B?IPCfjIk=?=\r\n"
            + "Message-ID: <\(id)@example.com>\r\n" + extra + "\r\n" + body
        return RemoteMessage(id: id, threadID: thread, raw: Data(raw.utf8), unread: id == "one")
    }

    @Test func senderRecipientsAndStableIdentityAcrossPartialRefresh() throws {
        let first = message("one", extra: "Date: Fri, 12 Jun 2026 13:00:03 -0400\r\n")
        let second = message(
            "two",
            extra:
                "Date: Fri, 12 Jun 2026 18:05:55 +0000\r\n"
                + "In-Reply-To: <one@example.com>\r\nReply-To: list@example.com\r\n"
        )
        let thread = try #require(WireMail.threads([first, second, first], account: account).first)
        #expect(thread.id == WireMail.threads([second], account: account).first?.id)
        #expect(thread.id == WireMail.threads([first], account: account).first?.id)
        #expect(thread.id != WireMail.threads([first], account: "other@example.com").first?.id)
        #expect(thread.messages.map(\.remoteID) == ["one", "two"])
        #expect(thread.latest.sender == "Zoë Bell")
        #expect(thread.latest.address == "zoe@example.com")
        #expect(thread.subject == "Café 🌉")
        #expect(thread.unread)
        #expect(!thread.latest.timestamp.isEmpty)
        let draft = Draft(space: .personal, replyingTo: thread, all: true)
        #expect(draft.recipient == "list@example.com")
        #expect(draft.copies == "sam@example.com, ari@example.com")
        #expect(try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(thread)) == thread)
    }

    @Test func nativeThreadIDsAndReceivedDatesOverrideUntrustedHeaders() throws {
        let raw = message("a").raw
        let first = RemoteMessage(id: "one", threadID: "100", raw: raw, unread: true, date: .distantPast)
        let last = RemoteMessage(id: "two", threadID: "100", raw: raw, unread: false, date: .distantFuture)
        let other = RemoteMessage(id: "three", threadID: "101", raw: raw, unread: false, date: .now)
        let threads = WireMail.threads([first, other, last], account: account)
        try #require(threads.count == 2)
        #expect(threads.first?.latest.remoteID == "two")
        #expect(threads.first?.latest.providerThreadID == "100")
        #expect(threads.first?.id == WireMail.threads([last], account: account).first?.id)
    }

    @Test func malformedInputStillHasIdentityAndCannotForgeARecipient() throws {
        let mail = RemoteMessage(id: "uid1", raw: Data([0, 255, 12]), unread: true)
        let thread = try #require(WireMail.threads([mail], account: account).first)
        #expect(thread.latest.replyAddress?.isEmpty == true)
        #expect(thread.latest.body == .plain("This message couldn’t be displayed."))
        #expect(throws: MailStoreError.malformed) { try MessageContent.decode(Data(count: 12_000_001)) }
        let raw = "From: one@example.com\nFrom: two@example.com\n\nText"
        let duplicate = RemoteMessage(id: "uid2", raw: Data(raw.utf8), unread: true)
        #expect(WireMail.threads([duplicate], account: account).first?.latest.replyAddress?.isEmpty == true)
    }

    @Test func replyRequiresAnUnambiguousAddress() throws {
        for headers in [
            "Reply-To: list@example.com", "From: a@example.com\nReply-To: not a mailbox",
            "From: a@example.com\nReply-To: a@example.com, b@example.com",
        ] {
            let input = RemoteMessage(id: "1", raw: Data((headers + "\n\nHello").utf8), unread: false)
            let thread = try #require(WireMail.threads([input], account: account).first)
            #expect(Draft(space: .personal, replyingTo: thread).recipient.isEmpty)
        }
    }

    @Test func onlySelfAuthoredMailCanInferAReplyTargetFromTo() throws {
        func reply(from: String, replyTo: String) throws -> Draft {
            let raw = "From: \(from)\nReply-To: \(replyTo)\nTo: me@example.com, third@example.com\n\nBody"
            let remote = RemoteMessage(id: "1", raw: Data(raw.utf8), unread: false)
            let thread = try #require(WireMail.threads([remote], account: account).first)
            return Draft(space: .work, replyingTo: thread, all: true)
        }
        let ambiguous = try reply(from: "sender@example.com", replyTo: "ME@example.com")
        #expect(ambiguous.recipient.isEmpty)
        #expect(ambiguous.copies.isEmpty)
        #expect(try reply(from: account, replyTo: account).recipient == "third@example.com")
        #expect(try reply(from: account, replyTo: "list@example.com").recipient == "list@example.com")
    }

    @Test func nestedAttachmentsNeverBecomeMessageBody() throws {
        let raw = """
            Content-Type: multipart/mixed; boundary = "outer"

            --outer
            Content-Type: text/plain
            Content-Disposition: attachment; filename="other.txt"

            Unrelated
            --outer
            Content-Type: multipart/related; boundary=inner

            --inner
            Content-Type: text/html

            <head><style>body{display:none}</style></head>\
            <div onclick="go()"><form><input></form><script>go()</script>Hi<img src="https://example.com"></div>
            --inner
            Content-Type: image/png

            hidden
            --inner--
            --outer--
            """
        guard case .html(let markup) = try MessageContent.decode(Data(raw.utf8)) else {
            Issue.record("Expected the non-attached related HTML root")
            return
        }
        #expect(markup.contains("Hi"))
        #expect(markup.contains("src=\"https://example.com\""))
        for unsafe in ["onclick", "<form", "<script", "<input", "Unrelated"] {
            #expect(!markup.contains(unsafe))
        }
        let encoded =
            "Content-Type: text/plain; charset=iso-8859-1\nContent-Transfer-Encoding: quoted-printable\n\nCaf=E9=\n!"
        #expect(try MessageContent.decode(Data(encoded.utf8)) == .plain("Café!"))
    }

    @Test func replyHeadersAndPrivateEnvelopeForBothProviders() throws {
        for provider in MailProvider.allCases {
            let original = message("one", extra: "References: <first@example.com>\r\n", thread: "native")
            let thread = try #require(WireMail.threads([original], account: account).first)
            var draft = Draft(space: provider.space, replyingTo: thread, all: true)
            draft.blindCopies = "Private <private@example.com>, ARI@example.com"
            draft.body = "Hello\n" + String(repeating: "🌉", count: 60)
            draft.subject = String(repeating: "🌉 Café 👩‍💻 ", count: 17)
            try draft.attach(name: "é proof.png", data: Data([1, 2, 3, 4]))
            let mail = try WireMail.outgoing(draft, from: account, replyingTo: thread, provider: provider)
            #expect(
                mail.recipients == ["zoe@example.com", "sam@example.com", "ari@example.com", "private@example.com"])
            #expect(mail.threadID == (provider == .gmail ? "native" : nil))
            let raw = try #require(String(data: mail.raw, encoding: .utf8))
            #expect(raw.contains("Bcc: private@example.com") == (provider == .gmail))
            #expect(!raw.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
            #expect(raw.contains("In-Reply-To: <one@example.com>"))
            #expect(raw.contains("References: <first@example.com>\r\n <one@example.com>"))
            #expect(raw.contains("filename*=UTF-8''%C3%A9%20proof.png"))
            #expect(raw.contains("AQIDBA=="))
            #expect(try MessageContent.decode(mail.raw) == .plain(draft.body))
            let parsed = WireMail.threads([RemoteMessage(id: "sent", raw: mail.raw, unread: false)], account: account)
            #expect(parsed.first?.subject == draft.subject)
            #expect(parsed.first?.latest.replyAddress == "zoe@example.com")
        }
    }

    @Test func restoredReplyStillTargetsTheOriginalMessageAfterRefresh() throws {
        let original = message("one", extra: "References: <ancestor@example.com>\r\n", thread: "native")
        let newer = message("two", extra: "References: <ancestor@example.com> <one@example.com>\r\n", thread: "native")
        let thread = try #require(WireMail.threads([original], account: account).first)
        var draft = Draft(space: .work, replyingTo: thread)
        draft.body = "Reply to the first message"
        let data = try JSONEncoder().encode(draft)
        let restored = try JSONDecoder().decode(Draft.self, from: data)
        let refreshed = try #require(WireMail.threads([newer], account: account).first)
        let sent = try WireMail.outgoing(restored, from: account, replyingTo: refreshed, provider: .gmail)
        let raw = try #require(String(data: sent.raw, encoding: .utf8))
        #expect(sent.threadID == "native")
        #expect(raw.contains("In-Reply-To: <one@example.com>"))
        #expect(raw.contains("References: <ancestor@example.com>\r\n <one@example.com>"))
        #expect(!raw.contains("<two@example.com>"))

        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields.removeValue(forKey: "replyContext")
        let legacy = try JSONDecoder().decode(Draft.self, from: JSONSerialization.data(withJSONObject: fields))
        let submitted = try WireMail.outgoing(legacy, from: account, replyingTo: thread, provider: .gmail)
        #expect(try #require(String(data: submitted.raw, encoding: .utf8)).contains("In-Reply-To: <one@example.com>"))
    }

    @Test func invalidRecipientsAndHeaderInjectionCannotEscape() throws {
        var draft = Draft(space: .work)
        draft.body = "Text"
        for address in [
            "abc", "a@b..com", "a@example.com\r\nBcc: other@example.com",
            "A <a@example.com> <b@example.com>", "a@ex ample.com", "a@example.com,",
        ] {
            draft.recipient = address
            #expect(throws: ProviderError.invalidAddress) {
                try WireMail.outgoing(draft, from: account, replyingTo: nil, provider: .gmail)
            }
        }
        draft.recipient = account
        draft.subject = "Text\nCc: stranger@example.com"
        #expect(throws: ProviderError.malformed) {
            try WireMail.outgoing(draft, from: account, replyingTo: nil, provider: .gmail)
        }
        draft.subject = "Regular"
        try draft.attach(name: "abc\r\ndanger.txt", data: Data())
        #expect(throws: ProviderError.malformed) {
            try WireMail.outgoing(draft, from: account, replyingTo: nil, provider: .gmail)
        }
    }
}
