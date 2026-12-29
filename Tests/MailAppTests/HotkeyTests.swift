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
        #expect(workspace.paletteOptions.map(\.title) == workspace.categoryNames + ["Uncategorized"])
        workspace.query = "Projects"
        try app.press("\r", 36)
        let thread = try #require(workspace.inbox.selected)
        #expect(thread.id == 1)
        #expect(workspace.session.mail.focusRow(for: thread).category == "Projects")
        #expect(workspace.session.mail.focusRow(for: thread).inFocus)
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        try app.focus(ConversationTable.self)
        try app.press("z", 6, .command)
        #expect(workspace.session.mail.focusRow(for: thread).category == nil)
        #expect(workspace.session.visibleNotice == nil)
    }

    @Test(arguments: [false, true])
    func earlierFocusPreviewKeepsKeyboardRepliesOnLatest(replyAll: Bool) throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        let thread = try #require(workspace.inbox.selected)
        try app.focus(ConversationTable.self)
        try app.press("F", 3, [.command, .shift])
        #expect(workspace.inbox.selected?.id == thread.id)
        let row = workspace.session.mail.focusRow(for: thread)
        #expect(row.message.id != thread.latest.id)
        #expect(row.newerCount == 2)
        #expect(row.message.address != workspace.sender)
        #expect(workspace.session.visibleNotice?.text.contains("earlier message") == true)
        try app.press("r", 15, replyAll ? [.command, .shift] : .command)
        try app.focus(DraftText.BodyView.self)
        let draft = try #require(workspace.editor?.draft)
        #expect(draft.recipient == thread.latest.address)
        #expect(draft.copies == (replyAll ? thread.latest.copies.joined(separator: ", ") : ""))
        try app.press("v", 9)
        try app.press("e", 14)
        try app.press("F", 3, [.command, .shift])
        #expect(!workspace.palette)
        #expect(workspace.session.mail.focusRow(for: thread) == row)
        #expect(workspace.session.mail.lastDestination == nil)
    }

    @Test func focusShortcutFollowsThePreviewAndPaletteOffersTheInverseInAllMail() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        let thread = try #require(workspace.inbox.selected)
        try app.press("F", 3, [.command, .shift])
        let earlier = workspace.session.mail.focusRow(for: thread).message
        try app.press("F", 3, [.command, .shift])
        #expect(!workspace.session.mail.isInFocus(thread: thread.id, message: earlier.id))
        try app.press("z", 6, .command)
        #expect(workspace.session.mail.focusRow(for: thread).message == earlier)
        try app.press("\t", 48, .control)
        workspace.select(thread.id)
        #expect(workspace.mailbox == .allMail)
        try app.press("k", 40, .command)
        workspace.query = "add to focus"
        #expect(workspace.results == [.toggleFocus])
        try app.press("\r", 36)
        #expect(workspace.session.mail.isInFocus(thread: thread.id, message: thread.latest.id))
        #expect(workspace.title(for: .toggleFocus) == "Remove from Focus")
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

    @Test(arguments: [
        [Mailbox.inbox, .drafts], [.drafts, .inbox], [.drafts, .outbox], [.inbox, .drafts, .inbox],
        [.inbox, .drafts, .outbox, .allMail],
    ])
    func searchKeepsFocusWhenTheSectionChangesWithIt(sections: [Mailbox]) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        workspace.choose(sections[0])
        await app.settle()
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("a")
        for section in sections.dropFirst() {
            workspace.choose(section)
            workspace.run(.search)
            await app.settle()
            let kept = section.isCollection ? "" : workspace.session.searchText
            #expect(try app.searchEditor().string == kept)
            #expect(try app.searchEditor().selectedRange().length == kept.count)
            try app.typeInSearch("b")
            await app.settle()
            #expect(try app.searchEditor().string == "b")
            #expect(workspace.session.collectionSearch == (section.isCollection ? "b" : nil))
            if !section.isCollection { #expect(workspace.session.searchText == "b") }
        }
    }

    @Test func eachSearchKeepsItsOwnQueryAndClosesWithEscape() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("proof")
        workspace.choose(.drafts)
        workspace.run(.search)
        await app.settle()
        try app.typeInSearch("gallery")
        #expect(workspace.session.mail.search == "proof" && workspace.session.collectionSearch == "gallery")
        try app.searchEditor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await app.settle()
        #expect(workspace.session.collectionSearch == nil && workspace.session.mail.search == "proof")
        #expect(!(app.window.firstResponder is NSTextView))

        workspace.choose(.inbox)
        workspace.run(.search)
        await app.settle()
        #expect(try app.searchEditor().string == "proof")
        try app.searchEditor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await app.settle()
        #expect(!workspace.session.searching && workspace.session.mail.search.isEmpty)
        #expect(!(app.window.firstResponder is NSTextView))
    }

    @Test(arguments: [Mailbox.drafts, .inbox])
    func aCompositionStaysOutOfTheNextSectionsSearch(start: Mailbox) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        workspace.choose(start)
        try app.press("f", 3, .command)
        await app.settle()
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        await app.settle()
        #expect(try app.searchEditor().hasMarkedText())
        workspace.choose(start == .inbox ? .drafts : .inbox)
        workspace.run(.search)
        await app.settle()
        let editor = try app.searchEditor()
        #expect(!editor.hasMarkedText() && editor.string.isEmpty)
        try app.typeInSearch("b")
        await app.settle()
        #expect((start == .inbox ? workspace.session.collectionSearch : workspace.session.searchText) == "b")
    }

    @Test func searchKeepsFocusWhenTheSpaceChangesWithIt() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("a")
        workspace.run(.space(.personal))
        workspace.run(.search)
        await app.settle()
        #expect(try app.searchEditor().string.isEmpty)
        try app.typeInSearch("b")
        #expect(workspace.personal.searchText == "b" && workspace.work.searchText == "a")
    }

    @Test func aCompositionStaysOutOfTheNextSpacesSearch() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.press("f", 3, .command)
        await app.settle()
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        workspace.run(.space(.personal))
        workspace.run(.search)
        await app.settle()
        let editor = try app.searchEditor()
        #expect(!editor.hasMarkedText() && editor.string.isEmpty && workspace.personal.searchText.isEmpty)
    }

    @Test func undoInSearchCannotBringBackAnotherSectionsQuery() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("proof")
        workspace.choose(.drafts)
        workspace.run(.search)
        await app.settle()
        try app.searchEditor().undoManager?.undo()
        await app.settle()
        #expect(try app.searchEditor().string.isEmpty && workspace.session.collectionSearch?.isEmpty == true)
        #expect(workspace.session.mail.search == "proof")
    }

    @Test func searchTakesFocusFromTheListInAnotherSpace() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.press("f", 3, .command)
        await app.settle()
        try app.focus(ConversationTable.self)
        await app.settle()
        workspace.run(.space(.personal))
        workspace.run(.search)
        await app.settle()
        try app.typeInSearch("b")
        #expect(workspace.personal.searchText == "b" && workspace.work.searchText.isEmpty)
    }

    @Test(arguments: ["", "to:proofs@example.com"], [false, true])
    func theFirstEscapeClosesSearchAndKeepsTheReply(query: String, settled: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        workspace.filter(query)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you soon.")
        await app.settle()
        let reply = try #require(workspace.editor)
        let caret = NSRange(location: 3, length: 0)
        reply.bodyView.setSelectedRange(caret)
        try app.press("f", 3, .command)
        if settled {
            await app.settle()
            try #require(try app.searchEditor().string == query)
        }
        try app.press("\u{1b}", 53)
        #expect(!workspace.session.searching && workspace.session.searchText.isEmpty)
        #expect(workspace.editor === reply && workspace.showsConversation)
        #expect(reply.draft.body == "See you soon." && reply.bodyView.selectedRange() == caret)
        try app.press("\u{1b}", 53, repeating: true)
        #expect(workspace.editor === reply)
        await app.settle()
        #expect(app.window.firstResponder === reply.bodyView)
        try app.press("\u{1b}", 53)
        #expect(workspace.editor == nil && workspace.folded === reply)
        #expect(reply.draft.body == "See you soon.")
    }

    private func writeReply(in app: TestWindow, caret: Int = 3) async throws -> DraftEditor {
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you soon.")
        await app.settle()
        let reply = try #require(app.workspace.editor)
        reply.bodyView.setSelectedRange(NSRange(location: caret, length: 0))
        return reply
    }

    @Test(arguments: [(12, false), (12, true), (1_000, false), (1_000, true)], ["", "a", "ar"])
    func writingContinuesAtTheCaretAfterSearch(mail: (count: Int, fromPalette: Bool), query: String) async throws {
        let app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: mail.count)))
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let source = try #require(workspace.inbox.selected?.id)
        let reply = try await writeReply(in: app)
        if mail.fromPalette {
            try app.press("k", 40, .command)
            workspace.query = "Search mail"
            try #require(workspace.results.first == .search)
            try app.press("\r", 36)
        } else {
            try app.press("f", 3, .command)
        }
        await app.settle()
        for letter in query { try app.typeInSearch(String(letter)) }
        await workspace.session.searchTask?.value
        await app.settle()
        #expect(workspace.session.mail.search == query && workspace.inbox.selected?.id == source)
        #expect(workspace.editor === reply)
        #expect(try app.searchEditor().string == query)
        try app.press("\u{1b}", 53)
        await app.settle()
        #expect(!workspace.session.searching && workspace.session.searchText.isEmpty)
        #expect(workspace.editor === reply && app.window.firstResponder === reply.bodyView)
        try app.insert("X")
        #expect(reply.draft.body == "SeeX you soon." && workspace.session.outbox.isEmpty)
        #expect(workspace.session.mail.lastFiled == nil)
    }

    @Test(arguments: [12, 1_000])
    func aResultWithoutTheSourceFoldsTheReplyIntact(count: Int) async throws {
        let app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: count)))
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let source = try #require(workspace.inbox.selected?.id)
        let reply = try await writeReply(in: app)
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("no such mail")
        await workspace.session.searchTask?.value
        await app.settle()
        #expect(workspace.inbox.selected == nil && workspace.editor == nil)
        try app.press("\u{1b}", 53)
        await app.settle()
        #expect(workspace.editor == nil && app.window.firstResponder !== reply.bodyView)
        workspace.select(source)
        try app.press("r", 15, .command)
        await app.settle()
        #expect(workspace.editor === reply && app.window.firstResponder === reply.bodyView)
        #expect(reply.draft.body == "See you soon." && reply.bodyView.selectedRange().location == 3)
    }

    @Test func escapeDuringASlowSearchCancelsItAndReturnsToTheReply() async throws {
        let app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: 1_000)))
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let reply = try await writeReply(in: app)
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("no such mail")
        let search = try #require(workspace.session.searchTask)
        try app.press("\u{1b}", 53)
        await search.value
        await app.settle()
        #expect(search.isCancelled && workspace.session.mail.search.isEmpty)
        #expect(workspace.editor === reply && app.window.firstResponder === reply.bodyView)
    }

    @Test(arguments: [12, 1_000])
    func closingSearchNeverReopensADraftAfterNavigation(count: Int) async throws {
        let app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: count)))
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let reply = try await writeReply(in: app)
        try app.press("f", 3, .command)
        await app.settle()
        try app.typeInSearch("a")
        workspace.run(.next)
        await workspace.session.searchTask?.value
        await app.settle()
        #expect(workspace.editor == nil && workspace.inbox.selected?.id != reply.threadID)
        workspace.run(.reply)
        let other = try #require(workspace.editor)
        try #require(other !== reply)
        workspace.closeSearch(returningFocus: true)
        #expect(app.window.firstResponder !== reply.bodyView && app.window.firstResponder !== other.bodyView)
        #expect(workspace.editor === other && reply.draft.body == "See you soon.")
    }

    @Test func closingSearchLeavesFocusOutsideTheBodyAlone() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let reply = try await writeReply(in: app)
        try app.focus(ConversationTable.self)
        try app.press("f", 3, .command)
        await app.settle()
        try app.press("\u{1b}", 53)
        await app.settle()
        #expect(workspace.editor === reply && app.window.firstResponder !== reply.bodyView)

        try app.focus(DraftText.BodyView.self)
        try app.press("f", 3, .command)
        await app.settle()
        try app.focus(ConversationTable.self)
        await app.settle()
        workspace.closeSearch(returningFocus: false)
        await app.settle()
        #expect(workspace.editor === reply && app.window.firstResponder === app.table)
    }

    @Test func aCompositionLeftInAClosedSearchReachesNeitherTheQueryNorTheReply() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        let reply = try await writeReply(in: app)
        try app.press("f", 3, .command)
        await app.settle()
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        try app.press("\u{1b}", 53)
        #expect(workspace.session.searching && workspace.editor === reply)
        workspace.closeSearch(returningFocus: true)
        await app.settle()
        #expect(!workspace.session.searching && workspace.session.searchText.isEmpty)
        #expect(app.window.firstResponder === reply.bodyView && reply.draft.body == "See you soon.")
    }

    @Test(arguments: [nil, "", "a"], [false, true])
    func aNewMessageTakesFocusOnItsOwn(query: String?, besideReply: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        let reply = besideReply ? try await writeReply(in: app) : nil
        if let query {
            try app.press("f", 3, .command)
            await app.settle()
            try app.typeInSearch(query)
        }
        workspace.run(.compose)
        await app.settle()
        let message = try #require(workspace.editor)
        #expect(message.threadID == nil && message.editingHeader)
        let recipient = try #require(FieldAnchor.field(for: .draft(message.id), in: app.host))
        #expect(!recipient.waiting && recipient.control.currentEditor() === app.window.firstResponder)
        app.window.sendEvent(try app.keyDown("x", 7))
        app.window.sendEvent(try app.keyDown("\t", 48))
        app.window.sendEvent(try app.keyDown("y", 16))
        await app.settle()
        #expect(message.draft.recipient == "x" && message.draft.subject == "y" && message.draft.body.isEmpty)
        #expect(workspace.session.searchText == query ?? "")
        #expect(reply == nil || reply?.draft.body == "See you soon.")
    }

    @Test(arguments: [false, true])
    func anOpeningMessageLeavesMovedFocusAndThePaletteAlone(palette: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        _ = try await writeReply(in: app)
        workspace.run(.compose)
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
        if palette { try app.press("k", 40, .command) } else { try app.focus(ConversationTable.self) }
        await app.settle()
        if palette {
            #expect((app.window.firstResponder as? NSTextView)?.delegate is PaletteField)
        } else {
            #expect(app.window.firstResponder === app.table)
        }
        #expect(workspace.editor?.editingHeader == false)
        guard palette else { return }
        try app.press("\u{1b}", 53)
        await app.settle()
        try app.type("e", 14)
        #expect(workspace.editor?.draft.recipient == "e" && workspace.session.mail.lastFiled == nil)
    }

    enum Opening: CaseIterable {
        case messageFromList, messageDuringReplySlide, reply
    }

    @Test(arguments: Opening.allCases, [(false, false), (false, true), (true, false), (true, true)])
    func fastTabsAndLettersStayInTheOpeningDraft(
        opening: Opening, options: (reduceMotion: Bool, copies: Bool)
    ) async throws {
        let app = TestWindow(reduceMotion: options.reduceMotion)
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        if opening == .messageDuringReplySlide { try app.press("r", 15, .command) }
        workspace.run(opening == .reply ? .reply : .compose)
        let editor = try #require(workspace.editor)
        editor.draft.recipient = ""
        editor.extraFields = options.copies
        await app.settle()

        let headers: [WritableKeyPath<Draft, String>] =
            [\.recipient] + (options.copies ? [\.copies, \.blindCopies] : []) + (opening == .reply ? [] : [\.subject])
        if opening == .reply { for _ in headers { try app.type("\u{19}", 48, .shift) } }
        for _ in headers {
            try app.type("e", 14)
            try app.type("\t", 48)
        }
        try app.type("e", 14)
        #expect(headers.map { editor.draft[keyPath: $0] } == headers.map { _ in "e" } && editor.draft.body == "e")
        for _ in headers {
            try app.type("\u{19}", 48, .shift)
            try app.type("v", 9)
        }
        await app.settle()
        #expect(headers.map { editor.draft[keyPath: $0] } == headers.map { _ in "v" } && editor.draft.body == "e")
        #expect(workspace.editor === editor && !workspace.palette)
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.outbox.isEmpty)
    }

    @Test func aNewMessageOpensInPlaceDuringAReplysSlide() throws {
        let frames = try [false, true].map { reduceMotion in
            let app = TestWindow(reduceMotion: reduceMotion)
            defer { app.close() }
            try app.press("r", 15, .command)
            try app.press("n", 45, .command)
            let body = try #require(app.workspace.editor?.bodyView)
            return body.convert(body.bounds, to: app.host)
        }
        #expect(frames[0] == frames[1])
    }

    @Test func aCompositionInAnOpeningMessageSurvivesUntilTab() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        try app.press("r", 15, .command)
        app.workspace.run(.compose)
        await app.settle()
        let message = try #require(app.workspace.editor)
        let recipient = try app.searchEditor()
        let end = NSRange(location: NSNotFound, length: 0)
        recipient.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
        await app.settle()
        #expect(app.window.firstResponder === recipient && recipient.hasMarkedText())
        recipient.insertText("缶", replacementRange: end)
        try app.type("\t", 48)
        try app.type("e", 14)
        #expect(message.draft.recipient == "缶" && message.draft.subject == "e")
    }

    @Test(arguments: [false, true])
    func searchTakesFocusFromANewMessage(fromSubject: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        workspace.run(.compose)
        await app.settle()
        let message = try #require(workspace.editor)
        if fromSubject { app.window.sendEvent(try app.keyDown("\t", 48)) }
        await app.settle()
        try #require(message.editingHeader)
        workspace.run(.search)
        await app.settle()
        let search = OpeningField.search(workspace.session.searchRequest)
        let field = try #require(FieldAnchor.field(for: search, in: app.host))
        #expect(!field.waiting && field.control.currentEditor() === app.window.firstResponder)
        app.window.sendEvent(try app.keyDown("x", 7))
        await app.settle()
        #expect(workspace.session.searchText == "x" && !message.editingHeader)
        #expect(message.draft.recipient.isEmpty && message.draft.subject.isEmpty)
    }

    @Test func escapeOutsideAnOpenSearchKeepsItsMeaning() async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        func openSearchBesideAReply() async throws {
            try app.press("r", 15, .command)
            try app.press("f", 3, .command)
            await app.settle()
            _ = try app.searchEditor()
        }

        try await openSearchBesideAReply()
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        try app.press("\u{1b}", 53)
        #expect(workspace.session.searching && workspace.editor != nil)
        #expect(try app.searchEditor().hasMarkedText())
        try app.searchEditor().setMarkedText(
            "", selectedRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))

        try app.press("k", 40, .command)
        await app.settle()
        try app.press("\u{1b}", 53)
        #expect(!workspace.palette && workspace.session.searching && workspace.editor != nil)

        try app.focus(DraftText.BodyView.self)
        await app.settle()
        try app.press("\u{1b}", 53)
        #expect(workspace.session.searching && workspace.editor == nil)

        try await openSearchBesideAReply()
        workspace.run(.compose)
        await app.settle()
        try #require(workspace.editor?.editingHeader == true)
        try app.press("\u{1b}", 53)
        #expect(workspace.session.searching && workspace.editor == nil)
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
        #expect(workspace.results.contains(.category("Projects")))
        #expect(workspace.results.contains(.category("Shopping")))
        #expect(!workspace.paletteOptions.map(\.title).contains("Receipts"))
        for filter in [Mailbox.unread, .conversations, .newsletters, .settled] {
            #expect(workspace.results.contains(.section(filter)))
        }
        try app.press("\u{f701}", 125, .function)
        try app.press("\r", 36)
        #expect(workspace.mailbox == .allMail)
        #expect(!workspace.palette)
        try app.press("\t", 48, [.control, .shift])
        #expect(workspace.mailbox == .inbox)
        try app.press("\t", 48, [.control, .shift])
        #expect(workspace.mailbox == .category)
        #expect(workspace.sectionTitle == workspace.categoryNames.last)
        try app.press("\t", 48, .control)
        #expect(workspace.mailbox == .inbox)
        try app.press("j", 38, .command)
        workspace.query = "Shopping"
        try app.press("\r", 36)
        #expect(workspace.mailbox == .category)
        #expect(workspace.sectionTitle == "Shopping")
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
        #expect(app.workspace.mailSections == [.inbox, .allMail, .drafts, .outbox, .reminders])
        for section in app.workspace.mailSections.dropFirst() {
            try app.press("\t", 48, .control)
            #expect(app.workspace.mailbox == section)
            #expect(app.table === table)
            #expect(table.isEnabled != section.isCollection)
        }
        for name in app.workspace.categoryNames {
            try app.press("\t", 48, .control)
            #expect(app.workspace.mailbox == .category)
            #expect(app.workspace.sectionTitle == name)
            #expect(app.table === table)
            #expect(table.isEnabled)
        }
        try app.press("\t", 48, .control)
        #expect(app.workspace.mailbox == .inbox)
        #expect(app.workspace.sectionTitle == "Focus")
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

    @Test func htmlSelectionAndDraftUpdatesKeepTheCurrentDocument() async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("j", 38)
        try app.focus(WKWebView.self)
        try app.press("k", 40)
        try app.press("j", 38)
        try app.focus(WKWebView.self)
        let view = try #require(app.window.firstResponder as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isLoading || view.bounds.height <= 360 || view.alphaValue == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            app.host.layoutSubtreeIfNeeded()
        }
        try #require(view.bounds.height > 360)
        let generation = "return document.body.dataset.generation"
        let initial = try await view.callAsyncJavaScript(generation, contentWorld: .defaultClient)
        let identifier = try #require(initial as? String)
        try app.press("z", 6, [.option, .command])
        #expect(app.workspace.zen)
        try app.press("k", 40, .command)
        #expect(app.workspace.palette)
        try app.press("\u{1b}", 53)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("See you then.")
        let editor = try #require(app.workspace.editor)
        let after = try await view.callAsyncJavaScript(generation, contentWorld: .defaultClient)
        #expect(after as? String == identifier)
        #expect(view.window === app.window)
        #expect(app.window.firstResponder === editor.bodyView)
        #expect(editor.draft.body == "See you then.")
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

    @Test func selectedRowFollowsFocusIntoAReplyAndBack() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let row = try app.row(0)
        #expect(row.rootView.selection == .emphasized)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        let editor = try #require(app.workspace.editor)
        #expect(app.window.isKeyWindow)
        #expect(row.rootView.selection == .unemphasized)
        try app.insert("Six works.")
        editor.bodyView.setSelectedRange(NSRange(location: 3, length: 0))
        try app.focus(ConversationTable.self)
        #expect(row.rootView.selection == .emphasized)
        #expect(app.workspace.editor === editor)
        #expect(editor.draft.body == "Six works.")
        try app.focus(DraftText.BodyView.self)
        #expect(row.rootView.selection == .unemphasized)
        #expect(app.window.firstResponder === editor.bodyView)
        #expect(editor.bodyView.selectedRange() == NSRange(location: 3, length: 0))
        #expect(editor.draft.caret == 3)
        try app.press("z", 6, .command)
        #expect(editor.draft.body.isEmpty)
        try app.press("Z", 6, [.command, .shift])
        #expect(editor.draft.body == "Six works.")
        #expect(try app.row(0) === row)
        #expect(app.workspace.inbox.selected?.id == 1)
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay])
    func tabSkipsTheConversationScroller(style: NSScroller.Style) throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let table = try #require(app.table)
        let scroll = try #require(table.enclosingScrollView)
        scroll.scrollerStyle = style
        let row = try app.row(0)
        #expect(row.rootView.selection == .emphasized)
        app.window.recalculateKeyViewLoop()
        app.window.selectNextKeyView(nil)
        #expect(!(app.window.firstResponder is NSScroller))
        let tabLeavesTheList = NSApp.isFullKeyboardAccessEnabled
        if tabLeavesTheList {
            let next = try #require(app.window.firstResponder as? NSView)
            #expect(!next.isDescendant(of: scroll))
            #expect(row.rootView.selection == .unemphasized)
            app.window.selectPreviousKeyView(nil)
        }
        #expect(app.window.firstResponder === table)
        #expect(row.rootView.selection == .emphasized)
    }

    @Test func selectedRowFollowsWindowActivationWithoutMovingFocus() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let table = try #require(app.table)
        let row = try app.row(0)
        #expect(row.rootView.selection == .emphasized)
        app.window.deactivate()
        #expect(row.rootView.selection == .unemphasized)
        #expect(app.window.firstResponder === table)
        app.window.activate()
        #expect(row.rootView.selection == .emphasized)
        try app.press("r", 15, .command)
        try app.focus(DraftText.BodyView.self)
        try app.insert("Still writing.")
        let editor = try #require(app.workspace.editor)
        editor.bodyView.setSelectedRange(NSRange(location: 5, length: 0))
        app.window.deactivate()
        #expect(row.rootView.selection == .unemphasized)
        app.window.activate()
        #expect(row.rootView.selection == .unemphasized)
        #expect(app.window.firstResponder === editor.bodyView)
        #expect(editor.bodyView.selectedRange() == NSRange(location: 5, length: 0))
        #expect(editor.draft.body == "Still writing.")
        #expect(!app.window.isOnScreen)
    }

    @Test func paletteBorrowsEmphasisFromTheSelectedRow() throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let row = try app.row(0)
        try app.press("k", 40, .command)
        try app.focusPalette()
        #expect(app.window.isKeyWindow)
        #expect(row.rootView.selection == .unemphasized)
        try app.press("\u{1b}", 53)
        #expect(!app.workspace.palette)
        #expect(app.window.firstResponder === app.table)
        #expect(row.rootView.selection == .emphasized)
        try app.press("j", 38)
        #expect(row.rootView.selection == .ordinary)
        #expect(try app.row(1).rootView.selection == .emphasized)
    }
}

