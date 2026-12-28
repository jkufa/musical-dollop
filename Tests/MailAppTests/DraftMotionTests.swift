import AppKit
import MailCore
import SwiftUI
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

    @Test func theReaderResizesWithTheReply() async throws {
        let still = TestWindow(reduceMotion: true)
        defer { still.close() }
        let moving = TestWindow()
        defer { moving.close() }
        let insideReply = CGPoint(x: 900, y: 220)
        let resting = try #require(still.host.hitTest(insideReply)?.enclosingScrollView)
        let reader = try #require(moving.host.hitTest(insideReply)?.enclosingScrollView)

        for opening in [true, false, true] {
            let before = reader.bounds.height
            for app in [still, moving] {
                if opening {
                    try app.press("r", 15, .command)
                } else {
                    try app.press("\u{1b}", 53)
                }
            }

            let target = resting.bounds.height
            let distance = abs(target - before)
            try #require(distance > 100)
            #expect(abs(reader.bounds.height - before) < distance / 3)
            if opening {
                #expect(moving.host.hitTest(insideReply)?.enclosingScrollView === reader)
            }

            let deadline = ContinuousClock.now + .seconds(2)
            while abs(reader.bounds.height - target) > 0.5, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
                moving.host.needsLayout = true
                moving.host.layoutSubtreeIfNeeded()
            }
            try #require(abs(reader.bounds.height - target) <= 0.5)
        }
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

    @Test func foldingImmediatelyStopsAtThePreview() async throws {
        let app = TestWindow()
        defer { app.close() }
        let reader = try #require(app.host.hitTest(CGPoint(x: 900, y: 220))?.enclosingScrollView)
        let original = reader.bounds.height
        try app.press("r", 15, .command)
        try app.press("\u{1b}", 53)
        try #require(app.workspace.folded != nil)
        var smallest = reader.bounds.height
        let deadline = ContinuousClock.now + .milliseconds(500)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            app.host.needsLayout = true
            app.host.layoutSubtreeIfNeeded()
            smallest = min(smallest, reader.bounds.height)
        }
        #expect(reader.bounds.height < original)
        #expect(reader.bounds.height - smallest <= 1)
    }

    @Test func newMessageBorderHugsTheComposer() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("n", 45, .command)
        let scroll = try #require(app.workspace.editor?.bodyView.enclosingScrollView)
        let field = app.frame(of: scroll)
        let image = try SurfaceImage(app.host)
        let border = image.color(at: CGPoint(x: field.minX - 16, y: field.midY))
        let margin = image.color(at: CGPoint(x: field.minX - 20, y: field.midY))
        #expect(border.differs(from: margin))
    }

    @Test func wideningAFoldingReplyKeepsThePreviewCovered() throws {
        func showsPreview(reduceMotion: Bool) throws -> Bool {
            let workspace = Workspace()
            workspace.run(.reply)
            let view = OffscreenSurface(
                WideningReply(workspace: workspace)
                    .environment(\._accessibilityReduceMotion, reduceMotion)
                    .transaction { $0.animation = $0.animation?.delay(10) }
                    .background(.background),
                size: CGSize(width: 1_000, height: 400), dark: false)
            defer { view.close() }
            _ = try view.image()
            workspace.run(.fold)
            try #require(workspace.folded != nil)
            let image = try view.image()
            let label = CGRect(x: 28, y: 354, width: 70, height: 24)
            let background = image.color(at: label.origin)
            return image.strongestColor(in: label, on: background).differs(from: background)
        }
        #expect(try !showsPreview(reduceMotion: false))
        #expect(try showsPreview(reduceMotion: true))
    }

    @Test(arguments: [0, 0.4, 0.8])
    func aFoldingReplyShowsItsWordsWithoutASnapshot(progress: Double) async throws {
        func folding(from sender: String = "one@example.com", _ text: String = "See you at ten.") async throws
            -> [SampledColor]
        {
            let workspace = Workspace()
            workspace.run(.reply)
            let editor = try #require(workspace.editor)
            editor.draft.from = sender
            // The first line can still graze the card edge at 80%. Vary the second
            // line so that any change then would come from the folded preview.
            editor.draft.body = "Hi there,\n" + text
            var heights: [CGFloat] = []
            let view = OffscreenSurface(
                DraftSurface(workspace: workspace)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { heights.append($0) }
                    .frame(width: 700, height: 400, alignment: .bottom)
                    .environment(\._accessibilityReduceMotion, false)
                    .transaction { if $0.animation != nil { $0.animation = Animation(Held(progress: progress)) } }
                    .background(.background),
                size: CGSize(width: 700, height: 400), dark: false)
            defer { view.close() }
            _ = try view.image()
            let expanded = try #require(heights.last)
            try #require(editor.bodyView.enclosingScrollView).removeFromSuperview()
            workspace.run(.fold)
            var image = try view.image()
            for _ in 0..<20 where progress > 0 && heights.last == expanded {
                RunLoop.letSwiftUIApplyPendingState()
                image = try await view.updatedImage()
            }
            try #require((heights.last == expanded) == (progress == 0))
            return stride(from: 0, to: 400, by: 1).flatMap { row in
                stride(from: 0, to: 700, by: 1).map { image.color(at: CGPoint(x: $0, y: row)) }
            }
        }
        let shown = try await folding()
        #expect(try await folding() == shown)
        #expect(try await folding(from: "two@example.com") != shown)
        let showsBody = try await folding("Lunch on Friday?") != shown
        #expect(showsBody == (progress < 0.5))
    }

    @Test func foldingWithoutASnapshotKeepsTheCaretAndFocus() async throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        let body = editor.bodyView
        try await app.waitForFocus(on: body)
        try app.insert("See you at ten.")
        let caret = NSRange(location: 7, length: 0)
        body.setSelectedRange(caret)
        try #require(body.enclosingScrollView).removeFromSuperview()
        try app.press("\u{1b}", 53)
        try #require(app.workspace.folded === editor)
        #expect(app.window.firstResponder !== body && body.window == nil)
        try app.press("r", 15, .command)
        #expect(editor.bodyView === body && body.selectedRange() == caret)
        try await app.waitForFocus(on: body)
        try app.insert(" there")
        #expect(editor.draft.body == "See you there at ten.")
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

private nonisolated struct Held: CustomAnimation {
    let progress: Double

    func animate<V: VectorArithmetic>(value: V, time _: TimeInterval, context _: inout AnimationContext<V>) -> V? {
        value.scaled(by: progress)
    }
}

private struct WideningReply: View {
    let workspace: Workspace

    var body: some View {
        DraftSurface(workspace: workspace)
            .frame(width: workspace.editor == nil ? 1_000 : 500, height: 400, alignment: .bottom)
    }
}
