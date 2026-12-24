import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct SectionTests {
    @Test func draftSnapshotTracksSearchableEditsAndMembershipWithoutRefilteringForCaret() {
        let workspace = Workspace()
        let draft = workspace.library.start(Draft(space: .work))
        draft.draft.body = "First proof"
        let other = workspace.library.start(Draft(space: .personal))
        other.draft.subject = "Proofs"
        workspace.choose(.drafts)
        workspace.session.collectionSearch = "proof"
        #expect(workspace.rowCount == 1)
        #expect(workspace.selectedItem?.id == draft.id.uuidString)
        let revision = workspace.library.collectionRevision
        draft.draft.caret = 2
        #expect(workspace.library.collectionRevision == revision)
        draft.draft.body = "Changed"
        #expect(workspace.selectedIndex == nil)
        draft.draft.subject = "New proofs"
        #expect(workspace.selectedItem?.subject == "New proofs")
        draft.draft.subject = ""
        draft.draft.recipient = "proofs@example.com"
        #expect(workspace.selectedItem?.title == "proofs@example.com")
        workspace.library.remove(draft)
        #expect(workspace.selectedItem == nil)
        workspace.run(.space(.personal))
        workspace.choose(.drafts)
        #expect(workspace.selectedItem?.id == other.id.uuidString)
    }

    @Test func replyIndexPrefersTheNewestMatchingDraftInItsSpace() throws {
        let workspace = Workspace()
        let source = try #require(workspace.inbox.selected)
        let older = workspace.library.start(Draft(space: .work, replyingTo: source))
        let newer = workspace.library.start(Draft(space: .work, replyingTo: source))
        _ = workspace.library.start(Draft(space: .personal, replyingTo: source))
        #expect(workspace.reply === newer)
        workspace.library.remove(newer)
        #expect(workspace.folded === older)
        let compose = workspace.library.start(Draft(space: .work))
        workspace.run(.next)
        #expect(workspace.folded === compose)
    }

    @Test func reminderSnapshotTracksChangesWithStableCountAndIdentity() throws {
        let workspace = Workspace()
        let source = try #require(workspace.inbox.selected)
        workspace.session.reminders = [Reminder(source, kind: .followUp, due: .distantFuture)]
        workspace.choose(.reminders)
        workspace.session.collectionSearch = "now"
        #expect(workspace.rowCount == 0)
        workspace.session.reminders[0].ready = true
        #expect(workspace.rowCount == 1)
        #expect(workspace.selectedItem?.title == "Follow up now")
        workspace.session.reminders.removeAll()
        #expect(workspace.selectedIndex == nil)
    }

    @Test func queuedPreviewReadsCommittedDeliveryAndRejectsReplacedSelection() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let database = try MailDatabase(url: folder.appending(path: "cache.sqlite"))
        var draft = Draft(space: .work, replyingTo: SampleMail.work().first)
        draft.body = "Proofs attached"
        try draft.attach(name: "proof.bin", data: Data(repeating: 42, count: 5_000_000))
        let item = try database.enqueue(draft, due: .distantFuture)
        let workspace = Workspace(database: database)
        workspace.choose(.outbox)
        #expect(workspace.selectedIndex == 0)
        let preview = try await workspace.queuedPreview(item, in: .work)
        #expect(preview.body == draft.body)
        #expect(preview.attachmentNames == ["proof.bin"])
        await #expect(throws: MailStoreError.conflict) { try await workspace.queuedPreview(item, in: .personal) }
        let revised = Date.now.addingTimeInterval(3600)
        workspace.reschedule(item, to: revised)
        #expect(workspace.selectedItem?.detail == revised.mailTime)
        await #expect(throws: MailStoreError.conflict) { try await workspace.queuedPreview(item, in: .work) }
        let updated = try #require(workspace.session.outbox.first)
        workspace.recall(updated)
        await #expect(throws: MailStoreError.conflict) { try await workspace.queuedPreview(updated, in: .work) }
        try FileManager.default.removeItem(at: folder)
    }

    @Test func sectionsStaySeparateFromFilingAndRememberSelection() throws {
        let workspace = Workspace()
        for text in ["Studio", "Gallery"] {
            workspace.run(.compose)
            workspace.editor?.draft.body = text
            workspace.run(.fold)
        }
        workspace.choose(.drafts)
        #expect(workspace.rowCount == 2)
        workspace.run(.next)
        let selected = try #require(workspace.selectedItem)
        #expect(selected.detail == "Studio")
        workspace.run(.search)
        workspace.session.collectionSearch = "gallery"
        #expect(workspace.rowCount == 1)
        #expect(workspace.selectedItem?.detail == "Gallery")
        workspace.choose(.outbox)
        #expect(workspace.rowCount == 0)
        workspace.choose(.drafts)
        #expect(workspace.selectedItem?.id == selected.id)
        workspace.run(.space(.personal))
        workspace.choose(.reminders)
        #expect(workspace.rowCount == 0)
        workspace.run(.space(.work))
        #expect(workspace.mailbox == .drafts)
        #expect(workspace.selectedItem?.id == selected.id)
        for box in [Mailbox.drafts, .reminders, .outbox] {
            #expect(workspace.space.sections.contains(box))
            #expect(!workspace.space.destinations.contains(box))
            workspace.choose(box)
            #expect(!workspace.enabled(.reply))
            #expect(!workspace.enabled(.settle))
            #expect(!workspace.enabled(.move))
        }
    }

    @Test(arguments: [5, 10, 20, 30])
    func countdownSurvivesNavigationAndRecallRestoresReply(seconds: Int) throws {
        let workspace = Workspace()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        workspace.undoDelay = seconds
        workspace.run(.reply)
        workspace.editor?.draft.body = "Bring the proofs."
        let original = try #require(workspace.editor?.draft)
        workspace.send(now: now)
        workspace.choose(.reminders)
        workspace.process(now: now.addingTimeInterval(Double(seconds) - 0.1))
        let pending = try #require(workspace.session.undoableSends.first)
        #expect(pending.due == now.addingTimeInterval(Double(seconds)))
        workspace.run(.space(.personal))
        #expect(workspace.session.undoableSends.isEmpty)
        workspace.run(.space(.work))
        workspace.choose(.outbox)
        #expect(workspace.selectedItem?.id == original.id.uuidString)
        workspace.recall(pending)
        workspace.process(now: .distantFuture)
        #expect(workspace.editor?.draft == original)
        #expect(workspace.mailbox == .inbox)
        #expect(try workspace.database?.received(in: .work).isEmpty == true)
    }

    @Test func expiringChoiceNeverRedirectsUndoSendToAnotherMessage() throws {
        let workspace = Workspace()
        let now = Date()
        for offset in [0.0, 5.0] {
            workspace.run(.reply)
            workspace.editor?.draft.body = "Thank you."
            workspace.send(now: now.addingTimeInterval(offset))
        }
        workspace.run(.undoSend)
        #expect(workspace.step == .undoSend)
        let first = try #require(workspace.session.outbox.first)
        workspace.process(now: first.due)
        workspace.confirm()
        #expect(!workspace.palette)
        #expect(workspace.editor == nil)
        #expect(workspace.session.outbox.count == 1)
        let last = try #require(workspace.session.outbox.first)
        workspace.reschedule(last, to: .distantFuture)
        #expect(!workspace.results.contains(.undoSend))
        workspace.run(.undoSend)
        #expect(workspace.session.outbox.count == 1)
    }

    @Test func reschedulingImmediateReplyRestoresInboxUntilDue() throws {
        let workspace = Workspace()
        let original = workspace.inbox.selected
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.send()
        workspace.choose(.outbox)
        let pending = try #require(workspace.session.undoableSends.first)
        let revised = pending.due.addingTimeInterval(600)
        workspace.reschedule(pending, to: revised)
        #expect(workspace.session.undoableSends.isEmpty)
        workspace.choose(.inbox)
        #expect(workspace.inbox.threads.first == original)
        workspace.process(now: pending.due)
        #expect(workspace.session.outbox.count == 1)
        workspace.process(now: revised)
        #expect(try workspace.database?.received(in: .work).count == 1)
    }

    @Test func openingFollowUpInAllMailKeepsTheSeparateSnooze() throws {
        let workspace = Workspace()
        workspace.run(.followUp)
        workspace.run(.later)
        let followUp = try #require(workspace.session.reminders.first)
        workspace.run(.snooze)
        workspace.run(.later)
        let snooze = try #require(workspace.session.reminders.first { $0.kind == .snooze })
        workspace.updateReminder(snooze.rescheduled(to: followUp.due.addingTimeInterval(500)))
        workspace.process(now: followUp.due)
        workspace.choose(.reminders)
        let nextReminder = workspace.session.reminders.first(where: \.ready)
        let ready = try #require(nextReminder)
        workspace.openReminder(ready)
        #expect(workspace.mailbox == .allMail)
        #expect(workspace.inbox.selected?.id == ready.thread)
        #expect(!workspace.session.reminders.contains(ready))
        #expect(workspace.session.reminders.contains { $0.id == snooze.id })
        workspace.choose(.inbox)
        #expect(!workspace.inbox.threads.contains { $0.id == ready.thread })
        workspace.process(now: .distantFuture)
        #expect(workspace.inbox.threads.contains { $0.id == ready.thread })
    }

    @Test func staleDraftDoesNotReturnAfterDelivery() throws {
        let directory = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let file = DraftFile(url: directory.appending(path: "drafts.json"))
        let database = try MailDatabase()
        var draft = Draft(space: .work, replyingTo: SampleMail.work().first)
        draft.body = "Original text"
        let item = try database.enqueue(draft, due: .distantPast)
        _ = try database.recall(item, in: .work)
        try file.save([draft])
        draft.body = "Edited"
        try draft.attach(name: "sample.txt", data: Data("Hello".utf8))
        let second = try database.enqueue(draft, due: .distantPast)
        #expect(try database.recovered(in: .work).isEmpty)
        #expect(try database.preview(second, in: .work).attachmentNames == ["sample.txt"])
        try database.runDue(in: .work, now: .now)
        #expect(Workspace(file: file, database: database).drafts.isEmpty)
        #expect(try database.received(in: .work) == [draft])
        try FileManager.default.removeItem(at: directory)
    }
}
