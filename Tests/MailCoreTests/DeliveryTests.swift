import Foundation
import Testing

@testable import MailCore

struct DeliveryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func message() throws -> Draft {
        var draft = Draft(space: .work, replyingTo: SampleMail.work().first, all: true)
        draft.body = "Here are the proofs."
        draft.caret = 4
        try draft.attach(name: "proof.txt", data: Data("sample".utf8))
        return draft
    }

    @Test func reconnectChecksReceiptWithoutSendingTwice() throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "cache.sqlite")
        let draft = try message()
        let database = try MailDatabase(url: url)
        let queued = try database.enqueue(draft, due: now, settle: true)
        let second = try MailDatabase(url: url)
        #expect(try second.placements(in: .work).first?.destination == .settled)
        #expect(try second.placements(in: .personal).isEmpty)
        #expect(throws: MailStoreError.conflict) { try second.recall(queued, in: .personal) }
        try database.runDue(in: .work, now: now, outcome: .lostConfirmation)
        let uncertain = try #require(second.pending(in: .work).first)
        #expect(uncertain.state == .uncertain)
        #expect(throws: MailStoreError.conflict) { try second.recall(uncertain, in: .work) }
        try second.retry(uncertain, in: .work)
        #expect(throws: MailStoreError.conflict) { try database.enqueue(draft, due: now) }
        #expect(try database.received(in: .work) == [draft])
        #expect(try database.pending(in: .work).isEmpty)
        #expect(try database.received(in: .personal).isEmpty)
        try FileManager.default.removeItem(at: folder)
    }

    @Test func failurePreservesRecipientsCaretAttachmentAndInbox() throws {
        let database = try MailDatabase()
        let draft = try message()
        try database.enqueue(draft, due: now, settle: true)
        try database.runDue(in: .work, now: now, outcome: .offline)
        let failed = try #require(database.pending(in: .work).first)
        #expect(failed.state == .failed)
        #expect(try database.placements(in: .work).first?.destination == .inbox)
        #expect(try database.recall(failed, in: .work) == draft)
        #expect(try database.recovered(in: .work) == [draft])
        try database.acknowledge(draft)
        #expect(try database.recovered(in: .work).isEmpty)
        #expect(try database.received(in: .work).isEmpty)
        try database.enqueue(draft, due: now)
        try database.runDue(in: .work, now: now)
        #expect(try database.received(in: .work) == [draft])
    }

    @Test func recallPreservesSubsequentFilingAndRejectsOversizeFiles() throws {
        let database = try MailDatabase()
        var draft = try message()
        #expect(throws: MailStoreError.invalidChange) {
            try draft.attach(name: "large", data: Data(count: 5_000_000))
        }
        #expect(draft.attachments?.count == 1)
        let item = try database.enqueue(draft, due: now, settle: true)
        let thread = try #require(draft.threadID)
        try database.file(thread, in: .work, destination: .projects)
        _ = try database.recall(item, in: .work)
        #expect(try database.placements(in: .work).first?.destination == .projects)
    }
}
