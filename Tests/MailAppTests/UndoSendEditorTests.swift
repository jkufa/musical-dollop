import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

private let words = "I’ll bring both sheets to the gallery and meet you at ten."

extension HotkeyTests {
    @Test(arguments: [false, true], [false, true])
    func undoSendShowsTheReplyReadyToType(dark: Bool, reduceMotion: Bool) async throws {
        let app = try await RestoredReply.window(dark: dark, reduceMotion: reduceMotion)
        defer { app.close() }
        let workspace = app.workspace
        let caret = NSRange(location: 10, length: 0)
        let typed = (words as NSString).replacingCharacters(in: caret, with: "!")
        let before = try await RestoredReply.settled(in: app)
        for usesShortcut in [false, true] {
            let sent = try #require(workspace.editor)
            sent.bodyView.setSelectedRange(caret)
            try app.press("\r", 36, .command)
            await app.settle()
            #expect(workspace.editor == nil && workspace.inbox.selected?.id == 2)
            if usesShortcut { try app.press("u", 32, [.option, .command]) } else { workspace.run(.undoSend) }
            let editor = try #require(workspace.editor)
            #expect(editor !== sent && editor.draft == sent.draft)
            #expect(workspace.inbox.selected?.id == 1 && workspace.session.outbox.isEmpty)
            await app.settle()
            try await app.waitForFocus(on: editor.bodyView)
            try await RestoredReply.wait(for: before, in: app)
            #expect(editor.bodyView.selectedRange() == caret)

            try app.type("!", 18)
            #expect(editor.bodyView.string == typed && editor.draft.body == typed)
            try app.press("z", 6, .command)
            #expect(editor.bodyView.string == words && editor.draft.body == words)
            #expect(workspace.inbox.selected?.id == 1 && workspace.session.mail.location(1) == .inbox)
        }

        try app.press("\r", 36, .command)
        #expect(workspace.session.outbox.map(\.recipient) == ["ari@example.com"])
        workspace.process(now: .distantFuture)
        #expect(try workspace.database?.received(in: .work).map(\.body) == [words])
    }

    @Test(arguments: [false, true], [false, true])
    func resumingFromAnotherConversationShowsTheReply(dark: Bool, reduceMotion: Bool) async throws {
        let app = try await RestoredReply.window(dark: dark, reduceMotion: reduceMotion)
        defer { app.close() }
        let workspace = app.workspace
        let editor = try #require(workspace.editor)
        let before = try await RestoredReply.settled(in: app)
        workspace.select(2)
        await app.settle()
        #expect(editor.bodyView.window == nil)
        workspace.select(1)
        workspace.run(.reply)
        await app.settle()
        #expect(workspace.editor === editor)
        try await app.waitForFocus(on: editor.bodyView)
        try await RestoredReply.wait(for: before, in: app)
        try app.type("!", 18)
        #expect(editor.draft.body == words + "!")
    }

    @Test(arguments: [false, true])
    func switchingSpacesShowsEachOpenReply(reduceMotion: Bool) async throws {
        let app = try await RestoredReply.window(dark: false, reduceMotion: reduceMotion)
        defer { app.close() }
        let workspace = app.workspace
        let work = try #require(workspace.editor)
        try app.press("2", 19, .command)
        try app.press("r", 15, .command)
        let personal = try #require(workspace.editor)
        try await app.waitForFocus(on: personal.bodyView)
        for _ in 0..<2 {
            for (key, code, editor) in [("1", UInt16(18), work), ("2", UInt16(19), personal)] {
                try app.press(key, code, .command)
                await app.settle()
                #expect(workspace.editor === editor)
                try await app.waitForFocus(on: editor.bodyView)
                let length = editor.draft.body.utf16.count
                try app.type("!", 18)
                #expect(editor.draft.body.utf16.count == length + 1)
                #expect(try await RestoredReply.settled(in: app).ink > 0)
            }
        }
    }

    @Test func undoSendBeforeTheReplyClosesEditsTheRestoredDraft() async throws {
        let app = try await RestoredReply.window(dark: false, reduceMotion: false)
        defer { app.close() }
        let workspace = app.workspace
        let sent = try #require(workspace.editor)
        workspace.send()
        workspace.run(.undoSend)
        await app.settle()
        let editor = try #require(workspace.editor)
        #expect(editor !== sent)
        try await app.waitForFocus(on: editor.bodyView)
        try app.type("!", 18)
        #expect(editor.draft.body == words + "!" && sent.draft.body == words)
    }