final class KeyTestWindow: NSWindow {
    private var active: Bool?
    var releaseForTracking: NSEvent?
    var whileTracking: (() -> Void)?
    var scale: CGFloat?

    override var backingScaleFactor: CGFloat { scale ?? super.backingScaleFactor }
    override var isKeyWindow: Bool { active ?? super.isKeyWindow }
    override var isVisible: Bool { active != nil || super.isVisible }
    var isOnScreen: Bool { super.isVisible }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        (responder as? DraftText.BodyView)?.isAutomaticSpellingCorrectionEnabled = false
        return super.makeFirstResponder(responder)
    }

    func activate() {
        active = true
        becomeKey()
    }

    func deactivate() {
        active = false
        resignKey()
    }

    func drawUnseen() {
        alphaValue = 0
        ignoresMouseEvents = true
        orderBack(nil)
        displayIfNeeded()
        CATransaction.flush()
    }

    override func trackEvents(
        matching mask: NSEvent.EventTypeMask, timeout: TimeInterval, mode: RunLoop.Mode,
        handler: (NSEvent?, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stopped = ObjCBool(false)
        if mask.contains(.leftMouseUp), let release = releaseForTracking {
            releaseForTracking = nil
            whileTracking?()
            handler(release, &stopped)
        }
        if !stopped.boolValue { super.trackEvents(matching: mask, timeout: timeout, mode: mode, handler: handler) }
    }

    override func close() {
        if active == true { deactivate() }
        active = nil
        super.close()
    }
}

