import AppKit
import MailCore
import Testing

@testable import MailApp

extension HotkeyTests {
    enum SearchRoute: CaseIterable { case key, menu, paletteReturn, paletteClick, fieldClick }
    enum SearchOrigin: CaseIterable { case list, zen, zenBesideResults, zenReply, zenMessage }

    @Test(arguments: SearchOrigin.allCases, SearchRoute.allCases.filter { $0 != .fieldClick })
    func searchKeepsLettersTypedAfterAPause(origin: SearchOrigin, route: SearchRoute) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        if origin == .zenBesideResults {
            try app.press("f", 3, .command)
            try await app.pause()
            try app.focus(ConversationTable.self)
        }
        if origin != .list { try app.press("z", 6, [.option, .command]) }
        try await app.pause()
        switch origin {
        case .zenReply: try app.press("r", 15, .command)
        case .zenMessage: try app.press("n", 45, .command)
        default: break
        }
        try await app.pause()
        try #require(workspace.zen == (origin != .list))
        let editor = workspace.editor
        let draft = editor?.draft

        try await app.openSearch(by: route)
        try await app.pause()
        for (letter, code) in [("e", UInt16(14)), ("n", 45)] {
            try app.type(letter, code)
            try await app.pause()
        }
        #expect(workspace.session.searchText == "en" && !workspace.zen)
        #expect(workspace.session.mail.lastFiled == nil && editor?.draft == draft)
    }

    enum WritingPlace: CaseIterable {
        case recipient, subject, body, replyRecipient

        var replying: Bool { self == .replyRecipient }
        var text: WritableKeyPath<Draft, String> {
            switch self {
            case .recipient, .replyRecipient: \.recipient
            case .subject: \.subject
            case .body: \.body
            }
        }
        var tabs: Int {
            switch self {
            case .recipient: 0
            case .subject: 1
            case .body: 2
            case .replyRecipient: -1
            }
        }
    }

    @Test(
        arguments: WritingPlace.allCases,
        [
            (SearchRoute.key, false), (.key, true), (.menu, true), (.paletteReturn, false), (.paletteClick, true),
            (.fieldClick, false),
        ])
    func escapeReturnsFromResultsToTheSelectionInTheDraft(
        place: WritingPlace, opening: (route: SearchRoute, zen: Bool)
    ) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        let editor = try await app.write("See you soon", in: place, besideResultsFor: "a", zen: opening.zen)
        let selection = NSRange(location: 4, length: 3)
        (app.window.firstResponder as? NSTextView)?.setSelectedRange(selection)
        var expected = editor.draft
        expected[keyPath: place.text] = "See e soon"

        try await app.openSearch(by: opening.route)
        try await app.pause()
        #expect(try app.searchEditor().string == "a")
        try app.press("\u{1b}", 53)
        try await app.pause()
        #expect(!workspace.searchOpen && workspace.searchText.isEmpty && workspace.editor === editor)
        #expect((app.window.firstResponder as? NSTextView)?.selectedRange() == selection)
        try app.type("e", 14)
        try await app.pause()
        expected.caret = editor.draft.caret
        #expect(editor.draft == expected)
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.outbox.isEmpty)
    }

    @Test(arguments: [false, true], [false, true])
    func escapeReturnsToAMessageThatWasStillOpening(besideResults: Bool, fromPalette: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        if besideResults {
            try app.press("f", 3, .command)
            try await app.pause()
            try app.typeInSearch("a")
            try await app.pause()
        }
        try app.press("n", 45, .command)
        if fromPalette {
            try app.press("k", 40, .command)
            app.workspace.query = "Search mail"
            try app.press("\r", 36)
        } else {
            try app.press("f", 3, .command)
        }
        try await app.pause()
        #expect(try app.searchEditor().string == (besideResults ? "a" : ""))
        try app.press("\u{1b}", 53)
        try await app.pause()
        try app.type("e", 14)
        try await app.pause()
        #expect(app.workspace.editor?.draft.recipient == "e" && !app.workspace.searchOpen)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test(arguments: [WritingPlace.subject, .body])
    func escapeReturnsToTheDraftAfterReturnLeftSearch(place: WritingPlace) async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write("See you soon", in: place, besideResultsFor: "a", zen: false)
        (app.window.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: 4, length: 3))
        try await app.openSearch(by: .key)
        try await app.pause()
        try app.type("\r", 36)
        try await app.pause()
        try #require(app.workspace.searchOpen && !(app.window.firstResponder is NSTextView))
        try await app.openSearch(by: .key)
        try await app.pause()
        try app.press("\u{1b}", 53)
        try app.type("e", 14)
        try await app.pause()
        #expect(editor.draft[keyPath: place.text] == "See e soon")
        #expect(editor.draft.recipient.isEmpty && app.workspace.session.mail.lastFiled == nil)
    }

    @Test func closingSearchOpenedOutsideTheDraftLeavesTheDraftAlone() async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write("See you soon", in: .subject, besideResultsFor: "a", zen: false)
        let draft = editor.draft
        try #require(app.window.makeFirstResponder(nil))
        try await app.openSearch(by: .key)
        try await app.pause()
        try app.press("\u{1b}", 53)
        try app.type("e", 14)
        try await app.pause()
        #expect(app.workspace.editor === editor && editor.draft == draft)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func aCompositionLeftInAClosedSearchStaysOutOfTheSubject() async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write("See you soon", in: .subject, besideResultsFor: "a", zen: false)
        (app.window.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: 4, length: 0))
        try await app.openSearch(by: .key)
        try await app.pause()
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        app.workspace.closeSearch(returningFocus: true)
        try app.type("e", 14)
        try await app.pause()
        #expect(app.workspace.searchText.isEmpty && editor.draft.subject == "See eyou soon")
    }

    @Test(arguments: ["Hi", "Ask Sam soon"])
    func escapeReturnsToTheLatestSubjectSelection(edited: String) async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write("See you soon", in: .subject, besideResultsFor: "a", zen: false)
        let subject = try #require((app.window.firstResponder as? NSTextView)?.delegate as? NSTextField)
        (app.window.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: 4, length: 3))
        try await app.openSearch(by: .key)
        try await app.pause()
        let search = try #require((app.window.firstResponder as? NSTextView)?.delegate as? NSTextField)
        try #require(app.window.makeFirstResponder(subject))
        try app.typeInSearch(edited)
        try await app.pause()
        try #require(app.window.makeFirstResponder(search))
        try await app.pause()
        try app.press("\u{1b}", 53)
        try await app.pause()
        try app.type("e", 14)
        #expect(editor.draft.subject == edited + "e" && editor.draft.recipient.isEmpty)
    }

    @Test func returningToSearchFromTheBodyForgetsAnOlderSubjectSelection() async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write("See you soon", in: .subject, besideResultsFor: "a", zen: false)
        try app.searchEditor().setSelectedRange(NSRange(location: 4, length: 3))
        try await app.openSearch(by: .key)
        try await app.pause()
        let search = try #require((app.window.firstResponder as? NSTextView)?.delegate as? NSTextField)
        try #require(app.window.makeFirstResponder(editor.bodyView))
        try app.insert("The time is fin")
        for _ in 0..<40 {
            try app.type("\t", 48)
            if search.currentEditor() != nil { break }
        }
        try #require(search.currentEditor() != nil)
        try app.press("\u{1b}", 53)
        try await app.pause()
        try app.type("e", 14)
        try await app.pause()
        #expect(editor.draft.subject == "See you soon")
        #expect(editor.draft.body == "The time is fine")
        #expect(editor.draft.recipient.isEmpty)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test func clearingAnEmptyResultKeepsTheSelectionInANewMessage() async throws {
        let app = TestWindow()
        defer { app.close() }
        let editor = try await app.write(
            "See you soon", in: .subject, besideResultsFor: "No match in this inbox", zen: false)
        try #require(app.workspace.inbox.selected == nil)
        try app.searchEditor().setSelectedRange(NSRange(location: 4, length: 3))
        try await app.openSearch(by: .key)
        try await app.pause()
        try app.press("\u{1b}", 53)
        try await app.pause()
        try #require(app.workspace.inbox.selected != nil && app.workspace.editor === editor)
        try app.type("e", 14)
        try await app.pause()
        #expect(editor.draft.subject == "See e soon" && editor.draft.recipient.isEmpty)
        #expect(app.workspace.session.mail.lastFiled == nil)
    }
}

