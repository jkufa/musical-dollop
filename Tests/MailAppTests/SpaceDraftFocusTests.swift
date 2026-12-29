import AppKit
import MailCore
import Testing

@testable import MailApp

extension HotkeyTests {
    enum SpaceRoute: CaseIterable { case key, command, palette }
    enum SpaceWindow: CaseIterable { case samples, accounts }
    enum ReturningField: CaseIterable {
        case recipient, copies, blindCopies, subject, body
        case replyRecipient, replyCopies, replyBody

        var replying: Bool { [.replyRecipient, .replyCopies, .replyBody].contains(self) }
        var text: WritableKeyPath<Draft, String> {
            switch self {
            case .recipient, .replyRecipient: \.recipient
            case .copies, .replyCopies: \.copies
            case .blindCopies: \.blindCopies
            case .subject: \.subject
            case .body, .replyBody: \.body
            }
        }
        var label: String? {
            switch self {
            case .recipient, .replyRecipient: "To"
            case .copies, .replyCopies: "Cc"
            case .blindCopies: "Bcc"
            case .subject: "Subject"
            case .body, .replyBody: nil
            }
        }
    }

    @Test(arguments: [false, true])
    func theSubjectSelectionSurvivesClearingAnotherSpace(immediate: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.show()
        try app.press("f", 3, .command)
        try await app.pause()
        try app.typeInSearch("No match in this inbox")
        try await app.pause()
        try #require(workspace.inbox.selected == nil)
        try app.press("n", 45, .command)
        try await app.pause()
        try app.type("\t", 48)
        let work = try #require(workspace.editor)
        try app.write("See you soon", selecting: "you")
        try app.press("f", 3, .command)
        try await app.pause()
        try app.press("\u{1b}", 53)
        try await app.pause()
        try app.type("e", 14)
        try #require(work.draft.subject == "See e soon")
        try app.searchEditor().setSelectedRange(NSRange(location: 4, length: 1))

        try app.press("2", 19, .command)
        try await app.pause()
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        try await app.pause()
        try #require(workspace.inbox.threads.isEmpty)
        try app.press("n", 45, .command)
        try await app.pause()
        let personal = try #require(workspace.editor)
        let untouched = personal.draft

        try app.sendKey("1", 18, .command)
        if !immediate { try await app.pause() }
        try app.type("m", 46)
        try await app.pause()
        try app.type("e", 14)
        try await app.pause()
        #expect(workspace.editor === work && work.draft.subject == "See me soon")
        #expect(work.draft.recipient.isEmpty && work.draft.body.isEmpty)
        #expect(personal.draft == untouched)
        #expect(workspace.work.mail.lastFiled == nil && workspace.work.outbox.isEmpty)
    }

    @Test(arguments: SpaceWindow.allCases, [false, true])
    func theFirstKeyAfterSwitchingSpacesReachesOnlyTheReturningDraft(
        window: SpaceWindow, immediate: Bool
    ) async throws {
        try await withSpaces(in: window) { app, current in
            @MainActor func switchSpace(_ key: String, _ code: UInt16) async throws {
                try app.sendKey(key, code, .command)
                if !immediate { try await app.pause() }
            }
            try app.press("n", 45, .command)
            try await app.pause()
            let work = try #require(current().editor)
            try #require(app.window.makeFirstResponder(work.bodyView))
            try app.write("We can meet Friday.", selecting: "Friday")
            try app.press("2", 19, .command)
            try await app.pause()
            try app.press("n", 45, .command)
            try await app.pause()
            let personal = try #require(current().editor)
            try app.write("m@example.org", selecting: "m", in: "To")
            let caret = personal.draft.caret

            try await switchSpace("1", 18)
            try app.type("t", 17)
            try await app.pause()
            for (letter, code) in [("o", UInt16(31)), ("d", 2), ("a", 0), ("y", 16)] { try app.type(letter, code) }
            #expect(current().editor === work && work.draft.body == "We can meet today.")
            #expect(work.draft.recipient.isEmpty && work.draft.subject.isEmpty)
            #expect(personal.draft.recipient == "m@example.org")

            try await switchSpace("2", 19)
            try app.type("r", 15)
            try await app.pause()
            #expect(current().editor === personal && personal.draft.recipient == "r@example.org")
            #expect(personal.draft.subject.isEmpty && personal.draft.body.isEmpty && personal.draft.caret == caret)
            #expect(work.draft.body == "We can meet today." && work.draft.recipient.isEmpty)

            try await switchSpace("1", 18)
            try await app.pause()
            #expect(app.window.firstResponder === work.bodyView)
            #expect(work.bodyView.selectedRange() == NSRange(location: 17, length: 0))
            #expect(current().session.outbox.isEmpty)
        }
    }

