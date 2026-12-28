import AppKit
import MailCore
import Testing

@testable import MailApp

extension HotkeyTests {
    enum Opener: CaseIterable { case shortcut, toolbar, palette }

    @Test(arguments: Opener.allCases, [false, true])
    func undoWaitsForTheOpeningSearch(opener: Opener, laidOut: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.settleFirstThread()
        switch opener {
        case .shortcut: try app.sendKey("f", 3, .command)
        case .toolbar:
            app.workspace.run(.search)
            if laidOut { RunLoop.letSwiftUIApplyPendingState() }
        case .palette:
            try app.press("k", 40, .command)
            app.workspace.query = "search mail"
            try app.sendKey("\r", 36)
        }
        if laidOut { app.host.layoutSubtreeIfNeeded() }
        for _ in 0..<2 {
            try app.sendKey("z", 6, .command)
            #expect(app.workspace.session.mail.lastFiled == 1)
        }
        try app.typeKey("e", 14)
        await app.settle()
        #expect(app.workspace.session.searchText == "e" && app.workspace.session.mail.lastFiled == 1)

        try app.press("\u{1b}", 53)
        await app.settle()
        try app.press("z", 6, .command)
        #expect(app.workspace.session.mail.lastFiled == nil && app.workspace.inbox.selected?.id == 1)
    }

    @Test(arguments: [false, true])
    func theFirstLetterAfterToolbarSearchDoesNotSettleMail(laidOut: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let workspace = app.workspace
        let selected = try #require(workspace.inbox.selected?.id)
        workspace.run(.search)
        if laidOut { app.host.layoutSubtreeIfNeeded() }
        try app.typeKey("e", 14)
        await app.settle()
        #expect(workspace.session.searchText == "e")
        #expect(workspace.inbox.selected?.id == selected && workspace.session.mail.lastFiled == nil)
    }

    @Test func theFirstLetterAfterToolbarSearchLeavesTheReplyIntact() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        editor.bodyView.isAutomaticSpellingCorrectionEnabled = false
        try app.focus(DraftText.BodyView.self)
        try app.insert("Six works.")
        let caret = editor.bodyView.selectedRange()
        app.workspace.run(.search)
        try app.typeKey("a", 0)
        await app.settle()
        #expect(app.workspace.session.searchText == "a")
        #expect(editor.draft.body == "Six works." && editor.bodyView.selectedRange() == caret)
    }

    @Test(arguments: [("F", UInt16(3)), ("A", 0)], [false, true])
    func openingSearchProtectsMailFromEditingShortcuts(key: (String, UInt16), toolbar: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let workspace = app.workspace
        let selected = try #require(workspace.inbox.selected)
        let message = workspace.session.mail.focusRow(for: selected).message
        try #require(workspace.session.mail.isInFocus(thread: selected.id, message: message.id))
        if toolbar {
            workspace.run(.search)
        } else {
            try app.sendKey("f", 3, .command)
        }
        try app.sendKey(key.0, key.1, [.command, .shift])
        #expect(!workspace.palette && workspace.searchOpen)
        #expect(workspace.session.mail.isInFocus(thread: selected.id, message: message.id))
        try app.typeKey("a", 0)
        await app.settle()
        #expect(workspace.session.searchText == "a" && workspace.inbox.selected?.id == selected.id)
    }

    @Test(arguments: [("n", UInt16(45)), ("r", 15)], [false, true])
    func undoWaitsForTheOpeningDraft(key: (String, UInt16), laidOut: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.settleFirstThread()
        try app.sendKey(key.0, key.1, .command)
        app.workspace.editor?.bodyView.isAutomaticSpellingCorrectionEnabled = false
        if laidOut { app.host.layoutSubtreeIfNeeded() }
        try app.sendKey("z", 6, .command)
        try app.typeKey("e", 14)
        await app.settle()
        let editor = try #require(app.workspace.editor)
        #expect(app.workspace.session.mail.lastFiled == 1)
        #expect((key.0 == "n" ? editor.draft.recipient : editor.draft.body) == "e")
        try app.press("\u{1b}", 53)
        await app.settle()
        try app.press("z", 6, .command)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func undoAfterOpeningSearchLeavesTheReplyTextAlone() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.press("r", 15, .command)
        let body = try #require(app.workspace.editor?.bodyView)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Six works.")
        try app.sendKey("f", 3, .command)
        try app.sendKey("z", 6, .command)
        await app.settle()
        #expect(body.string == "Six works." && app.workspace.searchOpen)
    }

    @Test(arguments: [false, true])
    func undoReachesFilingWhenAnOpenSearchIsNotTheFocus(readingMessage: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.settleFirstThread()
        try app.press("f", 3, .command)
        await app.settle()
        try #require((app.window.firstResponder as? NSTextView)?.isFieldEditor == true)
        if readingMessage { try app.focus(MessageWebView.self) } else { try app.focus(ConversationTable.self) }
        try app.press("z", 6, .command)
        #expect(app.workspace.session.mail.lastFiled == nil && app.workspace.searchOpen)
    }
}

extension TestWindow {
    fileprivate func settleFirstThread() throws {
        window.activate()
        try focus(ConversationTable.self)
        try press("e", 14)
        try #require(workspace.session.mail.lastFiled == 1)
    }

    @discardableResult
    fileprivate func sendKey(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
        NSApp.sendEvent(event)
        return event
    }

    fileprivate func typeKey(_ key: String, _ code: UInt16) throws {
        window.sendEvent(try sendKey(key, code))
    }
}
