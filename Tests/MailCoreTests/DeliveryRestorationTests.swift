import Foundation
import Testing

@testable import MailCore

struct DeliveryRestorationTests {
    private func thread(_ latest: Int, earlier: [Int] = [], id: Int = 42) -> MailThread {
        func message(_ number: Int) -> MailMessage {
            MailMessage(id: number, sender: "Sam", address: "sam@example.org", timestamp: "", body: .plain("Plans"))
        }
        return MailThread(
            id: id, subject: "Plans", preview: "", unread: true, earlier: earlier.map(message), latest: message(latest))
    }

    private func send(_ conversation: MailThread, in database: MailDatabase, due: Date = .distantFuture) throws
        -> Delivery
    {
        var draft = Draft(space: .work, replyingTo: conversation)
        draft.body = "Sounds good."
        return try database.enqueue(draft, due: due, settle: true, conversation: conversation)
    }

    enum Reversal: CaseIterable {
        case recall, reschedule, offline, refused

        func apply(to item: Delivery, in database: MailDatabase) throws {
            switch self {
            case .recall:
                _ = try database.recall(item, in: .work)
            case .reschedule:
                try database.reschedule(item, in: .work, to: .distantFuture)
            case .offline:
                try database.runDue(in: .work, now: item.due, outcome: .offline)
            case .refused:
                _ = try database.claim(item, in: .work)
                try database.finishSubmission(item, in: .work, accepted: false)
            }
        }
    }

    @Test(arguments: Reversal.allCases, [true, false])
    func reversingOverlappingSendsRestoresTheOriginalFiling(reversal: Reversal, oldestFirst: Bool) throws {
        let database = try MailDatabase()
        let original = Placement(
            thread: 42, destination: .inbox, owner: UUID(), finished: [0], legacyCategory: "Projects",
            snapshot: FilingSnapshot(thread(0)))
        try database.save(original, in: .work)
        let first = try send(thread(1), in: database, due: oldestFirst ? .distantPast : .distantFuture)
        let reply = thread(2, earlier: [1])
        let reopened = try #require(try database.reconcileFiling(with: [reply], in: .work).placements.first)
        #expect(reopened.destination == .inbox)
        #expect(reopened.owner == first.id)
        #expect(reopened.finished == [0, 1])
        let second = try send(reply, in: database, due: oldestFirst ? .distantFuture : .distantPast)
        let settled = try #require(try database.placement(reply.id, in: .work))
        #expect(settled.owner == second.id)
        #expect(settled.finished == [0, 1, 2])

        try reversal.apply(to: oldestFirst ? first : second, in: database)
        #expect(try database.placement(reply.id, in: .work) == (oldestFirst ? settled : reopened))
        _ = try database.recall(oldestFirst ? second : first, in: .work)
        #expect(try database.placement(reply.id, in: .work) == original)
    }

    @Test func refusalUsesTheRebasedLocationEvenWhenAlreadyClaimed() throws {
        let database = try MailDatabase()
        let first = try send(thread(1), in: database)
        let second = try send(thread(2, earlier: [1]), in: database)
        _ = try database.claim(second, in: .work)
        _ = try database.recall(first, in: .work)
        try database.finishSubmission(second, in: .work, accepted: false)
        #expect(try database.placement(42, in: .work) == first.previousLocation)
        #expect(try database.pending(in: .work).first?.state == .failed)
    }

    @Test func offlineBatchUsesRebasedFilingForTheSecondAttempt() throws {
        let database = try MailDatabase()
        let first = try send(thread(1), in: database, due: .distantPast)
        _ = try send(thread(2), in: database, due: .now)
        try database.runDue(in: .work, now: .distantFuture, outcome: .offline)
        #expect(try database.pending(in: .work).map(\.state) == [.failed, .failed])
        #expect(try database.placement(42, in: .work) == first.previousLocation)
    }

    @Test func reschedulingUsesTheRebasedFilingAndInvalidatesTheOldDelivery() throws {
        let database = try MailDatabase()
        let first = try send(thread(1), in: database)
        let second = try send(thread(2), in: database, due: .distantPast)
        _ = try database.recall(first, in: .work)
        try database.reschedule(second, in: .work, to: .distantFuture)
        #expect(try database.placement(42, in: .work) == first.previousLocation)
        #expect(throws: MailStoreError.conflict) { try database.recall(second, in: .work) }
        #expect(try database.pending(in: .work).first?.due == .distantFuture)
    }

    @Test func manualFilingAndIndependentSendsSurviveRecall() throws {
        let database = try MailDatabase()
        let first = try send(thread(1), in: database)
        try database.file(42, in: .work, destination: .projects, conversation: thread(1))
        let manual = try #require(try database.placement(42, in: .work))
        let second = try send(thread(2), in: database)
        let independent = try send(thread(1, id: 43), in: database)
        _ = try database.recall(first, in: .work)
        _ = try database.recall(second, in: .work)
        #expect(try database.placement(42, in: .work) == manual)
        #expect(try database.pending(in: .work) == [independent])
        #expect(try database.placement(43, in: .work)?.owner == independent.id)
    }

    @Test func conflictingThreadIDsCannotOverwriteAnotherFiling() throws {
        let database = try MailDatabase()
        var item = try send(thread(1), in: database)
        item.previousLocation = Placement(thread: 43, destination: .inbox, owner: nil)
        #expect(throws: MailStoreError.conflict) { try database.recall(item, in: .work) }
        try database.put(item, in: .work, category: "outbox", key: item.id.uuidString)
        #expect(throws: MailStoreError.conflict) { try database.recall(item, in: .work) }
        #expect(try database.placement(43, in: .work) == nil)
        #expect(try database.placement(42, in: .work)?.owner == item.id)
    }
}