@MainActor
final class TestWindow {
    let workspace: Workspace
    let window: KeyTestWindow
    let host: NSView

    init(
        workspace: Workspace = Workspace(), accounts: AccountCenter? = nil, reduceMotion: Bool = false,
        contrast: ColorSchemeContrast? = nil, accessibility: Bool = false
    ) {
        self.workspace = workspace
        _ = NSApplication.shared
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 720), styleMask: .titled,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = MailWindow(workspace: workspace).environment(\._accessibilityReduceMotion, reduceMotion)
            .environment(\.accessibilityEnabled, accessibility)
        if let accounts {
            host = NSHostingView(
                rootView: CurrentAccount(accounts: accounts) { workspace in
                    MailWindow(workspace: workspace).id(ObjectIdentifier(workspace))
                } empty: {
                    EmptyView()
                })
        } else if let contrast {
            host = NSHostingView(rootView: content.environment(\._colorSchemeContrast, contrast))
        } else {
            host = NSHostingView(rootView: content)
        }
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
    var keyMonitor: WindowKeys.KeyMonitor? { find(WindowKeys.KeyMonitor.self, in: host) }

    func row(_ index: Int) throws -> NSHostingView<InboxRow> {
        let table = try #require(table)
        return try #require(
            table.view(atColumn: 0, row: index, makeIfNecessary: true) as? NSHostingView<InboxRow>)
    }

    func focusPalette() throws {
        func editable(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { editable(in: $0) }.first
        }
        let field = try #require(editable(in: host))
        field.selectText(nil)
        try #require(window.firstResponder is NSTextView)
    }

    func settle() async {
        for _ in 0..<20 {
            await Task.yield()
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
    }

    func searchEditor() throws -> NSTextView {
        let editor = try #require(window.firstResponder as? NSTextView)
        try #require(editor.isFieldEditor)
        return editor
    }

    func typeInSearch(_ text: String) throws {
        let editor = try searchEditor()
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    func insert(_ text: String) throws {
        let editor = try #require(window.firstResponder as? DraftText.BodyView)
        editor.insertText(text, replacementRange: editor.selectedRange())
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws {
        let event = try keyDown(key, code, flags, repeating: repeating)
        try #require(event.window === window)
        NSApplication.shared.sendEvent(event)
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func keyDown(
        _ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false
    ) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: repeating, keyCode: code))
    }
}
