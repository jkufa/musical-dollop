import AppKit
import MailCore
import Testing

@testable import MailApp

extension HotkeyTests {
    @Test func holdingCommandKTogglesThePaletteOnce() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        for showing in [true, false, true] {
            try app.hold("k", 40, .command)
            #expect(app.workspace.palette == showing)
        }
        #expect(app.workspace.inbox.selectedIndex == 0)
    }

    @Test func holdingEscapeDismissesOneLayerPerPress() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.press("z", 6, [.option, .command])
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you then.")
        try app.press("S", 1, [.command, .shift])
        try #require(workspace.step == .schedule)
        try app.hold("\u{1b}", 53)
        #expect(workspace.palette && workspace.step == nil)
        try app.hold("\u{1b}", 53)
        #expect(!workspace.palette && workspace.editor?.draft.body == "See you then.")
        try app.hold("\u{1b}", 53)
        #expect(workspace.editor == nil && workspace.zen)
        try app.hold("\u{1b}", 53)
        #expect(!workspace.zen && workspace.inbox.selectedIndex == 0)
    }

    @Test func holdingEscapeInThePaletteNeverReachesTheSearchBehindIt() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("f", 3, .command)
        try app.focusPalette()
        try app.press("k", 40, .command)
        try app.press("\u{1b}", 53)
        try #require(!app.workspace.palette && app.window.firstResponder is NSTextView)
        #expect(app.workspace.handleKey(try key("\u{1b}", 53, repeating: true), editing: true))
        #expect(!app.workspace.handleKey(try key("\u{1b}", 53), editing: true))
    }

    @Test(arguments: [false, true])
    func escapeThatEndsACompositionKeepsTheSurfaceOpen(palette: Bool) throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        if palette {
            try app.press("k", 40, .command)
            try app.focusPalette()
        }
        let text = try #require(app.window.firstResponder as? NSTextView)
        text.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0), replacementRange: text.selectedRange())
        try app.press("\u{1b}", 53)
        #expect(text.hasMarkedText() && workspace.palette == palette && workspace.editor != nil)
        text.unmarkText()
        try app.press("\u{1b}", 53, repeating: true)
        #expect(workspace.palette == palette && workspace.editor != nil)
        try app.press("\u{1b}", 53)
        #expect(!workspace.palette && (workspace.editor != nil) == palette)
    }

    @Test func heldKeysStillNavigateAndType() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.hold("\u{f701}", 125)
        #expect(app.workspace.inbox.selectedIndex == 4)
        try app.press("k", 40, .command)
        try app.hold("\u{f701}", 125)
        #expect(app.workspace.highlight == 4)
        for (text, code) in [("k", UInt16(40)), ("a", 0), ("\u{7f}", 51)] {
            #expect(!app.workspace.handleKey(try key(text, code, repeating: true), editing: true))
        }
    }

    @Test(arguments: [0, 1, 3], [false, true])
    func thePaletteTakesTheFirstKey(reopenings: Int, beforeLayout: Bool) async throws {
        for replying in [false, true] {
            let app = TestWindow()
            defer { app.close() }
            app.window.activate()
            try app.focus(ConversationTable.self)
            let send = beforeLayout ? app.queue : app.pressAndLayOut
            if replying { try send("r", 15, .command) }
            for _ in 0..<reopenings {
                try send("k", 40, .command)
                try send("\u{1b}", 53, [])
            }
            try send("k", 40, .command)
            for (letter, code) in [("z", UInt16(6)), ("e", 14), ("n", 45)] { try app.type(letter, code) }
            #expect(app.workspace.query == "zen" && app.workspace.results.first == .zen)
            #expect(app.workspace.palette && app.workspace.inbox.selectedIndex == 0)
            let body = app.workspace.editor?.bodyView
            #expect((body != nil) == replying && body?.string.isEmpty != false)
            try app.press("\u{1b}", 53)
            try await app.wait { app.window.firstResponder === (body ?? app.table) }
        }
    }

    @Test func closingThePaletteReturnsToTheSearchAndItsSelection() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.press("f", 3, .command)
        try await app.wait { app.window.firstResponder is NSTextView }
        for (letter, code) in [("a", UInt16(0)), ("b", 11), ("c", 8)] { try app.type(letter, code) }
        let search = try #require(app.window.firstResponder as? NSTextView)
        search.setSelectedRange(NSRange(location: 1, length: 1))
        try app.press("k", 40, .command)
        try app.type("z", 6)
        try #require(app.workspace.query == "z")
        try app.press("\u{1b}", 53)
        try app.type("x", 7)
        #expect(app.workspace.session.searchText == "axc" && app.workspace.query.isEmpty)
    }

    @Test func compositionStaysOutOfTheQueryUntilItIsCommitted() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.press("k", 40, .command)
        let input = try #require(app.window.firstResponder as? NSTextView)
        let end = NSRange(location: NSNotFound, length: 0)
        input.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
        app.workspace.moveHighlight(by: 1)
        app.layOut()
        #expect(input.hasMarkedText() && input.string == "か" && app.workspace.query.isEmpty)
        input.insertText("缶", replacementRange: end)
        #expect(app.workspace.query == "缶")
        input.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
        app.workspace.run(.move)
        app.layOut()
        try app.type("p", 35)
        #expect(app.workspace.step == .move && app.workspace.query == "p")
    }

    @Test func thePaletteLeavesMovedFocusAloneUntilTheNextStep() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.press("k", 40, .command)
        try #require(app.window.firstResponder is NSTextView && app.window.makeFirstResponder(app.host))
        app.workspace.query = "mo"
        app.layOut()
        #expect(app.window.firstResponder === app.host)
        app.workspace.run(.move)
        app.layOut()
        try app.type("p", 35)
        #expect(app.workspace.query == "p")
    }

    @Test(arguments: [MailCommand.compose, .search, .section(.drafts)], [false, true])
    func aFieldStillOpeningWaitsForThePalette(opening: MailCommand, beforeLayout: Bool) async throws {
        for reopenings in [0, 1] {
            let app = TestWindow()
            defer { app.close() }
            let workspace = app.workspace
            app.window.activate()
            try app.focus(ConversationTable.self)
            if case .section = opening { workspace.run(opening) }
            await app.settle()
            func behind() -> String? {
                switch opening {
                case .compose: workspace.editor?.draft.recipient
                case .search: workspace.session.searchText
                default: workspace.session.collectionSearch
                }
            }
            let send = beforeLayout ? app.queue : app.pressAndLayOut
            let (letter, code): (String, UInt16) = opening == .compose ? ("n", 45) : ("f", 3)
            try send(letter, code, .command)
            for _ in 0..<reopenings {
                try send("k", 40, .command)
                try send("\u{1b}", 53, [])
            }
            try send("k", 40, .command)
            try app.type("z", 6)
            await app.settle()
            for (letter, code) in [("e", UInt16(14)), ("n", 45)] { try app.type(letter, code) }
            #expect(workspace.query == "zen" && behind()?.isEmpty == true)
            try app.press("\u{1b}", 53)
            try await app.wait { app.window.firstResponder is NSTextView }
            try app.type("x", 7)
            #expect(behind() == "x" && workspace.query.isEmpty)
        }
    }

    @Test(arguments: [("n", UInt16(45)), ("r", 15), ("f", 3)])
    func aCommandFromThePaletteOutranksTheFieldBehindIt(letter: String, code: UInt16) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.press(letter, code, .command)
        try app.press("k", 40, .command)
        workspace.run(letter == "f" ? .compose : .search)
        app.layOut()
        try await app.wait { app.window.firstResponder is NSTextView }
        await app.settle()
        try app.type("x", 7)
        #expect(workspace.session.searchText == (letter == "f" ? "" : "x"))
        #expect(letter != "f" || workspace.editor?.draft.recipient == "x")
    }

    @Test(arguments: [MailCommand.search, .compose, .section(.drafts)], [false, true])
    func theFirstKeyGoesToTheFieldThatIsOpening(opening: MailCommand, beforeLayout: Bool) async throws {
        for presses in opening == .compose ? [1] : [1, 2] {
            let app = TestWindow()
            defer { app.close() }
            let workspace = app.workspace
            app.window.activate()
            try app.focus(ConversationTable.self)
            if case .section = opening { workspace.run(opening) }
            await app.settle()
            let (letter, code): (String, UInt16) = opening == .compose ? ("n", 45) : ("f", 3)
            let send = beforeLayout ? app.queue : app.pressAndLayOut
            for _ in 0..<presses { try send(letter, code, .command) }
            try app.type("e", 14)
            app.layOut()
            #expect((app.window.firstResponder as? NSTextView)?.string == "e")
            try app.type("n", 45)
            await app.settle()
            let typed =
                switch opening {
                case .compose: workspace.editor?.draft.recipient
                case .search: workspace.session.searchText
                default: workspace.session.collectionSearch
                }
            #expect(typed == "en", "Shortcut count \(presses)")
            #expect(workspace.session.mail.lastFiled == nil)
        }
    }

    @Test(arguments: [false, true])
    func theFirstKeyGoesToTheReplyAtItsCaret(beforeLayout: Bool) throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you.")
        let body = try #require(app.workspace.editor?.bodyView)
        let caret = NSRange(location: 3, length: 0)
        body.setSelectedRange(caret)
        try app.press("\u{1b}", 53)
        try app.focus(ConversationTable.self)
        try (beforeLayout ? app.queue : app.pressAndLayOut)("r", 15, .command)
        try app.queue("e", 14, [])
        #expect(app.window.firstResponder === body && body.selectedRange() == caret)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func openingAFieldKeepsNavigationAndMovedFocus() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("n", 45, .command)
        try app.type("\t", 48)
        try app.type("s", 1)
        await app.settle()
        #expect(workspace.editor?.draft.subject == "s" && workspace.editor?.draft.recipient.isEmpty == true)
        try app.press("\u{1b}", 53)
        try app.press("f", 3, .command)
        try await app.wait { app.window.firstResponder is NSTextView }
        await app.settle()
        try app.focus(ConversationTable.self)
        await app.settle()
        try app.type("e", 14)
        #expect(app.window.firstResponder === app.table && workspace.session.searchText.isEmpty)
        #expect(workspace.session.mail.lastFiled != nil)
    }

    @Test(
        arguments: [false, true],
        [(false, 0), (false, 1), (false, 2), (true, 0), (true, 1), (true, 2), (true, 3), (true, 4)])
    func laterTypingStaysWhereFastTabsLeftIt(
        besideReply: Bool, stop: (copies: Bool, tabs: Int)
    ) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        if besideReply { try app.queue("r", 15, .command) }
        try app.queue("n", 45, .command)
        let message = try #require(workspace.editor)
        message.extraFields = stop.copies
        for _ in 0..<stop.tabs { try app.type("\t", 48) }
        try app.type("e", 14)
        await app.settle()

        let fields: [KeyPath<Draft, String>] =
            [\.recipient] + (stop.copies ? [\.copies, \.blindCopies] : []) + [\.subject, \.body]
        #expect(message.draft[keyPath: fields[stop.tabs]] == "e" && app.accessibilityFocusedText == "e")
        try app.type("n", 45)
        await app.settle()
        #expect(fields.map { message.draft[keyPath: $0] } == fields.indices.map { $0 == stop.tabs ? "en" : "" })
        #expect(app.accessibilityFocusedText == "en")
        #expect(message.editingHeader == (stop.tabs < fields.count - 1))
        #expect(workspace.editor === message && !workspace.palette)
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.outbox.isEmpty)
    }

    enum ComposerOrigin: CaseIterable { case inbox, reply, search, drafts }

    @Test(arguments: ComposerOrigin.allCases, [false, true])
    func typingImmediatelyAfterTheNewMessageCommand(origin: ComposerOrigin, tab: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        let workspace = app.workspace
        var command = MailCommand.compose
        switch origin {
        case .inbox: break
        case .reply: try app.queue("r", 15, .command)
        case .search:
            try app.press("f", 3, .command)
            await app.settle()
            try app.typeInSearch("Ari")
            await app.settle()
        case .drafts:
            workspace.run(.compose)
            let draft = try #require(workspace.editor)
            draft.draft.body = "Saved"
            workspace.run(.fold)
            workspace.choose(.drafts)
            await app.settle()
            command = .resume(draft.id)
        }
        workspace.run(command)
        let editor = try #require(app.workspace.editor)
        if tab { try app.type("\t", 48) }
        try app.type("e", 14)
        await app.settle()
        #expect(app.accessibilityFocusedText == "e")
        try app.type("n", 45)
        await app.settle()
        #expect(editor.draft.recipient == (tab ? "" : "en"))
        #expect(editor.draft.subject == (tab ? "en" : ""))
        #expect(editor.draft.body == (origin == .drafts ? "Saved" : ""))
        #expect(workspace.editor === editor && app.accessibilityFocusedText == "en")
        #expect(workspace.session.searchText == (origin == .search ? "Ari" : ""))
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.outbox.isEmpty)
    }

    @Test func aClickInTheFocusedListTakesPriorityOverOpeningSearch() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        let table = try #require(app.table)
        try app.queue("f", 3, .command)
        let row = table.convert(table.rect(ofRow: 1), to: app.host)
        let point = CGPoint(x: row.midX, y: row.midY)
        let down = try app.mouse(.leftMouseDown, at: point)
        app.window.releaseForTracking = try app.mouse(.leftMouseUp, at: point)
        _ = try #require(app.keyMonitor).filter(down)
        table.mouseDown(with: down)
        app.window.releaseForTracking = nil
        await app.settle()
        try #require(table.selectedRow == 1)
        #expect(app.window.firstResponder === table)
        try app.type("j", 38)
        await app.settle()
        #expect(table.selectedRow == 2 && app.workspace.session.searchText.isEmpty)
    }

    @Test func laterTypingStaysInToAfterAFastShiftTab() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("n", 45, .command)
        try app.type("\t", 48)
        try app.type("s", 1)
        try app.type("\u{19}", 48, .shift)
        try app.type("e", 14)
        await app.settle()
        try app.type("n", 45)
        #expect(app.workspace.editor?.draft.recipient == "en" && app.workspace.editor?.draft.subject == "s")
        #expect(app.accessibilityFocusedText == "en")
    }

    @Test func anOpeningSearchLetsAFastTabLeave() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("f", 3, .command)
        try app.type("\t", 48)
        let reached = try #require(app.window.firstResponder)
        await app.settle()
        #expect(app.window.firstResponder === reached)
    }

    @Test(arguments: [false, true], [false, true])
    func searchKeepsItsKeysWhileTheFiledRowMoves(reduceMotion: Bool, beforeLayout: Bool) async throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        let session = app.workspace.session
        app.window.activate()
        try app.focus(ConversationTable.self)
        let first = try #require(app.workspace.inbox.selected?.id)
        let send = beforeLayout ? app.queue : app.pressAndLayOut
        try send("e", 14, [])
        #expect(session.mail.lastFiled == first)
        try send("f", 3, .command)
        for (letter, code) in [("e", UInt16(14)), ("k", 40), ("j", 38)] { try app.type(letter, code) }
        await app.settle()
        #expect(session.searchText == "ekj" && session.mail.lastFiled == first)
    }

    @Test(arguments: [false, true], [false, true])
    func searchFromZenNeverFilesMail(searching: Bool, beforeLayout: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.activate()
        try app.focus(ConversationTable.self)
        if searching {
            workspace.run(.search)
            app.layOut()
            await app.settle()
        }
        workspace.run(.zen)
        app.layOut()
        await app.settle()
        try (beforeLayout ? app.queue : app.pressAndLayOut)("f", 3, .command)
        try app.type("e", 14)
        await app.settle()
        try app.type("e", 14)
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.searchText == "ee")
    }

    @Test(arguments: [("f", UInt16(3)), ("n", 45), ("r", 15)], [("f", UInt16(3)), ("n", 45), ("r", 15)])
    func theFirstKeyNeverFilesMailBetweenTwoOpenings(first: (String, UInt16), second: (String, UInt16)) throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue(first.0, first.1, .command)
        try app.queue(second.0, second.1, .command)
        try app.queue("e", 14, [])
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test(arguments: [true, false])
    func typingStaysInTheLastFieldOpened(searchLast: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.activate()
        try app.focus(ConversationTable.self)
        let search = ("f", UInt16(3))
        let compose = ("n", UInt16(45))
        for (letter, code) in searchLast ? [compose, search] : [search, compose] {
            try app.queue(letter, code, .command)
        }
        for (letter, code) in [("z", UInt16(6)), ("e", 14), ("n", 45)] {
            try app.type(letter, code)
            await app.settle()
        }
        let typed = searchLast ? workspace.session.searchText : workspace.editor?.draft.recipient
        #expect(typed == "zen")
        #expect(workspace.session.mail.lastFiled == nil)
    }

    @Test func searchingRightAfterFoldingANewDraftKeepsTheFirstLetter() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("n", 45, .command)
        try app.type("\t", 48)
        try app.type("s", 1)
        try app.press("\u{1b}", 53)
        try app.press("f", 3, .command)
        await app.settle()
        try app.type("e", 14)
        #expect(app.workspace.session.searchText == "e")
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func aClickEndsTheWaitForAnOpeningField() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("f", 3, .command)
        NSApp.sendEvent(try app.mouse(.leftMouseDown, at: NSPoint(x: 300, y: 300)))
        try app.type("e", 14)
        #expect(app.workspace.session.mail.lastFiled != nil && app.workspace.session.searchText.isEmpty)
    }

    @Test func theFirstKeyAfterTheReplyButtonGoesToTheReply() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        app.workspace.run(.reply)
        app.layOut()
        let body = try #require(app.workspace.editor?.bodyView)
        try #require(app.window.firstResponder !== body)
        try app.queue("e", 14, [])
        #expect(app.window.firstResponder === body)
    }

    @Test(arguments: [false, true], [false, true])
    func leavingSearchForAnotherSectionFreesTheKeys(jumping: Bool, settling: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.activate()
        for subject in ["One", "Two"] {
            workspace.run(.compose)
            workspace.editor?.draft.subject = subject
            workspace.run(.fold)
        }
        app.layOut()
        try app.focus(ConversationTable.self)
        try app.press("f", 3, .command)
        if settling { await app.settle() }
        if jumping {
            try app.press("j", 38, .command)
            workspace.query = "Drafts"
            try app.press("\r", 36)
        } else {
            for _ in 0..<2 { try app.press("\t", 48, .control) }
        }
        if settling { await app.settle() }
        try #require(workspace.mailbox == .drafts && workspace.rowCount == 2)
        try app.press("j", 38)
        #expect(workspace.selectedIndex == 1)
        try app.press("\r", 36)
        #expect(workspace.editor != nil)
    }

    @Test func searchStillGetsTheFirstKeyAfterVisitingDrafts() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("f", 3, .command)
        for flags in [NSEvent.ModifierFlags.control, .control, [.control, .shift], [.control, .shift]] {
            try app.queue("\t", 48, flags)
        }
        try app.type("e", 14)
        await app.settle()
        #expect(app.workspace.mailbox == .inbox && app.workspace.session.searchText == "e")
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func aReplyThatLosesFocusFreesTheKeys() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.press("r", 15, .command)
        await app.settle()
        try #require(app.window.firstResponder === app.workspace.editor?.bodyView)
        app.window.makeFirstResponder(nil)
        try app.queue("j", 38, [])
        #expect(app.workspace.inbox.selectedIndex == 1)
    }

    @Test func openingAFieldLeavesCompositionAlone() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.press("f", 3, .command)
        try app.queue("k", 40, [])
        let search = try #require(app.window.firstResponder as? NSTextView)
        search.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0), replacementRange: search.selectedRange())
        await app.settle()
        #expect(app.window.firstResponder === search && search.hasMarkedText() && search.string == "か")
        app.workspace.run(.compose)
        try app.queue("a", 0, [])
        #expect(app.window.firstResponder === search && search.hasMarkedText())
    }

    @Test(arguments: [false, true], [false, true])
    func thePaletteKeepsFocusWhenZenHidesTheFocusedList(reduceMotion: Bool, searching: Bool) async throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        app.window.activate()
        if searching {
            try app.press("f", 3, .command)
            try app.focusPalette()
        } else {
            try app.focus(ConversationTable.self)
        }
        try app.queue("z", 6, [.option, .command])
        try app.queue("k", 40, .command)
        for (letter, code) in [("z", UInt16(6)), ("e", 14), ("n", 45)] { try app.type(letter, code) }
        #expect(app.workspace.zen && app.workspace.query == "zen")
        #expect((app.window.firstResponder as? NSTextView)?.delegate is PaletteField)
        try #require(app.window.makeFirstResponder(app.host))
        app.workspace.query = "mo"
        await app.settle()
        #expect(app.window.firstResponder === app.host)
        try app.press("\u{1b}", 53)
        try app.press("j", 38)
        #expect(app.workspace.inbox.selectedIndex == 1)
    }

    @Test(arguments: [0, 1, 3, 20], [0, 1, 3, 20])
    func thePaletteKeepsTypingThatFollowsZenAtAnySpeed(afterZen: Int, afterPalette: Int) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.queue("z", 6, [.option, .command])
        for _ in 0..<afterZen { await Task.yield() }
        try app.queue("k", 40, .command)
        for (letter, code) in [("z", UInt16(6)), ("e", 14), ("n", 45)] {
            for _ in 0..<afterPalette { await Task.yield() }
            try app.type(letter, code)
        }
        await app.settle()
        #expect(app.workspace.zen && app.workspace.palette && app.workspace.query == "zen")
        #expect(app.workspace.inbox.selectedIndex == 0 && app.workspace.session.mail.lastFiled == nil)
        try app.press("\u{1b}", 53)
        await app.settle()
        #expect(app.workspace.zen && !app.workspace.palette)
    }

    @Test(arguments: [false, true])
    func theScrimCatchesAClickOnItsFirstFrame(reduceMotion: Bool) async throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        let table = try #require(app.table)
        let row = table.convert(table.rect(ofRow: 3), to: app.host)
        let point = CGPoint(x: row.minX + 40, y: row.midY)
        try #require(app.view(at: point)?.isDescendant(of: table) == true)
        try app.press("k", 40, .command)
        try #require(app.view(at: point) === app.host)
        try await app.click(at: point)
        #expect(!app.workspace.palette && app.workspace.inbox.selectedIndex == 0)
        try await app.wait { app.view(at: point)?.isDescendant(of: table) == true }
    }

    @Test func aFoldingReplyReopensOnTheFirstClick() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        let reader = try #require(app.host.hitTest(CGPoint(x: 900, y: 220))?.enclosingScrollView)
        let height = reader.bounds.height
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        try await app.waitForFocus(on: editor.bodyView)
        try app.insert("See you soon.")
        try await app.wait { height - reader.bounds.height > 200 }
        try app.press("\u{1b}", 53)
        try #require(app.workspace.folded === editor)
        let point = CGPoint(x: 900, y: app.host.bounds.maxY - 34)
        try await app.click(at: point)
        try #require(app.workspace.editor === editor)
        try await app.waitForFocus(on: editor.bodyView)
        #expect(editor.bodyView.string == "See you soon.")
    }

    @Test func theScrimHoldsStillUntilThePaletteCloses() async throws {
        let still = TestWindow(reduceMotion: true)
        defer { still.close() }
        let open = try still.backdrop()
        try still.press("k", 40, .command)
        let dimmed = try still.backdrop()
        try #require(dimmed != open)

        let app = TestWindow()
        defer { app.close() }
        try app.press("k", 40, .command)
        #expect(try app.backdrop() != dimmed)
        try await app.wait { try app.backdrop() == dimmed }
        app.workspace.query = "move"
        #expect(try app.backdrop() == dimmed)
        app.workspace.run(.move)
        #expect(try app.backdrop() == dimmed)
        try app.press("\u{1b}", 53)
        #expect(try app.workspace.palette && app.backdrop() == dimmed)
        try app.press("\u{1b}", 53)
        #expect(try app.backdrop() == open)
    }

    private func key(_ text: String, _ code: UInt16, repeating: Bool = false) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: repeating, keyCode: code))
    }
}

