import AppKit
import MailCore
import Testing

@testable import MailApp

extension HotkeyTests {
    @Test(arguments: [false, true])
    func rapidFoldsKeepTheEditorCaretAndUndo(reduceMotion: Bool) async throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        let body = editor.bodyView
        try await app.waitForFocus(on: body)
        let place = app.frame(of: body)
        try app.insert("See you at ten.")
        let caret = NSRange(location: 7, length: 0)
        body.setSelectedRange(caret)
        for _ in 0..<5 {
            try app.press("\u{1b}", 53)
            #expect(app.workspace.folded === editor)
            #expect(body.window == nil)
            #expect(app.window.firstResponder !== body)
            try app.press("r", 15, .command)
            #expect(app.workspace.editor === editor)
            #expect(editor.bodyView === body)
            #expect(body.window === app.window)
            #expect(body.selectedRange() == caret)
            #expect(app.frame(of: body) == place)
        }
        try await app.waitForFocus(on: body)
        try app.insert(" there")
        #expect(editor.draft.body == "See you there at ten.")
        try app.press("z", 6, .command)
        #expect(editor.draft.body == "See you at ten.")
        try app.press("z", 6, .command)
        #expect(editor.draft.body.isEmpty)
        try app.press("z", 6, [.command, .shift])
        #expect(editor.draft.body == "See you at ten.")
    }

    @Test func aReplyOpensInItsFinalPlace() throws {
        let frames = try [false, true].map { reduceMotion in
            let app = TestWindow(reduceMotion: reduceMotion)
            defer { app.close() }
            try app.press("r", 15, .command)
            let body = try #require(app.workspace.editor?.bodyView)
            let opened = app.frame(of: body)
            try app.press("\u{1b}", 53)
            try app.press("r", 15, .command)
            return [opened, app.frame(of: body)]
        }
        #expect(Set(frames.joined()).count == 1)
    }

    @Test(arguments: [false, true])
    func paletteKeepsTypingAfterAReplyOpens(reopening: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        if reopening {
            try app.press("r", 15, .command)
            try await app.waitForFocus(on: #require(app.workspace.editor?.bodyView))
            try app.press("\u{1b}", 53)
        }
        try app.press("r", 15, .command)
        try app.press("k", 40, .command)
        let body = try #require(app.workspace.editor?.bodyView)
        #expect(app.workspace.palette)
        let input = try #require(app.window.firstResponder as? NSTextView)
        for _ in 0..<20 {
            await Task.yield()
            app.host.layoutSubtreeIfNeeded()
        }
        #expect(app.window.firstResponder === input)
        input.insertText("zen", replacementRange: input.selectedRange())
        for _ in 0..<10 where app.workspace.query.isEmpty { await Task.yield() }
        #expect(app.workspace.query == "zen")
        #expect(body.string.isEmpty)
        try app.press("\u{1b}", 53)
        try await app.waitForFocus(on: body)
    }

    @Test(arguments: [false, true])
    func onlyOpeningOrFoldingMovesTheDraft(folded: Bool) throws {
        func images(reduceMotion: Bool) throws -> [SurfaceImage] {
            let app = TestWindow(reduceMotion: reduceMotion)
            defer { app.close() }
            try app.press("r", 15, .command)
            if folded { try app.press("\u{1b}", 53) }
            let changed = try SurfaceImage(app.host)
            if folded {
                try app.press("j", 38)
                try app.press("k", 40)
            }
            let returned = try SurfaceImage(app.host)
            try app.press("2", 19, .command)
            try app.press("1", 18, .command)
            #expect((app.workspace.editor == nil) == folded)
            return [changed, returned, try SurfaceImage(app.host)]
        }
        let still = try images(reduceMotion: true)
        let moving = try images(reduceMotion: false)
        let area = CGRect(x: 588, y: 300, width: 600, height: 420)
        #expect(still[0].changes(to: moving[0], in: area) != nil)
        for image in still.dropFirst() + moving.dropFirst(folded ? 1 : 2) {
            #expect(still[0].changes(to: image, in: area) == nil)
        }
    }
}

extension TestWindow {
    func frame(of view: NSView) -> CGRect { view.convert(view.bounds, to: host) }

    func waitForFocus(on view: NSView) async throws {
        try await wait { window.firstResponder === view }
    }

    private func wait(until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
            host.layoutSubtreeIfNeeded()
        }
        try #require(ready())
    }
}
