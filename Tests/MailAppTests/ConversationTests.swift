import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
struct ConversationTests {
    @Test func walkthroughKeepsDraftAndFilingInSeparateSpaces() throws {
        let workspace = Workspace()
        workspace.choose(.conversations)
        workspace.run(.zen)
        workspace.run(.replyAll)
        let editor = try #require(workspace.editor)
        editor.draft.body = "The proofs look great."
        editor.draft.caret = 4
        workspace.run(.fold)
        #expect(workspace.folded === editor)
        workspace.run(.space(.personal))
        #expect(!workspace.zen)
        #expect(workspace.drafts.isEmpty)
        workspace.run(.resume(editor.id))
        #expect(workspace.editor == nil)
        workspace.run(.settle)
        #expect(workspace.inbox.selected == nil)
        workspace.run(.space(.work))
        #expect(!workspace.enabled(.undo))
        #expect(workspace.zen)
        #expect(workspace.mailbox == .conversations)
        workspace.run(.reply)
        #expect(workspace.editor === editor)
        #expect(workspace.editor?.draft.caret == 4)
        workspace.run(.space(.personal))
        workspace.run(.undo)
        #expect(workspace.inbox.selected?.latest.sender == "Mira Chen")
        workspace.run(.reply)
        #expect(workspace.editor?.draft.space == .personal)
        workspace.run(.space(.work))
        #expect(workspace.editor === editor)
    }

    @Test func localRecoveryReopensAReplyAndNewDraft() throws {
        let directory = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let file = DraftFile(url: directory.appending(path: "drafts.json"))
        let first = Workspace(file: file)
        first.run(.next)
        first.run(.reply)
        let reply = try #require(first.editor)
        reply.draft.body = "🌿 Proofs"
        reply.draft.caret = 3
        first.run(.fold)
        first.run(.space(.personal))
        first.run(.compose)
        first.editor?.draft.recipient = "ari@example.com"
        first.editor?.draft.blindCopies = "mira@example.com"
        first.run(.fold)
        let reopened = Workspace(file: file)
        reopened.run(.resume(reply.id))
        #expect(reopened.inbox.selected?.id == 2)
        #expect(reopened.editor?.draft == reply.draft)
        reopened.run(.space(.personal))
        #expect(reopened.drafts.count == 1)
        #expect(reopened.folded?.draft.blindCopies == "mira@example.com")
        try FileManager.default.removeItem(at: directory)
    }

    @Test func schedulingFailureKeepsEditableDraftUntilSuccess() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        #expect(!workspace.enabled(.schedule))
        editor.draft.body = "See you there."
        workspace.run(.schedule)
        #expect(workspace.results == [.later, .tomorrow, .failure])
        workspace.run(.failure)
        #expect(workspace.editor === editor)
        #expect(workspace.session.notice?.text.contains("Couldn’t schedule") == true)
        workspace.run(.schedule)
        workspace.run(.tomorrow)
        #expect(workspace.editor == nil)
        #expect(workspace.drafts.isEmpty)
        #expect(workspace.session.notice?.text.contains("Simulation") == true)
    }

    @Test func movePaletteAndEscapeStayScoped() throws {
        let workspace = Workspace()
        workspace.run(.move)
        #expect(workspace.results.contains(.categorize("Projects")))
        #expect(!workspace.results.contains(.categorize("Family")))
        let escape = try key("\u{1B}", code: 53)
        #expect(workspace.handleKey(escape, editing: true))
        #expect(workspace.palette)
        #expect(workspace.step == nil)
        #expect(workspace.handleKey(escape, editing: true))
        #expect(!workspace.palette)
        workspace.run(.space(.personal))
        workspace.run(.move)
        #expect(workspace.results.contains(.categorize("Family")))
        #expect(!workspace.results.contains(.categorize("Projects")))
        workspace.query = "Shopping"
        workspace.confirm()
        let selected = try #require(workspace.inbox.selected)
        #expect(workspace.session.mail.focusRow(for: selected).category == "Shopping")
        #expect(workspace.mailbox == .inbox)
        workspace.run(.undo)
        #expect(workspace.session.mail.focusRow(for: selected).category == nil)
        #expect(workspace.inbox.selected?.id == selected.id)
    }

    @Test func editorOwnsTypingAndUndoAndSendRequiresEditorFocus() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Proofs"
        let send = try key("\r", code: 36, modifiers: .command)
        let undo = try key("z", code: 6, modifiers: .command)
        let settle = try key("e", code: 14)
        let move = try key("v", code: 9)
        for event in [settle, move, undo] {
            #expect(!workspace.handleKey(event, editing: true))
        }
        #expect(!workspace.handleKey(send, editing: false))
        #expect(workspace.editor != nil)
        #expect(workspace.handleKey(send, editing: true, composing: true))
        #expect(workspace.editor == nil)
        #expect(workspace.session.notice?.text == "Queued and settled · Simulation")
    }

    @Test func onlyImmediateInboxRepliesSettleTheirSource() throws {
        let workspace = Workspace()
        workspace.run(.compose)
        workspace.editor?.draft.recipient = "sam@example.com"
        workspace.editor?.draft.body = "Hello"
        workspace.send()
        #expect(workspace.inbox.threads.count == 12)
        #expect(!workspace.enabled(.undo))

        workspace.choose(.unread)
        let source = try #require(workspace.inbox.selected)
        let next = workspace.inbox.threads[1]
        workspace.run(.reply)
        workspace.send()
        #expect(workspace.inbox.selected == source)
        workspace.editor?.draft.body = "Thank you"
        workspace.send()
        #expect(workspace.inbox.selected == next)
        workspace.choose(.settled)
        #expect(workspace.inbox.threads == [source])
        workspace.run(.reply)
        workspace.editor?.draft.body = "One more thing"
        workspace.send()
        #expect(workspace.inbox.threads == [source])
        workspace.run(.undo)
        #expect(workspace.mailbox == .unread)
        #expect(workspace.inbox.selected == source)
    }

    @Test func clearingAllCopiedRecipientsKeepsFieldsOpen() throws {
        let workspace = Workspace()
        workspace.run(.replyAll)
        let editor = try #require(workspace.editor)
        #expect(editor.extraFields)
        editor.draft.copies = ""
        #expect(editor.extraFields)
        workspace.run(.fold)
        workspace.run(.reply)
        #expect(workspace.editor?.extraFields == true)
    }

    @Test func bodyUndoSurvivesSwitchingAndFolding() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        let body = editor.bodyView
        let coordinator = DraftText.Coordinator(editor)
        body.delegate = coordinator
        body.insertText("Proofs", replacementRange: NSRange(location: 0, length: 0))
        #expect(editor.draft.body == "Proofs")
        workspace.run(.space(.personal))
        workspace.run(.reply)
        let other = try #require(workspace.editor)
        #expect(other.bodyView !== body)
        workspace.run(.space(.work))
        #expect(workspace.editor?.bodyView === body)
        let undo = try key("z", code: 6, modifiers: .command)
        let redo = try key("z", code: 6, modifiers: [.command, .shift])
        #expect(body.handleHistory(undo))
        #expect(body.string.isEmpty)
        #expect(editor.draft.body.isEmpty)
        workspace.run(.fold)
        workspace.run(.reply)
        #expect(workspace.editor?.bodyView === body)
        #expect(body.handleHistory(redo))
        #expect(editor.draft.body == "Proofs")
        #expect(other.draft.body.isEmpty)
        #expect(body.delegate === coordinator)
    }

    private func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }
}