extension TestWindow {
    fileprivate func layOut() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    fileprivate var accessibilityFocusedText: String? {
        (window.accessibilityFocusedUIElement as? any NSAccessibilityProtocol)?.accessibilityValue() as? String
    }

    fileprivate func pressAndLayOut(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws {
        try press(key, code, flags)
    }

    fileprivate func queue(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws {
        NSApp.sendEvent(try event(key, code, flags))
    }

    fileprivate func view(at point: CGPoint) -> NSView? { host.hitTest(host.convert(point, to: host.superview)) }

    fileprivate func click(at point: CGPoint) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(try mouse(type, at: point))
            RunLoop.letSwiftUIApplyPendingState()
        }
        await settle()
    }

    fileprivate func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }

    func type(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try event(key, code, flags)
        NSApp.sendEvent(event)
        window.sendEvent(event)
    }

    private func event(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
    }

    fileprivate func hold(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        try press(key, code, flags)
        for _ in 0..<3 { try press(key, code, flags, repeating: true) }
    }

    fileprivate func wait(until ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
            layOut()
        }
        try #require(try ready())
    }

    fileprivate func backdrop() throws -> SampledColor {
        layOut()
        let sampleY = host.isFlipped ? host.bounds.height - 90 : 90
        let sample = CGRect(x: 98, y: sampleY - 2, width: 4, height: 4)
        return try SurfaceImage(host, in: sample).color(at: CGPoint(x: 2, y: 2))
    }
}
