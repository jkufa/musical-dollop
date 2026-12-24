import Foundation
import Testing

@testable import MailCore

struct SyncTests {
    private struct Source: MailSource {
        let batch: [MailChange]?
        func changes(in _: MailSpace, after _: Int, limit _: Int) throws -> [MailChange] {
            guard let batch else { throw MailStoreError.offline }
            return batch
        }
    }

    @Test func existingCachePicksUpEarlierRepliesBeforeGrowingTheSample() throws {
        let database = try MailDatabase()
        try database.sync(SampleSource(), in: .work, limit: 15)
        #expect(try database.threads(in: .work).first?.messages.count == 3)
        #expect(try database.sync(SampleSource(), in: .work) == 4)
        let larger = SampleMail.work(count: 16)
        try database.sync(SampleSource(work: larger), in: .work)
        #expect(try database.threads(in: .work) == larger)
    }

    @Test func resumesAfterDisconnectAndReopensOffline() throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "cache.sqlite")
        let source = SampleSource()
        do {
            let database = try MailDatabase(url: url)
            #expect(try database.sync(source, in: .work, limit: 2) == 2)
            #expect(throws: MailStoreError.offline) { try database.sync(Source(batch: nil), in: .work) }
            #expect(try database.cursor(in: .work) == 2)
            #expect(try database.cursor(in: .personal) == 0)
            try database.sync(source, in: .work)
            try database.sync(source, in: .personal)
            #expect(try database.sync(source, in: .work) == 0)
        }
        do {
            let reopened = try MailDatabase(url: url)
            #expect(try reopened.threads(in: .work) == SampleMail.work())
            #expect(try reopened.threads(in: .personal) == SampleMail.inbox(count: 1))
            #expect(try reopened.threads(in: .work, matching: "daylight to:proofs@example.com").count == 1)
            #expect(try reopened.threads(in: .personal, matching: "daylight").isEmpty)
            #expect(try reopened.threads(in: .work, matching: "Field Notes").first?.unread == true)
        }
        try FileManager.default.removeItem(at: folder)
    }

    @Test func duplicateLabelsCollapseAndBadBatchRollsBack() throws {
        let database = try MailDatabase()
        let sample = SampleSource().changes(in: .work, after: 0, limit: 1)
        let original = try #require(sample.first?.record)
        let second = MailChange(revision: 2, messageID: original.message.id, record: original)
        try database.sync(Source(batch: sample + [second]), in: .work)
        #expect(try database.threads(in: .work).first?.messages.count == 1)
        let deletion = MailChange(revision: 3, messageID: original.message.id, record: nil)
        #expect(throws: MailStoreError.invalidChange) {
            try database.sync(Source(batch: [deletion, second]), in: .work)
        }
        #expect(try database.cursor(in: .work) == 2)
        #expect(try database.threads(in: .work).count == 1)
        try database.sync(Source(batch: [deletion]), in: .work)
        #expect(try database.threads(in: .work).isEmpty)
    }

    @Test func malformedAndMultipartContent() throws {
        let message = """
            Content-Type: multipart/alternative;
             boundary="unit"

            --unit
            Content-Type: text/html

            <p>Backup</p>
            --unit
            Content-Type: text/plain
            Content-Transfer-Encoding: quoted-printable

            Caf=C3=A9
            --unit--
            """
        #expect(try MessageContent.decode(Data(message.utf8)) == .plain("Café"))
        let encoded = "Content-Transfer-Encoding: base64\r\n\r\nSGVsbG8="
        #expect(try MessageContent.decode(Data(encoded.utf8)) == .plain("Hello"))
        for broken in ["no separator", "Content-Type: multipart/mixed\n\ntext", encoded + "??"] {
            #expect(throws: MailStoreError.malformed) { try MessageContent.decode(Data(broken.utf8)) }
        }
    }

    @Test func readerKeepsTextAndLinksWithoutFormControls() throws {
        let sample = """
            <form><input autofocus><p contenteditable>Hi</p><button>Send</button></form>
            <a href="https://example.com">Link</a><iframe src="https://example.com"></iframe>
            """
        let result = try #require(ReaderHTML.prepare(sample))
        #expect(result.text.contains("Hi"))
        #expect(result.text.contains("Link"))
        #expect(result.markup.contains("href=\"https://example.com\""))
        for unsafe in ["<form", "<input", "<button", "<iframe", "contenteditable", "autofocus"] {
            #expect(!result.markup.contains(unsafe))
        }
        let newsletter = try #require(ReaderHTML.prepare(SampleMail.newsletter))
        #expect(newsletter.markup.contains("<table"))
        #expect(newsletter.text.contains("The first batch"))
    }
}