    @Test(arguments: [false, true])
    func undoSendFromThePaletteShowsTheChosenReply(reduceMotion: Bool) async throws {
        let app = try await RestoredReply.window(dark: false, reduceMotion: reduceMotion)
        defer { app.close() }
        let workspace = app.workspace
        let before = try await RestoredReply.settled(in: app)
        workspace.send()
        workspace.run(.compose)
        workspace.editor?.draft.recipient = "sam@example.com"
        workspace.editor?.draft.body = "Yes"
        workspace.send()
        await app.settle()
        try app.press("u", 32, [.option, .command])
        await app.settle()
        #expect(workspace.palette && workspace.step == .undoSend && workspace.results.count == 2)
        workspace.query = "ari@"
        try app.press("\r", 36)
        let editor = try #require(workspace.editor)
        #expect(!workspace.palette && editor.draft.recipient == "ari@example.com")
        try await app.waitForFocus(on: editor.bodyView)
        try await RestoredReply.wait(for: before, in: app)
        try app.type("!", 18)
        #expect(editor.draft.body == words + "!")
        #expect(workspace.session.outbox.map(\.recipient) == ["sam@example.com"])
    }

    @Test func undoSendReturnsToTheCaretInALongReply() async throws {
        let app = try await RestoredReply.window(dark: false, reduceMotion: false)
        defer { app.close() }
        let workspace = app.workspace
        let sent = try #require(workspace.editor)
        try app.insert("\n" + (1...80).map { "Line \($0) of the plan for Friday." }.joined(separator: "\n"))
        let caret = NSRange(location: (sent.bodyView.string as NSString).range(of: "Line 40 ").location, length: 0)
        sent.bodyView.setSelectedRange(caret)
        workspace.send()
        await app.settle()
        workspace.run(.undoSend)
        await app.settle()
        let body = try #require(workspace.editor).bodyView
        try await app.waitForFocus(on: body)
        #expect(body.selectedRange() == caret)
        let onScreen = body.firstRect(forCharacterRange: caret, actualRange: nil)
        let line = body.convert(app.window.convertFromScreen(onScreen), from: nil)
        #expect(line.height > 0 && body.visibleRect.minY <= line.minY && line.maxY <= body.visibleRect.maxY)
        #expect(try await RestoredReply.settled(in: app).ink > 500)
    }
}

@MainActor
private struct RestoredReply: Equatable {
    let frame: CGRect
    let ink: Int

    static func window(dark: Bool, reduceMotion: Bool) async throws -> TestWindow {
        let app = TestWindow(reduceMotion: reduceMotion)
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.window.setContentSize(NSSize(width: 910, height: 578))
        app.window.drawUnseen()
        app.window.activate()
        await app.settle()
        try app.press("r", 15, .command)
        let body = try #require(app.workspace.editor?.bodyView)
        try await app.waitForFocus(on: body)
        try app.insert(words)
        return app
    }

    init(_ app: TestWindow) throws {
        let body = try #require(app.workspace.editor?.bodyView)
        body.insertionPointColor = .clear
        let scroll = try #require(body.enclosingScrollView)
        try #require(scroll.window === app.window)
        app.host.layoutSubtreeIfNeeded()
        frame = app.frame(of: scroll)
        ink = try Self.ink(in: app, at: frame)
    }

    static func settled(in app: TestWindow) async throws -> Self {
        let deadline = ContinuousClock.now + .seconds(5)
        var shown = try Self(app)
        var steady = 0
        while steady < 4 || shown.ink == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(80))
            let next = try Self(app)
            steady = next == shown ? steady + 1 : 0
            shown = next
        }
        try #require(steady >= 4 && shown.ink > 0)
        return shown
    }

    static func wait(for expected: Self, in app: TestWindow) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try Self(app) != expected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try Self(app) == expected)
    }

    private static func ink(in app: TestWindow, at area: CGRect) throws -> Int {
        let image = try SurfaceImage(app.host)
        let background = image.color(at: CGPoint(x: area.maxX - 2, y: area.maxY - 2))
        return stride(from: area.minY, to: area.maxY, by: 1).reduce(0) { total, row in
            total
                + stride(from: area.minX, to: area.maxX, by: 1)
                .count { image.color(at: CGPoint(x: $0, y: row)).differs(from: background, by: 96) }
        }
    }
}
