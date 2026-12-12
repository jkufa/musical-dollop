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

    @Test func aBusyWriterLeavesDeliveryRetryable() throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "busy.sqlite")
        let writer = try MailDatabase(url: url)
        let interactive = try MailDatabase(url: url)
        interactive.useInteractiveTimeout()
        let draft = try message()
        _ = try writer.transaction {
            #expect(throws: MailStoreError.database) {
                try interactive.enqueue(draft, due: now, settle: true)
            }
        }
        #expect(try interactive.pending(in: .work).isEmpty)
        #expect(try interactive.placements(in: .work).isEmpty)
        let queued = try interactive.enqueue(draft, due: now, settle: true)
        #expect(try writer.pending(in: .work) == [queued])
        try FileManager.default.removeItem(at: folder)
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

    @Test func attachedRecoverySurvivesRestartAndOnlyReleasesFilesAfterAcknowledgment() throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "cache.sqlite")
        var draft = try message()
        try draft.attach(name: "empty.txt", data: Data())
        try draft.attach(name: "proof.txt", data: Data(repeating: 242, count: 4_999_994))
        let first = try #require(draft.attachments?.first)
        let database = try MailDatabase(url: url)
        let item = try database.enqueue(draft, due: now, settle: true)
        let queued = try #require(database.records(DraftRecord.self, in: .work, category: "payload").first)
        #expect(queued.draft.attachments == nil)
        #expect(queued.files?.map(\.id) == draft.attachments?.map(\.id))
        #expect(try database.preview(item, in: .work).attachmentNames == ["proof.txt", "empty.txt", "proof.txt"])
        #expect(try database.recall(item, in: .work) == draft)
        let reopened = try MailDatabase(url: url)
        #expect(try reopened.recovered(in: .work) == [draft])
        #expect(try reopened.recovered(in: .personal).isEmpty)
        try reopened.acknowledge(draft)
        #expect(try database.fileSize(first.id, for: draft) == nil)
        #expect(try database.recovered(in: .work).isEmpty)
        try FileManager.default.removeItem(at: folder)
    }

    @Test func requeueReplacesFilesAndLateAcknowledgmentCannotDeleteReceipt() throws {
        let database = try MailDatabase()
        var draft = try message()
        let old = try #require(draft.attachments?.first)
        let item = try database.enqueue(draft, due: now)
        _ = try database.recall(item, in: .work)
        draft.attachments = []
        try draft.attach(name: "updated", data: Data([1, 2, 3]))
        try database.enqueue(draft, due: now)
        try database.acknowledge(draft)
        #expect(try database.fileSize(old.id, for: draft) == nil)
        try database.runDue(in: .work, now: now)
        try database.acknowledge(draft)
        #expect(try database.received(in: .work) == [draft])
    }

    @Test func missingAttachmentDoesNotProduceReceiptOrLoseQueuedMessage() throws {
        let database = try MailDatabase()
        let draft = try message()
        let item = try database.enqueue(draft, due: now, settle: true)
        let valid = try message()
        try database.enqueue(valid, due: now.addingTimeInterval(1))
        try database.removeFiles(for: draft)
        try database.runDue(in: .work, now: now.addingTimeInterval(2))
        let failed = try #require(database.pending(in: .work).first)
        #expect(failed.id == item.id)
        #expect(failed.state == .failed)
        #expect(try database.placements(in: .work).first?.destination == .inbox)
        #expect(throws: MailStoreError.malformed) { try database.recall(failed, in: .work) }
        #expect(throws: MailStoreError.malformed) { try database.retry(failed, in: .work) }
        #expect(try database.received(in: .work) == [valid])
        #expect(try database.recovered(in: .work).isEmpty)
    }

    @Test func legacyInlinePayloadsStillRecallAndDeliver() throws {
        let database = try MailDatabase()
        let draft = try message()
        let key = draft.id.uuidString
        let item = Delivery(
            id: draft.id, subject: draft.subject, recipient: draft.recipient, due: now, state: .queued)
        try database.put(item, in: .work, category: "outbox", key: key)
        try database.put(draft, in: .work, category: "payload", key: key)
        #expect(try database.recall(item, in: .work) == draft)
        #expect(try database.recovered(in: .work) == [draft])
        try database.acknowledge(draft)
        try database.put(item, in: .work, category: "outbox", key: key)
        try database.put(draft, in: .work, category: "payload", key: key)
        try database.runDue(in: .work, now: now)
        #expect(try database.received(in: .work) == [draft])
    }
}
