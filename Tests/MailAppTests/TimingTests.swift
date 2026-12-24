import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct TimingTests {
    @Test func snoozeReturnsAcrossRelaunchWithoutInterruptingAnotherSpace() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        let source = try #require(workspace.inbox.selected)
        workspace.run(.snooze)
        workspace.run(.later)
        let initial = try #require(workspace.session.reminders.first)
        #expect(!workspace.inbox.threads.contains(source))
        let delayed = initial.rescheduled(to: initial.due.addingTimeInterval(120))
        workspace.updateReminder(delayed)
        let resumed = Workspace(database: database)
        resumed.process(now: initial.due)
        #expect(!resumed.inbox.threads.contains(source))
        let selection = resumed.inbox.selected
        resumed.run(.space(.personal))
        resumed.run(.reply)
        let editor = try #require(resumed.editor)
        editor.draft.body = "Tomorrow works."
        resumed.process(now: delayed.due)
        #expect(resumed.editor === editor)
        #expect(resumed.session.reminders.isEmpty)
        resumed.run(.space(.work))
        #expect(resumed.inbox.threads.contains(source))
        #expect(resumed.inbox.selected == selection)
        let ready = try #require(resumed.session.reminders.first)
        #expect(ready.ready)
        resumed.openReminder(ready)
        #expect(resumed.inbox.selected == source)
        #expect(try database.reminders(in: .work).isEmpty)
    }

    @Test func followUpKeepsThreadVisibleAndFindsItAfterFiling() throws {
        let workspace = Workspace()
        let source = try #require(workspace.inbox.selected)
        workspace.run(.followUp)
        workspace.run(.tomorrow)
        #expect(workspace.inbox.selected == source)
        workspace.run(.settle)
        workspace.process(now: .distantFuture)
        let item = try #require(workspace.session.reminders.first)
        #expect(item.ready)
        workspace.openReminder(item)
        #expect(workspace.mailbox == .settled)
        #expect(workspace.inbox.selected == source)
        #expect(workspace.session.reminders.isEmpty)
    }

    @Test func foldedReplyNeverAppearsUnderAnUnrelatedConversation() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        editor.draft.body = "Hello."
        workspace.run(.fold)
        workspace.run(.snooze)
        workspace.run(.later)
        workspace.run(.resume(editor.id))
        #expect(workspace.editor === editor)
        #expect(workspace.showsConversation)
        #expect(workspace.mailbox == .allMail)
        #expect(workspace.inbox.selected?.id == editor.draft.threadID)
        #expect(!workspace.settlesOnSend)
        let neighbor = workspace.inbox.selected
        workspace.send()
        #expect(workspace.inbox.selected == neighbor)
        #expect(!workspace.enabled(.undo))
    }

    @Test func snoozedMailRemainsAccessibleWithoutContradictoryFocusActions() throws {
        let workspace = Workspace()
        let thread = try #require(workspace.inbox.selected)
        workspace.run(.snooze)
        workspace.run(.later)
        let reminder = try #require(workspace.session.reminders.first)
        workspace.choose(.allMail)
        workspace.select(thread.id)
        #expect(!workspace.enabled(.toggleFocus))
        workspace.openReminder(reminder)
        #expect(workspace.inbox.selected == thread)
        #expect(workspace.enabled(.toggleFocus))
        #expect(workspace.session.reminders.isEmpty)
    }

    @Test func cancelSnoozeAndScheduledReplyRestoresEverything() throws {
        let workspace = Workspace()
        let source = try #require(workspace.inbox.selected)
        workspace.run(.snooze)
        workspace.run(.later)
        let reminder = try #require(workspace.session.reminders.first)
        workspace.updateReminder(reminder, cancel: true)
        workspace.select(source.id)
        workspace.run(.reply)
        workspace.editor?.draft.body = "Here you go."
        let draft = try #require(workspace.editor?.draft)
        workspace.run(.schedule)
        workspace.run(.tomorrow)
        let item = try #require(workspace.session.outbox.first)
        #expect(workspace.session.notice?.text.contains("Queued on this Mac") == true)
        workspace.recall(item)
        workspace.process(now: .distantFuture)
        #expect(workspace.editor?.draft == draft)
        #expect(workspace.session.reminders.isEmpty)
        #expect(workspace.session.outbox.isEmpty)
        #expect(try workspace.database?.received(in: .work).isEmpty == true)
    }

    @Test func revisedDateSurvivesRestartAndOnlyDeliversOnce() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let file = DraftFile(url: folder.appending(path: "drafts.json"))
        let workspace = await Workspace.local(file: file)
        workspace.run(.reply)
        workspace.editor?.draft.body = "Hello."
        workspace.run(.schedule)
        workspace.run(.later)
        let first = try #require(workspace.session.outbox.first)
        let due = first.due.addingTimeInterval(3_600)
        workspace.reschedule(first, to: due)
        let reopened = await Workspace.local(file: file)
        let database = try #require(reopened.database)
        #expect(throws: MailStoreError.conflict) { try database.recall(first, in: .work) }
        reopened.process(now: first.due)
        #expect(try database.received(in: .work).isEmpty)
        reopened.process(now: due)
        reopened.process(now: .distantFuture)
        #expect(try database.received(in: .work).map(\.id) == [first.id])
        #expect(reopened.session.outbox.isEmpty)
        try FileManager.default.removeItem(at: folder)
    }
}