extension TestWindow {
    fileprivate func pause() async throws {
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(10))
            layOut()
        }
    }

    fileprivate func openSearch(by route: HotkeyTests.SearchRoute) async throws {
        switch route {
        case .key: try press("f", 3, .command)
        case .menu: workspace.run(.search)
        case .fieldClick:
            let field = try #require(FieldAnchor.field(for: .search(workspace.session.searchRequest), in: host))
            let frame = field.control.convert(field.control.bounds, to: host)
            try await click(at: CGPoint(x: frame.minX - 14, y: frame.midY))
        case .paletteReturn, .paletteClick:
            try press("k", 40, .command)
            try await pause()
            workspace.query = "Search mail"
            try await pause()
            try #require(workspace.results.first == .search)
            if route == .paletteReturn { return try press("\r", 36) }
            try await click(at: CGPoint(x: 610, y: host.isFlipped ? 177 : host.bounds.height - 177))
            try #require(!workspace.palette)
        }
    }

    fileprivate func write(
        _ words: String, in place: HotkeyTests.WritingPlace, besideResultsFor query: String, zen: Bool
    ) async throws -> DraftEditor {
        window.drawUnseen()
        window.activate()
        try focus(ConversationTable.self)
        try press("f", 3, .command)
        try await pause()
        try typeInSearch(query)
        try await pause()
        if zen { try press("z", 6, [.option, .command]) }
        try await pause()
        try press(place.replying ? "r" : "n", place.replying ? 15 : 45, .command)
        let editor = try #require(workspace.editor)
        try await pause()
        for _ in 0..<abs(place.tabs) {
            try type(place.tabs < 0 ? "\u{19}" : "\t", 48, place.tabs < 0 ? .shift : [])
        }
        let text = try #require(window.firstResponder as? NSTextView)
        text.selectAll(nil)
        text.insertText(words, replacementRange: text.selectedRange())
        try await pause()
        try #require(editor.draft[keyPath: place.text] == words && workspace.zen == zen)
        return editor
    }
}
