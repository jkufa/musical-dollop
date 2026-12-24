import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
struct FocusCommandTests {
    @Test func changesAndUndoPersistInTheirSpace() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        let thread = try #require(workspace.inbox.selected)
        workspace.categorize(thread: thread.id, as: "Shopping")
        workspace.run(.toggleFocus)

        let reopened = Workspace(database: database)
        let row = reopened.session.mail.focusRow(for: thread)
        #expect(row.category == "Shopping")
        #expect(row.message != thread.latest)
        #expect(!reopened.enabled(.undo))
        reopened.run(.space(.personal))
        let personal = try #require(reopened.inbox.selected)
        #expect(reopened.session.mail.focusRow(for: personal).category == nil)
        #expect(reopened.session.mail.focusRow(for: personal).message == personal.latest)

        workspace.run(.undo)
        let restored = Workspace(database: database)
        #expect(restored.session.mail.focusRow(for: thread).message == thread.latest)
        #expect(restored.session.mail.focusRow(for: thread).category == "Shopping")
        restored.run(.move)
        restored.query = "Uncategorized"
        restored.confirm()
        let cleared = Workspace(database: database)
        #expect(cleared.session.mail.focusRow(for: thread).category == nil)
        #expect(cleared.session.mail.focusRow(for: thread).inFocus)
    }

    @Test func failedSaveDoesNotPublishChangesOrUndo() throws {
        let workspace = Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: SampleMail.work()),
                personal: AccountMail(space: .personal, threads: []), file: nil, database: nil))
        let thread = try #require(workspace.inbox.selected)
        let initial = workspace.session.mail.focusRow(for: thread)
        workspace.run(.toggleFocus)
        #expect(workspace.session.notice?.isError == true)
        workspace.clearNotice()
        workspace.categorize(thread: thread.id, as: "Jobs")
        #expect(workspace.session.notice?.isError == true)
        #expect(workspace.session.mail.focusRow(for: thread) == initial)
        #expect(!workspace.enabled(.undo))
    }

    @Test func contextMenuTargetsTheRequestedMessageWithoutChangingSelection() throws {
        let workspace = Workspace()
        let thread = try #require(workspace.inbox.selected)
        let earlier = try #require(thread.messages.first)
        workspace.run(.next)
        let selected = workspace.inbox.selected
        workspace.correctFocus(thread: thread.id, message: earlier.id)
        #expect(!workspace.session.mail.isInFocus(thread: thread.id, message: earlier.id))
        #expect(workspace.session.mail.isInFocus(thread: thread.id, message: thread.latest.id))
        #expect(workspace.inbox.selected == selected)
        workspace.correctFocus(thread: thread.id, message: -1)
        workspace.categorize(thread: -1, as: "Jobs")
        workspace.run(.undo)
        #expect(workspace.session.mail.isInFocus(thread: thread.id, message: earlier.id))
        #expect(workspace.inbox.selected == selected)
    }

    @Test func categoryPickerCannotRetargetAfterSelectionOrSpaceChanges() throws {
        let workspace = Workspace()
        workspace.run(.move)
        let choice = try #require(workspace.results.first)
        workspace.select(2)
        workspace.confirm()
        #expect(!workspace.session.mail.canUndoFocus)
        workspace.run(.space(.personal))
        workspace.run(choice)
        #expect(!workspace.session.mail.canUndoFocus)
        #expect(!workspace.palette)
    }

    @Test func latestChangeWinsUntilSettlingOrQueuing() throws {
        let workspace = Workspace()
        workspace.run(.settle)
        let thread = try #require(workspace.inbox.selected)
        workspace.categorize(thread: thread.id, as: "Reading")
        workspace.run(.undo)
        #expect(workspace.session.mail.focusRow(for: thread).category == nil)
        #expect(workspace.session.mail.lastDestination == .settled)
        workspace.run(.undo)
        #expect(workspace.inbox.selected?.id == 1)

        workspace.run(.toggleFocus)
        workspace.run(.settle)
        workspace.run(.undo)
        #expect(workspace.inbox.selected?.id == 1)
        #expect(!workspace.enabled(.undo))
        workspace.run(.toggleFocus)
        workspace.run(.reply)
        workspace.editor?.draft.body = "See you then."
        workspace.run(.schedule)
        workspace.run(.later)
        #expect(workspace.session.outbox.count == 1)
        #expect(!workspace.enabled(.undo))
    }

    @Test func editingAndSheetsProtectFocusShortcuts() throws {
        let workspace = Workspace()
        let toggle = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: 0,
                context: nil, characters: "F", charactersIgnoringModifiers: "F", isARepeat: false, keyCode: 3))
        #expect(!workspace.handleKey(toggle, editing: true))
        workspace.focusSheetOpen = true
        #expect(!workspace.handleKey(toggle, editing: false))
        #expect(!workspace.enabled(.toggleFocus))
        #expect(!workspace.enabled(.move))
        workspace.focusSheetOpen = false
        workspace.run(.reply)
        #expect(!workspace.handleKey(toggle, editing: false))
        #expect(!workspace.session.mail.canUndoFocus)
        workspace.run(.fold)
        #expect(workspace.handleKey(toggle, editing: false))
        #expect(workspace.session.mail.canUndoFocus)
    }
}
