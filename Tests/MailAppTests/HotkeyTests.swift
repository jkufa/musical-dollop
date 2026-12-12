import MailCore
import SwiftUI
import Testing
import WebKit

@testable import MailApp

@MainActor
@Suite(.serialized)
struct HotkeyTests {
    @Test func accountsSheetProtectsMailCommands() throws {
        let app = TestWindow()
        defer { app.close() }
        let accounts = AccountCenter()
        app.workspace.accounts = accounts
        try app.press(",", 43, .command)
        #expect(accounts.presented)
        let before = app.workspace.inbox.selected
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        #expect(app.workspace.inbox.selected == before)
        #expect(app.workspace.session.mail.lastDestination == nil)
        accounts.presented = false
        try app.press("e", 14)
        #expect(app.workspace.session.mail.lastDestination == .settled)
    }

    @Test(arguments: ["e", "E", "archive", "settle"])
    func settleFromPaletteAndUndo(term: String) throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("j", 38)
        try app.focus(WKWebView.self)
        try app.press("k", 40, .command)
        try app.press("e", 14)
        #expect(workspace.palette)
        #expect(workspace.inbox.selected?.id == 2)
        workspace.query = term
        try #require(workspace.results.first == .settle)
        try app.press("\r", 36)
        #expect(!workspace.palette)
        #expect(workspace.inbox.selected?.id == 3)
        #expect(workspace.session.mail.lastDestination == .settled)
        try app.press("z", 6, .command)
        #expect(workspace.inbox.selected?.id == 2)
        try app.press("e", 14)
        #expect(workspace.inbox.selected?.id == 3)
    }

    @Test func typeSettleInPaletteField() async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("k", 40, .command)
        try app.focusPalette()
        let input = try #require(app.window.firstResponder as? NSTextView)
        input.insertText("e", replacementRange: input.selectedRange())
        try #require(input.string == "e")
        for _ in 0..<10 where app.workspace.query.isEmpty { await Task.yield() }
        try #require(app.workspace.query == "e")
        #expect(app.workspace.results.first == .settle)
        #expect(app.workspace.inbox.selected?.id == 1)
        try app.press("\r", 36)
        #expect(app.workspace.inbox.selected?.id == 2)
    }

    @Test func moveLetterSearchesInPaletteAndOpensDirectlyInList() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("k", 40, .command)
        try app.press("v", 9)
        #expect(workspace.palette)
        #expect(workspace.step == nil)
        workspace.query = "v"
        #expect(workspace.results.first == .move)
        try app.press("\r", 36)
        #expect(workspace.step == .move)
        #expect(workspace.query.isEmpty)
        #expect(workspace.inbox.threads.count == 12)
        try app.press("\u{1b}", 53)
        try app.press("\u{1b}", 53)
        try app.focus(ConversationTable.self)
        try app.press("v", 9)
        #expect(workspace.step == .move)
    }

    @Test func paletteAllowsModifiedCommandsAndPreservesTextUndo() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("e", 14)
        try app.press("k", 40, .command)
        try app.press("z", 6, .command)
        #expect(app.workspace.inbox.threads.count == 11)
        #expect(app.workspace.palette)
        try app.press("r", 15, .command)
        #expect(!app.workspace.palette)
        #expect(app.workspace.editor != nil)
    }

    @Test func searchStaysInTheCurrentSpace() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("f", 3, .command)
        #expect(app.workspace.session.searching)
        app.workspace.filter("to:proofs@example.com")
        #expect(app.workspace.inbox.threads.count == 1)
        try app.press("2", 19, .command)
        #expect(!app.workspace.session.searching)
        #expect(app.workspace.session.mail.search.isEmpty)
        try app.press("1", 18, .command)
        #expect(app.workspace.session.mail.search == "to:proofs@example.com")
    }

    @Test func sidebarAcrossFocusTargets() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("s", 1, [.command, .option])
        #expect(!workspace.sidebar)
        try app.press("j", 38)
        #expect(workspace.inbox.selectedIndex == 1)
        try app.focus(WKWebView.self)
        try app.press("s", 1, [.command, .option])
        #expect(workspace.sidebar)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.press("s", 1, [.command, .option])
        #expect(!workspace.sidebar)
        #expect(workspace.editor != nil)
    }

    @Test func zenIsExplicitAndRestoresLayout() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("\r", 36)
        #expect(!workspace.zen)
        try app.press("s", 1, [.option, .command])
        try app.press("z", 6, [.option, .command])
        #expect(workspace.zen)
        try app.press("\u{1b}", 53)
        #expect(!workspace.zen)
        #expect(!workspace.sidebar)
        try app.press("z", 6, [.option, .command])
        try app.press("s", 1, [.option, .command])
        #expect(!workspace.zen)
        #expect(workspace.sidebar)
        #expect(workspace.inbox.selectedIndex == 0)
    }

    @Test func jumpAndCycleWithoutSidebar() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("s", 1, [.command, .option])
        try app.press("j", 38, .command)
        #expect(workspace.step == .jump)
        #expect(workspace.results.contains(.section(.projects)))
        #expect(!workspace.results.contains(.section(.receipts)))
        try app.press("\u{f701}", 125, .function)
        try app.press("\r", 36)
        #expect(workspace.mailbox == .unread)
        #expect(!workspace.palette)
        try app.press("\t", 48, [.control, .shift])
        #expect(workspace.mailbox == .inbox)
        try app.press("\t", 48, [.control, .shift])
        #expect(workspace.mailbox == .settled)
        try app.press("\t", 48, .control)
        #expect(workspace.mailbox == .inbox)
        #expect(!workspace.sidebar)
    }

    @Test func undoSettleSurvivesRowSelectionAndKeyboardNavigation() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        let deadline = try #require(workspace.session.visibleNotice?.expiresAt)
        let table = try #require(app.table)
        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        #expect(workspace.inbox.selected?.id == 5)
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        try app.press("k", 40)
        #expect(workspace.inbox.selected?.id == 4)
        #expect(workspace.session.visibleNotice?.expiresAt == deadline)
        try app.press("z", 6, .command)
        #expect(workspace.inbox.selected?.id == 1)
        #expect(workspace.session.visibleNotice == nil)
    }

    @Test func replyAndUndoSettle() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.press("2", 19, .command)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        let draft = try #require(workspace.editor)
        try app.press("e", 14)
        try app.press("j", 38)
        try app.press("\r", 36)
        #expect(workspace.editor === draft)
        #expect(workspace.inbox.selected?.id == 1)
        #expect(draft.bodyView.isContinuousSpellCheckingEnabled)
        try app.insert("Six works.")
        try app.press("\r", 36, .command)
        #expect(workspace.editor == nil)
        #expect(workspace.inbox.selected == nil)
        #expect(workspace.session.mail.lastDestination == .settled)
        #expect(workspace.session.outbox.map(\.id) == [draft.id])
        try app.press("z", 6, .command)
        #expect(workspace.inbox.selected?.id == 1)
        #expect(workspace.drafts.isEmpty)
        try app.press("1", 18, .command)
        #expect(workspace.inbox.threads.count == 12)
    }

    @Test func undoSendShortcutFindsTheReplyAfterNavigation() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you tomorrow.")
        let draft = try #require(workspace.editor?.draft)
        try app.press("\r", 36, .command)
        try app.press("\t", 48, .control)
        try app.press("2", 19, .command)
        #expect(!workspace.enabled(.undoSend))
        try app.press("u", 32, [.option, .command])
        #expect(workspace.editor == nil)
        try app.press("1", 18, .command)
        try app.press("u", 32, [.option, .command])
        #expect(workspace.editor?.draft == draft)
        #expect(workspace.inbox.selected?.id == draft.threadID)
        #expect(!workspace.enabled(.undoSend))
        workspace.process(now: .distantFuture)
        #expect(try workspace.database?.received(in: .work).isEmpty == true)
    }

    @Test func undoSendFromPaletteChoosesOnePendingMessage() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        for recipient in ["ari@example.com", "sam@example.com"] {
            workspace.run(.compose)
            workspace.editor?.draft.recipient = recipient
            workspace.editor?.draft.body = "Yes"
            workspace.send()
        }
        try app.press("k", 40, .command)
        workspace.query = "undo send"
        #expect(workspace.results == [.undoSend])
        try app.press("\r", 36)
        #expect(workspace.step == .undoSend)
        #expect(workspace.results.count == 2)
        workspace.query = "sam@"
        try app.press("\r", 36)
        #expect(!workspace.palette)
        #expect(workspace.editor?.draft.recipient == "sam@example.com")
        workspace.process(now: .distantFuture)
        #expect(try workspace.database?.received(in: .work).map(\.recipient) == ["ari@example.com"])
        #expect(!workspace.enabled(.undoSend))
    }

    @Test func replyFillsThePaneAndKeepsTheCaretInZen() async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, [.command, .shift])
        try app.focus(DraftText.BodyView.self)
        let editor = try #require(app.workspace.editor)
        #expect(editor.extraFields)
        let width = editor.bodyView.bounds.width
        #expect(width > 550)
        try app.insert("ac")
        editor.bodyView.setSelectedRange(NSRange(location: 1, length: 0))
        try app.press("z", 6, [.option, .command])
        #expect(app.workspace.zen)
        #expect(editor.bodyView.bounds.width > width)
        let deadline = ContinuousClock.now + .seconds(2)
        while editor.bodyView.bounds.width < app.host.bounds.width - 80 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            app.host.needsLayout = true
            app.host.layoutSubtreeIfNeeded()
        }
        #expect(editor.bodyView.bounds.width >= app.host.bounds.width - 80)
        #expect(app.window.firstResponder === editor.bodyView)
        try app.insert("b")
        #expect(editor.draft.body == "abc")
    }

    @Test func draftHistoryStaysInItsSpace() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("n", 45, .command)
        let work = try #require(app.workspace.editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Proofs")
        try app.press("2", 19, .command)
        try app.press("r", 15, .command)
        let personal = try #require(app.workspace.editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Dinner")
        try app.press("1", 18, .command)
        try app.focus(DraftText.BodyView.self)
        try app.press("z", 6, .command)
        #expect(work.draft.body.isEmpty)
        #expect(personal.draft.body == "Dinner")
        try app.press("Z", 6, [.command, .shift])
        #expect(work.draft.body == "Proofs")
    }

    @Test func guideOpensFromPaletteWithoutDispatchingMailActions() throws {
        let workspace = Workspace()
        workspace.showPalette()
        workspace.query = "command guide"
        #expect(workspace.results == [.guide])
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                context: nil, characters: "/", charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44))
        #expect(workspace.handleKey(event, editing: true))
        #expect(workspace.guidePresented)
        #expect(!workspace.palette)
        #expect(workspace.inbox.selected?.id == 1)
    }

    @Test func searchFocusCannotSendAnOpenReply() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Still writing.")
        try app.press("f", 3, .command)
        try app.focusPalette()
        try app.press("\r", 36, .command)
        #expect(app.workspace.session.outbox.isEmpty)
        #expect(app.workspace.editor?.draft.body == "Still writing.")
        let request = app.workspace.session.searchRequest
        try app.press("f", 3, .command)
        #expect(app.workspace.session.searchRequest > request)
    }

    @Test func keyboardCyclesThroughAllWorkSections() throws {
        let app = TestWindow()
        defer { app.close() }
        let table = try #require(app.table)
        for section in app.workspace.space.sections.dropFirst() {
            try app.press("\t", 48, .control)
            #expect(app.workspace.mailbox == section)
            #expect(app.table === table)
            #expect(table.isEnabled != section.isCollection)
        }
        try app.press("\t", 48, .control)
        #expect(app.workspace.mailbox == .inbox)
    }

    @Test func paletteNavigatesPastVisibleRowsWithDuplicateDraftTitles() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        let drafts = (0..<24).map { _ in
            var draft = Draft(space: .work)
            draft.body = "Identical title"
            return workspace.library.start(draft)
        }
        try app.press("k", 40, .command)
        try app.focusPalette()
        let input = try #require(app.window.firstResponder as? NSTextView)
        input.insertText("identical", replacementRange: input.selectedRange())
        for _ in 0..<10 where workspace.query.isEmpty { await Task.yield() }
        try #require(workspace.query == "identical")
        #expect(workspace.results == drafts.reversed().map { .resume($0.id) })
        for _ in 0..<16 { try app.press("\u{f701}", 125) }
        #expect(workspace.highlight == 16)
        #expect(app.window.firstResponder === input)
        try app.press("\u{f700}", 126)
        try app.press("\r", 36)
        #expect(workspace.editor === drafts[8])
        #expect(!workspace.palette)
    }

    @Test func paletteAndEditorKeepTheirOwnShortcuts() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Proofs")
        try app.press("\u{1b}", 53)
        #expect(app.workspace.editor == nil)
        try app.press("j", 38, .command)
        app.workspace.query = "draft"
        try app.press("\r", 36)
        #expect(app.workspace.mailbox == .drafts)
        try app.press("\r", 36)
        #expect(app.workspace.editor?.draft.body == "Proofs")
        #expect(!app.workspace.palette)
    }

    @Test func snoozeFromPaletteKeepsTheNextThreadSelected() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("k", 40, .command)
        app.workspace.query = "snooze"
        try app.press("\r", 36)
        #expect(app.workspace.step == .snooze)
        try app.press("\r", 36)
        #expect(app.workspace.session.reminders.count == 1)
        #expect(app.workspace.inbox.selected?.id == 2)
        app.workspace.process(now: .distantFuture)
        #expect(app.workspace.inbox.selected?.id == 2)
        #expect(app.workspace.inbox.threads.count == 12)
    }

    @Test func schedulingIsSeparateFromSettling() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you then.")
        try app.press("S", 1, [.command, .shift])
        #expect(app.workspace.step == .schedule)
        try app.press("\r", 36)
        #expect(app.workspace.editor == nil)
        #expect(app.workspace.inbox.selected?.id == 1)
        #expect(app.workspace.session.mail.lastDestination == nil)
    }

    @Test func toastsKeepTheReaderAndEditorInPlace() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.press("j", 38)
        try app.focus(WKWebView.self)
        let webView = try #require(app.window.firstResponder as? WKWebView)
        let frame = webView.convert(webView.bounds, to: app.host)
        workspace.run(.followUp)
        workspace.run(.later)
        app.host.layoutSubtreeIfNeeded()
        #expect(workspace.session.visibleNotice != nil)
        #expect(webView.convert(webView.bounds, to: app.host) == frame)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Draft")
        let body = try #require(workspace.editor?.bodyView)
        let editorFrame = body.convert(body.bounds, to: app.host)
        workspace.run(.failure)
        app.host.layoutSubtreeIfNeeded()
        #expect(workspace.session.visibleNotice?.isError == true)
        #expect(body.convert(body.bounds, to: app.host) == editorFrame)
        #expect(app.window.firstResponder === body)
    }

    @Test func densitySamplesAndPaletteShortcuts() async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("D", 2, [.command, .shift])
        #expect(app.workspace.density == .compact)
        try app.press("L", 37, [.command, .shift])
        await app.workspace.session.sampleTask?.value
        app.host.layoutSubtreeIfNeeded()
        #expect(app.workspace.inbox.threads.count == 10_000)
        try app.press("k", 40, .command)
        #expect(app.workspace.palette)
        try app.press("\u{1b}", 53)
        #expect(!app.workspace.palette)
        try app.press("e", 14)
        #expect(app.workspace.inbox.selected?.id == 2)
        try app.press("v", 9)
        #expect(app.workspace.step == .move)
    }
}

@MainActor
final class TestWindow {
    let workspace = Workspace()
    let window: NSWindow
    let host: NSHostingView<MailWindow>

    init() {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 720), styleMask: .titled,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: MailWindow(workspace: workspace))
        window.contentView = host
        #expect(!window.isVisible)
        host.layoutSubtreeIfNeeded()
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func focus<ViewType: NSView>(_ type: ViewType.Type) throws {
        let target = try #require(find(type, in: host))
        try #require(window.makeFirstResponder(target))
        try #require(window.firstResponder === target)
    }

    private func find<ViewType: NSView>(_ type: ViewType.Type, in view: NSView) -> ViewType? {
        if let target = view as? ViewType { return target }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    var table: ConversationTable? { find(ConversationTable.self, in: host) }

    func focusPalette() throws {
        func editable(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { editable(in: $0) }.first
        }
        let field = try #require(editable(in: host))
        field.selectText(nil)
        try #require(window.firstResponder is NSTextView)
    }

    func insert(_ text: String) throws {
        let editor = try #require(window.firstResponder as? DraftText.BodyView)
        editor.insertText(text, replacementRange: editor.selectedRange())
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
        try #require(event.window === window)
        NSApplication.shared.sendEvent(event)
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }
}
