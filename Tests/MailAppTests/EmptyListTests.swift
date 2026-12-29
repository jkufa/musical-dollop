import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct EmptyListTests {
    enum EmptySection: CaseIterable {
        case focus, personalFocus, unread, allMail, category, noMatches

        var title: String {
            switch self {
            case .focus: "Focus is clear in Work"
            case .personalFocus: "Focus is clear in Personal"
            case .unread, .allMail, .category: "No messages"
            case .noMatches: "No matches"
            }
        }

        @MainActor
        func open(in workspace: Workspace) {
            switch self {
            case .focus: break
            case .personalFocus:
                workspace.run(.space(.personal))
                workspace.run(.settle)
            case .unread: workspace.choose(.unread)
            case .allMail: workspace.choose(.allMail)
            case .category: workspace.chooseCategory("Travel")
            case .noMatches: workspace.filter("No match in this inbox")
            }
        }
    }

    @Test func searchingAgainWhileWritingStillSaysNothingMatched() async throws {
        let app = TestWindow(accessibility: true)
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.press("f", 3, .command)
        try await app.pause()
        try app.typeInSearch("No match in this inbox")
        try await app.pause()
        #expect(app.emptyMessages == [.init("No matches", in: .reader)])

        try app.press("n", 45, .command)
        try await app.pause()
        #expect(app.emptyMessages == [.init("No matches", in: .list)])
        let editor = try #require(app.workspace.editor)
        try app.type("\t", 48)
        let subject = try app.searchEditor()
        subject.insertText("See you soon", replacementRange: subject.selectedRange())
        subject.setSelectedRange(NSRange(location: 4, length: 3))

        try app.press("f", 3, .command)
        try await app.pause()
        #expect(try app.searchEditor().string == "No match in this inbox")
        #expect(app.emptyMessages == [.init("No matches", in: .list)])
        #expect(app.workspace.editor === editor)

        try app.press("\u{1b}", 53)
        try await app.pause()
        #expect(app.emptyMessages.isEmpty && app.workspace.editor === editor)
        #expect(try app.searchEditor().selectedRange() == NSRange(location: 4, length: 3))
        try app.type("e", 14)
        #expect(editor.draft.subject == "See e soon" && editor.draft.recipient.isEmpty)
    }

    @Test(arguments: EmptySection.allCases)
    func theListTakesOverTheEmptyMessageOnlyWhileANewMessageHidesTheReader(section: EmptySection) async throws {
        let app = TestWindow(
            workspace: section == .noMatches ? Workspace() : Workspace(threads: []), accessibility: true)
        defer { app.close() }
        section.open(in: app.workspace)
        try await app.pause()
        try #require(app.workspace.rowCount == 0)
        let table = try #require(app.table)
        let frame = table.convert(table.visibleRect, to: app.host)
        for _ in 0..<2 {
            #expect(app.emptyMessages == [.init(section.title, in: .reader)])
            app.workspace.run(.compose)
            try await app.pause()
            #expect(app.emptyMessages == [.init(section.title, in: .list)])
            #expect(table.convert(table.visibleRect, to: app.host) == frame)
            app.workspace.run(.fold)
            try await app.pause()
        }
    }

    @Test func eachSpaceKeepsItsOwnMessage() async throws {
        let app = TestWindow(accessibility: true)
        defer { app.close() }
        app.workspace.filter("No match in this inbox")
        app.workspace.run(.compose)
        try await app.pause()
        #expect(app.emptyMessages == [.init("No matches", in: .list)])
        app.workspace.run(.space(.personal))
        app.workspace.run(.compose)
        try await app.pause()
        #expect(app.workspace.rowCount > 0 && app.emptyMessages.isEmpty)
        app.workspace.run(.space(.work))
        try await app.pause()
        #expect(app.emptyMessages == [.init("No matches", in: .list)])
    }

    @Test func zenHidesTheMessageWithTheList() async throws {
        let app = TestWindow(accessibility: true)
        defer { app.close() }
        app.workspace.filter("No match in this inbox")
        app.workspace.run(.compose)
        for messages in [[], [EmptyMessage("No matches", in: .list)]] {
            app.workspace.run(.zen)
            try await app.pause()
            #expect(app.emptyMessages == messages)
        }
    }

    @Test func aSearchThatIsStillRunningLeavesTheListAlone() async throws {
        let app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: 1_000)), accessibility: true)
        defer { app.close() }
        let workspace = app.workspace
        workspace.run(.compose)
        workspace.filter("No match in this inbox")
        let search = try #require(workspace.session.searchTask)
        #expect(workspace.emptyListTitle == nil && workspace.rowCount == 1_000)
        workspace.run(.compose)
        await search.value
        try await app.pause()
        #expect(workspace.rowCount == 1_000 && app.emptyMessages.isEmpty)

        workspace.filter("No match in this inbox")
        await workspace.session.searchTask?.value
        #expect(workspace.emptyListTitle == nil && workspace.rowCount == 0)
        workspace.run(.compose)
        try await app.pause()
        #expect(app.emptyMessages == [.init("No matches", in: .list)])
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func theMessageIsReadableAndClicksReachTheList(appearance: NSAppearance.Name) async throws {
        let app = TestWindow(accessibility: true)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: appearance)
        app.workspace.filter("No match in this inbox")
        app.workspace.run(.compose)
        try await app.pause()
        let message = try #require(app.emptyControls.first)
        let frame = app.frame(of: message)
        let table = try #require(app.table)
        let list = table.convert(table.visibleRect, to: app.host)
        #expect(list.contains(frame) && abs(frame.midX - list.midX) <= 1)
        #expect(try SurfaceImage(app.host).textContrast(in: frame) >= 4.5)
        let hit = app.host.hitTest(app.host.convert(CGPoint(x: frame.midX, y: frame.midY), to: app.host.superview))
        #expect(hit?.isDescendant(of: try #require(table.enclosingScrollView)) == true)
    }
}

private enum Pane { case list, reader }

private struct EmptyMessage: Equatable {
    let text: String
    let pane: Pane

    init(_ text: String, in pane: Pane) {
        self.text = text
        self.pane = pane
    }
}

extension TestWindow {
    fileprivate func pause() async throws {
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(10))
            layOut()
        }
    }

    fileprivate var emptyControls: [SheetControl] {
        let titles = Set(EmptyListTests.EmptySection.allCases.map(\.title))
        return SheetControl.all(in: host).filter { control in
            control.role == .staticText && !titles.isDisjoint(with: [control.text, control.name])
        }
    }

    fileprivate var emptyMessages: [EmptyMessage] {
        let edge = table.map { $0.convert($0.visibleRect, to: host).maxX } ?? 0
        return emptyControls.map { control in
            EmptyMessage(
                control.text.isEmpty ? control.name : control.text, in: frame(of: control).midX < edge ? .list : .reader
            )
        }
    }

    fileprivate func frame(of control: SheetControl) -> CGRect {
        host.convert(window.convertFromScreen(control.frame), from: nil)
    }
}
