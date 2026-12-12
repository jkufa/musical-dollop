import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct ToastTests {
    @Test func repeatedFilingRestartsTheTimeoutAndKeepsKeyboardUndo() throws {
        let workspace = Workspace()
        workspace.run(.settle)
        let first = try #require(workspace.session.notice?.expiresAt)
        let secondThread = workspace.inbox.selected
        workspace.run(.settle)
        let second = try #require(workspace.session.notice?.expiresAt)
        #expect(second > first)
        workspace.process(now: first)
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        workspace.process(now: second)
        #expect(workspace.session.visibleNotice == nil)
        workspace.run(.undo)
        #expect(workspace.inbox.selected == secondThread)
    }

    @Test func countdownHasItsOwnLifetimeAndOnlyOneConfirmation() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.undoDelay = 30
        workspace.send()
        let pending: Delivery = try #require(workspace.session.outbox.first)
        workspace.process(now: pending.due.addingTimeInterval(-1))
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.session.showingCountdown)
        #expect(workspace.enabled(.undoSend))
        workspace.process(now: pending.due)
        #expect(!workspace.session.showingCountdown)
        #expect(workspace.session.visibleNotice?.text == "Sent · Simulation")
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        workspace.process(now: pending.due.addingTimeInterval(5))
        #expect(workspace.session.visibleNotice == nil)
        #expect(!workspace.enabled(.undoSend))
    }

    @Test func expiredScheduleToastLeavesTheOutboxIntact() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Hello."
        workspace.run(.schedule)
        workspace.run(.later)
        let notice = try #require(workspace.session.visibleNotice)
        let item = try #require(workspace.session.outbox.first)
        #expect(notice.delivery == item.id)
        workspace.run(.space(.personal))
        workspace.process(now: try #require(notice.expiresAt))
        workspace.run(.space(.work))
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.session.outbox == [item])
        workspace.recall(item)
        #expect(workspace.editor?.draft.body == "Hello.")
    }

    @Test func failuresStayUntilDismissedAndLeaveTheDraftIntact() {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Hello."
        workspace.run(.failure)
        workspace.process(now: .distantFuture)
        #expect(workspace.session.visibleNotice?.isError == true)
        workspace.clearNotice()
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.editor?.draft.body == "Hello.")
    }
}
