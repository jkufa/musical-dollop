import MailCore
import Testing

@testable import MailApp

@MainActor
struct LiveSearchTests {
    @Test func rapidInputKeepsOnlyNewestResultInOriginalSpace() async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 1_000))
        workspace.filter("próof")
        let first = try #require(workspace.work.searchTask)
        workspace.filter("café")
        #expect(workspace.work.searchText == "café")
        #expect(first.isCancelled)
        workspace.run(.space(.personal))
        await workspace.work.searchTask?.value
        await first.value
        #expect(workspace.inbox.selected?.id == 1)
        #expect(workspace.session.searchText.isEmpty)
        workspace.run(.space(.work))
        #expect(workspace.session.mail.search == "café")
        #expect(workspace.inbox.threads.map(\.id) == [8])
    }

    @Test func clearingWhileMatchingKeepsSelection() async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 1_000))
        workspace.select(998)
        workspace.filter("café")
        let first = try #require(workspace.work.searchTask)
        workspace.filter("")
        await first.value
        #expect(workspace.session.searchText.isEmpty)
        #expect(workspace.inbox.threads.count == 1_000)
        #expect(workspace.inbox.selected?.id == 998)
    }

    @Test func undoAndReplyCancelPendingSearch() async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 1_000))
        workspace.run(.settle)
        workspace.filter("café")
        let beforeUndo = try #require(workspace.work.searchTask)
        workspace.run(.undo)
        await beforeUndo.value
        #expect(workspace.session.searchText.isEmpty)
        #expect(workspace.inbox.selected?.id == 1)
        workspace.filter("café")
        let beforeReply = try #require(workspace.work.searchTask)
        workspace.run(.reply)
        await beforeReply.value
        #expect(workspace.editor?.draft.threadID == 1)
        #expect(workspace.inbox.selected?.id == 1)
        #expect(workspace.session.searchText.isEmpty)
    }

    @Test func paletteActionsKeepTheirConversationWhileSearchFinishes() async throws {
        for action in [MailCommand.move, .snooze, .followUp] {
            let workspace = Workspace(threads: SampleMail.work(count: 1_000))
            workspace.filter("café")
            let pending = try #require(workspace.work.searchTask)
            workspace.run(action)
            await pending.value
            #expect(workspace.inbox.selected?.id == 1)
            if action == .move { workspace.query = "Projects" }
            workspace.confirm()
            if action == .move {
                let target = try #require(workspace.work.mail.thread(1))
                let other = try #require(workspace.work.mail.thread(8))
                #expect(workspace.work.mail.focusRow(for: target).category == "Projects")
                #expect(workspace.work.mail.focusRow(for: other).category == nil)
                #expect(workspace.work.mail.location(1) == .inbox)
            } else {
                #expect(workspace.work.reminders.first?.thread == 1)
            }
        }
    }

    @Test func openingReminderSupersedesSearch() async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 1_000))
        workspace.run(.followUp)
        workspace.run(.later)
        let reminder = try #require(workspace.work.reminders.first)
        workspace.select(2)
        workspace.filter("café")
        let pending = try #require(workspace.work.searchTask)
        workspace.openReminder(reminder)
        await pending.value
        #expect(workspace.work.searchText.isEmpty)
        #expect(workspace.inbox.selected?.id == reminder.thread)
    }

    @Test func changingSectionsPreservesLatestSelectionAndFiling() async {
        let workspace = Workspace(threads: SampleMail.work(count: 1_000))
        workspace.filter("próof")
        workspace.run(.file(.projects))
        workspace.choose(.projects)
        await workspace.work.searchTask?.value
        #expect(workspace.mailbox == .projects)
        #expect(workspace.inbox.threads.map(\.id) == [1])
        workspace.choose(.inbox)
        #expect(!workspace.inbox.threads.contains { $0.id == 1 })
    }
}
