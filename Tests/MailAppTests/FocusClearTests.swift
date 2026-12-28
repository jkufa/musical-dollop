import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct FocusClearTests {
    enum QuietArrival: CaseIterable {
        case launch, refresh, section, collection, space, foldedDraft

        @MainActor
        func perform(in app: TestWindow) throws {
            let workspace = app.workspace
            switch self {
            case .launch: break
            case .refresh:
                workspace.session.mail.file(in: .settled)
                workspace.session.mail.discardFocusUndo()
            case .section:
                try app.visit {
                    workspace.choose(.allMail)
                } back: {
                    workspace.choose(.inbox)
                }
            case .collection:
                try app.visit {
                    workspace.choose(.drafts)
                } back: {
                    workspace.choose(.inbox)
                }
            case .space:
                try app.visit {
                    workspace.run(.space(.personal))
                } back: {
                    workspace.run(.space(.work))
                }
            case .foldedDraft:
                try app.visit {
                    workspace.run(.compose)
                } back: {
                    workspace.finishDraft(nil)
                }
            }
        }
    }

    private func lastThread() throws -> [MailThread] {
        [try #require(SampleMail.work().first { $0.messages.count == 1 })]
    }

    private func resting() throws -> ReaderImage {
        let app = TestWindow(workspace: Workspace(threads: []), reduceMotion: true)
        defer { app.close() }
        return try app.reader()
    }

    @Test func settlingTheLastConversationPlaysOnceAndLeavesNoReaderBehind() throws {
        let rest = try resting()
        let app = TestWindow(workspace: Workspace(threads: try lastThread()))
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        #expect(app.workspace.session.move?.clearsFocus == false)
        #expect(!app.readerScrolls)
        #expect(app.window.firstResponder === app.table)
        #expect(try app.reader() != rest)

        app.workspace.run(.compose)
        app.layout()
        app.workspace.finishDraft(nil)
        app.layout()
        #expect(try app.reader() == rest)
    }

    @Test(arguments: QuietArrival.allCases)
    func arrivingWithoutClearingFocusStartsAtRest(_ arrival: QuietArrival) throws {
        let rest = try resting()
        let app = TestWindow(workspace: Workspace(threads: arrival == .refresh ? try lastThread() : []))
        defer { app.close() }
        try arrival.perform(in: app)
        app.layout()
        try #require(app.workspace.mailbox == .inbox && app.workspace.inbox.threads.isEmpty)
        #expect(try app.reader() == rest)
    }

    @Test func reduceMotionStartsAtRestAndStillSpendsTheCue() throws {
        let rest = try resting()
        let app = TestWindow(workspace: Workspace(threads: try lastThread()), reduceMotion: true)
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        #expect(app.workspace.session.move?.clearsFocus == false)
        #expect(try app.reader() == rest)
    }

    @Test(arguments: [false, true])
    func undoRemovesTheClearStateAtOnceAndEachClearingIsNew(reduceMotion: Bool) throws {
        let rest = try resting()
        let app = TestWindow(workspace: Workspace(threads: try lastThread()), reduceMotion: reduceMotion)
        defer { app.close() }
        try app.focus(ConversationTable.self)
        let thread = try #require(app.workspace.inbox.selected?.id)
        try #require(app.readerScrolls)
        for _ in 0..<5 {
            try app.press("e", 14)
            #expect(app.workspace.inbox.selected == nil && !app.readerScrolls)
            #expect(try (app.reader() == rest) == reduceMotion)
            try app.press("z", 6, .command)
            #expect(app.workspace.inbox.selected?.id == thread)
            #expect(app.window.firstResponder === app.table)
        }
    }

    @Test func undoAndSettleBeforeTheNextFrameCannotReplayLater() throws {
        let rest = try resting()
        let app = TestWindow(workspace: Workspace(threads: try lastThread()))
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        app.workspace.run(.undo)
        app.workspace.run(.settle)
        try #require(app.workspace.session.move?.clearsFocus == true)
        app.layout()
        #expect(app.workspace.session.move?.clearsFocus == false)
        app.workspace.run(.compose)
        app.layout()
        app.workspace.finishDraft(nil)
        app.layout()
        #expect(try app.reader() == rest)
    }
}

private struct ReaderImage: Equatable, CustomTestStringConvertible {
    let colors: [SampledColor]
    var testDescription: String { "\(Set(colors).count) colors" }
}

extension TestWindow {
    fileprivate func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    fileprivate func visit(_ leave: () -> Void, back: () -> Void) throws {
        leave()
        layout()
        back()
    }

    fileprivate var readerCenter: CGPoint { CGPoint(x: 900, y: 385) }

    fileprivate var readerScrolls: Bool { host.hitTest(readerCenter)?.enclosingScrollView != nil }

    fileprivate func reader() throws -> ReaderImage {
        let image = try SurfaceImage(host)
        let columns = stride(from: readerCenter.x - 140, through: readerCenter.x + 140, by: 1)
        let rows = stride(from: readerCenter.y - 60, through: readerCenter.y + 50, by: 1)
        return ReaderImage(colors: rows.flatMap { row in columns.map { image.color(at: CGPoint(x: $0, y: row)) } })
    }
}
