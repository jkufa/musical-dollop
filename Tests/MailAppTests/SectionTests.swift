import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct SectionTests {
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

    @Test func hiddenConversationKeepsFollowUpUntilItCanOpen() throws {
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
        #expect(workspace.mailbox == .reminders)
        #expect(workspace.session.reminders.contains(ready))
        workspace.process(now: .distantFuture)
        workspace.openReminder(ready)
        #expect(workspace.inbox.selected?.id == ready.thread)
        #expect(!workspace.session.reminders.contains(ready))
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