    @Test(
        arguments: ReturningField.allCases,
        [(SpaceRoute.key, false), (.key, true), (.command, true), (.palette, false)])
    func everyDraftFieldKeepsItsSelectionBetweenSpaces(
        field: ReturningField, leaving: (route: SpaceRoute, besideResults: Bool)
    ) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.show()
        if leaving.besideResults { try await app.search(for: "a") }
        let editor = try await app.open(field)
        var expected = editor.draft
        for (immediate, letter) in [(false, "e"), (true, "j")] {
            try app.write("See you soon", selecting: "you", in: field.label)
            try await app.pause()
            try await app.go(to: .personal, by: leaving.route)
            try await app.pause()
            #expect(!(app.window.firstResponder is NSTextView))
            try await app.go(to: .work, by: leaving.route)
            if !immediate {
                try await app.pause()
                let selected = (app.window.firstResponder as? NSTextView)?.selectedRange()
                #expect(selected == NSRange(location: 4, length: 3))
            }
            try app.type(letter, letter == "e" ? 14 : 38)
            try await app.pause()
            expected[keyPath: field.text] = "See \(letter) soon"
            expected.caret = editor.draft.caret
            #expect(workspace.editor === editor && editor.draft == expected)
        }
        #expect(workspace.session.searchText == (leaving.besideResults ? "a" : ""))
        #expect(workspace.session.mail.lastFiled == nil && workspace.session.outbox.isEmpty)
    }

    @Test(arguments: [ReturningField.recipient, .subject, .body, .replyCopies, .replyBody], SpaceWindow.allCases)
    func switchingAgainWhileFocusIsPendingKeepsTheField(field: ReturningField, window: SpaceWindow) async throws {
        try await withSpaces(in: window) { app, current in
            let editor = try await app.open(field, in: current())
            try app.write("See you soon", selecting: "you", in: field.label)
            try await app.pause()
            for _ in 0..<3 {
                try app.sendKey("2", 19, .command)
                try app.sendKey("1", 18, .command)
            }
            try app.type("e", 14)
            try await app.pause()
            #expect(current().editor === editor && editor.draft[keyPath: field.text] == "See e soon")
        }
    }

    @Test(arguments: [false, true])
    func aDraftThatWasStillOpeningTakesTheFirstKeyOnReturn(replying: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.show()
        try app.sendKey(replying ? "r" : "n", replying ? 15 : 45, .command)
        let editor = try #require(app.workspace.editor)
        let recipient = editor.draft.recipient
        try app.sendKey("2", 19, .command)
        try app.sendKey("1", 18, .command)
        try app.type("e", 14)
        try await app.pause()
        #expect(editor.draft.body == (replying ? "e" : "") && editor.draft.recipient == (replying ? recipient : "e"))
        #expect(app.workspace.session.mail.lastFiled == nil)
    }

    @Test(arguments: SpaceWindow.allCases)
    func shortcutsAfterSwitchingSpacesStayOutOfTheDraftLeftBehind(window: SpaceWindow) async throws {
        try await withSpaces(in: window) { app, current in
            let work = try await app.open(.subject, in: current())
            try app.write("See you soon", selecting: "you", in: "Subject")
            let draft = work.draft
            try app.sendKey("2", 19, .command)
            try app.type("e", 14)
            try await app.pause()
            #expect(work.draft == draft && current().editor == nil)
            #expect(current().space == .personal && current().session.mail.lastDestination == .settled)
        }
    }

    @Test(arguments: SpaceWindow.allCases)
    func theNextCommandAfterSwitchingSpacesActsInTheSpaceOnScreen(window: SpaceWindow) async throws {
        try await withSpaces(in: window) { app, current in
            let work = try await app.open(.recipient, in: current())
            try app.write("m@example.org", selecting: "m", in: "To")
            let (draft, home) = (work.draft, current())
            try app.sendKey("2", 19, .command)
            try app.sendKey("n", 45, .command)
            try app.type("e", 14)
            try await app.pause()
            let personal = try #require(current().editor)
            #expect(personal.space == .personal && personal.draft.recipient == "e")
            #expect(home.library.drafts(in: .work).map(\.draft) == [draft])

            try app.sendKey("1", 18, .command)
            try app.sendKey("f", 3, .command)
            try app.type("z", 6)
            try await app.pause()
            #expect(current().space == .work && current().searchText == "z" && work.draft == draft)
            try app.sendKey("2", 19, .command)
            try app.type("j", 38)
            try await app.pause()
            #expect(!current().searchOpen && current().searchText.isEmpty && personal.draft.recipient == "ej")
        }
    }

    @Test(arguments: [ReturningField.subject, .body])
    func sendingRightAfterSwitchingSpacesQueuesOnlyTheReturningDraft(field: ReturningField) async throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        app.show()
        let work = try await app.open(field)
        work.draft.recipient = "sam@example.com"
        if field == .subject { work.draft.body = "Ready" }
        try app.write("See you soon", selecting: "you", in: field.label)
        try await app.go(to: .personal, by: .key)
        let personal = try await app.open(.recipient)
        try app.write("alex@example.com", selecting: "alex", in: "To")
        personal.draft.body = "Not yet"
        try await app.pause()
        let kept = personal.draft
        try app.sendKey("1", 18, .command)
        try app.sendKey("\r", 36, .command)
        try await app.pause()
        #expect(workspace.work.outbox.map(\.recipient) == ["sam@example.com"] && workspace.editor == nil)
        #expect(workspace.personal.outbox.isEmpty && workspace.personal.editor === personal && personal.draft == kept)
    }

    @Test func returnInAPreviewAccountNeverQueuesTheDraftLeftBehind() async throws {
        try await withSpaces(in: .accounts) { app, current in
            var sessions = [SpaceSession]()
            for (key, code) in [("2", UInt16(19)), ("1", 18)] {
                let editor = try await app.open(.body, in: current())
                editor.draft.recipient = "sam@example.com"
                try app.write("See you soon", selecting: "you")
                sessions.append(current().session)
                try app.sendKey(key, code, .command)
                try app.sendKey("\r", 36, .command)
                try await app.pause()
            }
            #expect(sessions.count == 2 && sessions.allSatisfy { $0.outbox.isEmpty && $0.editor != nil })
            #expect(sessions.allSatisfy { $0.editor?.draft.body == "See you soon" })
        }
    }

    @Test(arguments: SpaceRoute.allCases, [false, true])
    func searchKeepsFocusBesideADraftBetweenSpaces(route: SpaceRoute, immediate: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.show()
        try await app.search(for: "a")
        let editor = try await app.open(.subject)
        try app.write("See you soon", selecting: "you", in: "Subject")
        try app.press("f", 3, .command)
        try await app.pause()
        try await app.go(to: .personal, by: route)
        try await app.pause()
        try await app.go(to: .work, by: route)
        if !immediate {
            try await app.pause()
            #expect(try app.searchEditor().string == "a" && app.field == nil)
        }
        try app.press("\u{1b}", 53)
        try app.type("e", 14)
        try await app.pause()
        #expect(!app.workspace.searchOpen && app.workspace.editor === editor)
        #expect(editor.draft.subject == "See e soon" && editor.draft.recipient.isEmpty)
    }

    @Test func theFirstLetterReturnsToSearchAndLeavesTheReplyAlone() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.show()
        let reply = try await app.open(.replyBody)
        try app.write("See you soon", selecting: "you")
        try await app.search(for: "a")
        try app.sendKey("2", 19, .command)
        try app.sendKey("1", 18, .command)
        try app.type("r", 15)
        try await app.pause()
        #expect(["r", "ar"].contains(app.workspace.searchText) && reply.draft.body == "See you soon")
        #expect(app.workspace.editor === reply)
        try app.press("\u{1b}", 53)
        try app.type("e", 14)
        try await app.pause()
        #expect(reply.draft.body == "See e soon")
    }

    @Test func eachSpaceReturnsToItsOwnFieldAndNewDraftsStartAtTheirDefaults() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.show()
        let work = try await app.open(.subject)
        try app.write("See you soon", selecting: "you", in: "Subject")
        try await app.go(to: .personal, by: .key)
        let personal = try await app.open(.recipient)
        try app.type("e", 14)
        try await app.pause()
        #expect(personal.draft.recipient == "e" && personal.draft.subject.isEmpty)
        try app.press("z", 6, .command)
        try app.type("z", 6, .command)
        try await app.pause()
        #expect(!personal.draft.recipient.contains("See") && work.draft.subject == "See you soon")

        try await app.go(to: .work, by: .key)
        try await app.pause()
        #expect(app.field == "Subject")
        try app.press("\u{1b}", 53)
        try await app.pause()
        app.workspace.run(.resume(work.id))
        try await app.pause()
        #expect(app.field == "To")
        try app.press("n", 45, .command)
        try await app.pause()
        #expect(app.workspace.editor !== work && app.field == "To")
    }

    @Test func inputMethodKeysReachTheReturningFieldUnchanged() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.show()
        let work = try await app.open(.subject)
        try app.write("See you soon", selecting: "you", in: "Subject")
        app.workspace.run(.space(.personal))
        let personal = try await app.open(.recipient)
        try app.searchEditor().setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        app.workspace.run(.space(.work))
        let key = try app.keyDown("´", 14, .option)
        #expect(app.keyMonitor?.filter(key) === key)
        let editor = try app.searchEditor()
        #expect(app.field == "Subject" && editor.string == "See you soon" && !editor.hasMarkedText())
        #expect(editor.selectedRange() == NSRange(location: 4, length: 3))
        editor.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        try await app.pause()
        #expect(app.field == "Subject" && editor.hasMarkedText() && editor.string == "See か soon")
        editor.insertText("か", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await app.pause()
        #expect(work.draft.subject == "See か soon" && work.draft.recipient.isEmpty)
        #expect(!personal.draft.recipient.contains("See") && personal.draft.subject.isEmpty)
    }

    private func withSpaces(
        in kind: SpaceWindow, test: @MainActor (TestWindow, @MainActor () -> Workspace) async throws -> Void
    ) async throws {
        guard kind == .accounts else {
            let app = TestWindow()
            defer { app.close() }
            app.show()
            return try await test(app) { app.workspace }
        }
        let suite = UUID().uuidString
        let root = URL.currentDirectory().appending(path: ".local/tests/" + suite)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let identities = [
            MailIdentity(provider: .gmail, address: "work@preview.example"),
            MailIdentity(provider: .iCloud, address: "home@preview.example"),
        ]
        let accounts = identities.map { PreviewAccount(identity: $0, client: OneMessage()) }
        let session = MailSession(preview: MailPreview(accounts: accounts, root: root, defaultsSuite: suite))
        await session.open()
        let center = session.accounts
        let app = TestWindow(workspace: try #require(center.current), accounts: center)
        defer { app.close() }
        app.show()
        try #require(center.connected.count == 2 && center.current?.space == .work)
        try await test(app) { center.current ?? app.workspace }
    }
}

private actor OneMessage: MailProviderClient {
    func inbox(limit _: Int) -> [RemoteMessage] {
        let raw = "From: Alex <alex@example.com>\r\nSubject: Preview\r\n\r\nSynthetic mail"
        return [RemoteMessage(id: "preview", raw: Data(raw.utf8), unread: true)]
    }

    func submit(_: OutgoingMail) {
        Issue.record("Preview mail must never be submitted.")
    }
}

extension TestWindow {
    fileprivate func pause() async throws {
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(10))
            layOut()
        }
    }

    fileprivate func show() {
        window.drawUnseen()
        window.activate()
        layOut()
    }

    fileprivate func sendKey(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws {
        NSApp.sendEvent(try keyDown(key, code, flags))
    }

    fileprivate var field: String? {
        guard let text = window.firstResponder as? NSTextView, let field = text.delegate as? NSTextField else {
            return nil
        }
        return FieldAnchor.header(of: field, in: host)?.label
    }

    fileprivate func write(_ words: String, selecting selection: String, in label: String? = nil) throws {
        try #require(label == nil || field == label)
        let text = try #require(window.firstResponder as? NSTextView)
        text.selectAll(nil)
        text.insertText(words, replacementRange: text.selectedRange())
        text.setSelectedRange((words as NSString).range(of: selection))
    }

    fileprivate func search(for query: String) async throws {
        try press("f", 3, .command)
        try await pause()
        try typeInSearch(query)
        try await pause()
    }

    fileprivate func open(
        _ field: HotkeyTests.ReturningField, in workspace: Workspace? = nil
    ) async throws -> DraftEditor {
        let workspace = workspace ?? self.workspace
        try press(field.replying ? "r" : "n", field.replying ? 15 : 45, .command)
        let editor = try #require(workspace.editor)
        if ["Cc", "Bcc"].contains(field.label) { editor.extraFields = true }
        try await pause()
        guard let label = field.label else {
            try #require(window.makeFirstResponder(editor.bodyView))
            return editor
        }
        let header = DraftHeader(draft: editor.id, label: label)
        let control = try #require(FieldAnchor.field(for: header, in: host))
        try #require(window.makeFirstResponder(control))
        try await pause()
        try #require(self.field == label)
        return editor
    }

    fileprivate func go(to space: MailSpace, by route: HotkeyTests.SpaceRoute) async throws {
        switch route {
        case .key: try sendKey(space == .work ? "1" : "2", space == .work ? 18 : 19, .command)
        case .command: workspace.run(.space(space))
        case .palette:
            try press("k", 40, .command)
            try await pause()
            workspace.query = "Switch to"
            try await pause()
            try #require(workspace.results.first == .space(space))
            try sendKey("\r", 36, [])
        }
    }
}
