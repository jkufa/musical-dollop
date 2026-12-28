import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct FilingMoveTests {
    enum Action: CaseIterable {
        case settle, move, snooze, focus, send, category

        @MainActor
        func perform(in workspace: Workspace) throws {
            let thread = try #require(workspace.inbox.selected?.id)
            switch self {
            case .settle: workspace.run(.settle)
            case .move: workspace.run(.file(try #require(workspace.space.destinations.dropFirst().first)))
            case .snooze:
                workspace.run(.snooze)
                workspace.run(.later)
            case .focus: workspace.run(.toggleFocus)
            case .send:
                workspace.run(.reply)
                workspace.editor?.draft.body = "Tomorrow works."
                workspace.send()
            case .category: workspace.categorize(thread: thread, as: "Jobs")
            }
        }
    }

    private func single() throws -> [MailThread] {
        [try #require(SampleMail.work().first { $0.messages.count == 1 })]
    }

    @Test(arguments: Action.allCases)
    func everyWayOutOfTheListNamesTheConversation(_ action: Action) throws {
        let workspace = Workspace(threads: Array(try single() + SampleMail.work().suffix(3)))
        let thread = try #require(workspace.inbox.selected?.id)
        if action == .category {
            workspace.categorize(thread: thread, as: "Shopping")
            #expect(workspace.session.move == nil)
            workspace.chooseCategory("Shopping")
        }
        #expect(workspace.inbox.selected?.id == thread)
        try action.perform(in: workspace)
        let left = try #require(workspace.session.move)
        #expect(left.thread == thread && !left.clearsFocus)
        #expect(!workspace.inbox.threads.contains { $0.id == thread })
        guard action != .snooze else { return }
        workspace.run(.undo)
        let returned = try #require(workspace.session.move)
        #expect(returned.thread == thread && returned.id != left.id && !returned.clearsFocus)
        #expect(workspace.inbox.selected?.id == thread)
    }

    @Test func repeatedMovesAndUndosAreEachNew() throws {
        let workspace = Workspace()
        let threads = workspace.inbox.threads.prefix(3).map(\.id)
        var moves: [FilingMove] = []
        for command in [MailCommand.settle, .settle, .settle, .undo, .undo, .undo] {
            workspace.run(command)
            moves.append(try #require(workspace.session.move))
        }
        #expect(moves.map(\.thread) == threads + threads.reversed())
        #expect(Set(moves.map(\.id)).count == moves.count)
        #expect(moves.allSatisfy { !$0.clearsFocus })
    }

    @Test func changesThatKeepTheRowAreNotMoves() throws {
        let workspace = Workspace()
        let thread = try #require(workspace.inbox.selected)
        #expect(workspace.session.move == nil)
        workspace.categorize(thread: thread.id, as: "Jobs")
        #expect(workspace.session.move == nil)
        workspace.run(.followUp)
        workspace.run(.tomorrow)
        #expect(workspace.session.move == nil)
        let earlier = try #require(thread.messages.first)
        try #require(thread.messages.count > 1)
        workspace.correctFocus(thread: thread.id, message: earlier.id)
        #expect(workspace.session.move == nil)
        workspace.choose(.allMail)
        workspace.run(.file(.settled))
        #expect(workspace.session.mail.location(thread.id) == .settled)
        #expect(workspace.session.move == nil)
        workspace.run(.undo)
        #expect(workspace.session.move == nil)
    }

    @Test func failedSavesAreNotMoves() {
        let workspace = Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: SampleMail.work(count: 1)),
                personal: AccountMail(space: .personal, threads: []), file: nil, database: nil))
        workspace.run(.settle)
        #expect(workspace.session.notice?.isError == true && workspace.session.move == nil)
        workspace.run(.toggleFocus)
        #expect(workspace.session.notice?.isError == true && workspace.session.move == nil)
        workspace.run(.snooze)
        workspace.run(.later)
        #expect(workspace.session.notice?.isError == true && workspace.session.move == nil)
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.send()
        #expect(workspace.session.notice?.isError == true && workspace.session.move == nil)
        #expect(workspace.inbox.threads.count == 1)
    }

    @Test func anyLaterChangeEndsTheMove() throws {
        let changes: [(Workspace) -> Void] = [
            { $0.select(5) },
            { $0.run(.next) },
            { $0.filter("a") },
            { $0.choose(.allMail) },
            { $0.choose(.drafts) },
            { $0.updateRule(SenderRule(address: "nobody@example.org", kind: .block), enabled: true) },
            { $0.run(.space(.personal)) },
        ]
        for change in changes {
            let workspace = Workspace()
            workspace.run(.settle)
            #expect(workspace.work.move != nil)
            change(workspace)
            #expect(workspace.work.move == nil && workspace.personal.move == nil)
        }
    }

    @Test func undoFromAnotherSectionIsNotAMove() {
        let workspace = Workspace()
        workspace.run(.settle)
        workspace.choose(.allMail)
        workspace.run(.undo)
        #expect(workspace.mailbox == .inbox && workspace.session.move == nil)
    }

    @Test func wokenSnoozesAreNotMoves() throws {
        let workspace = Workspace(threads: try single())
        workspace.run(.snooze)
        workspace.run(.later)
        #expect(workspace.session.move?.clearsFocus == true)
        workspace.process(now: .distantFuture)
        #expect(workspace.inbox.threads.count == 1 && workspace.session.move == nil)
    }

    @Test func syncAndRulesAreNotMoves() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            workspace.run(.settle)
            #expect(workspace.session.move?.clearsFocus == true)
            await trial.receive("Hello", from: "alex@example.org")
            #expect(workspace.inbox.threads.count == 1 && workspace.session.move == nil)

            let rule = try #require(MailRule(match: .sender("alex@example.org"), include: false))
            try workspace.saveRule(rule, applying: workspace.session.mail.preview(rule, among: []))
            #expect(workspace.inbox.threads.isEmpty && workspace.session.move == nil)
            workspace.run(.undo)
            #expect(workspace.inbox.threads.count == 1 && workspace.session.move == nil)
        }
    }

    @Test(arguments: [Action.settle, .move, .snooze, .focus, .send])
    func theLastRemovalClearsFocus(_ action: Action) throws {
        let workspace = Workspace(threads: try single())
        try action.perform(in: workspace)
        #expect(workspace.inbox.threads.isEmpty && workspace.session.move?.clearsFocus == true)
        guard action != .snooze else { return }
        workspace.run(.undo)
        #expect(workspace.inbox.threads.count == 1 && workspace.session.move?.clearsFocus == false)
    }

    @Test func onlyUnfilteredFocusIsCleared() throws {
        let searched = Workspace()
        let subject = try #require(searched.inbox.selected?.subject)
        searched.filter(subject)
        try #require(searched.inbox.threads.count == 1)
        searched.run(.settle)
        #expect(searched.inbox.threads.isEmpty && searched.session.move?.clearsFocus == false)

        let thread = try #require(SampleMail.work().first { $0.messages.count > 1 })
        let conversations = Workspace(threads: [thread])
        conversations.choose(.conversations)
        conversations.run(.settle)
        #expect(conversations.inbox.threads.isEmpty && conversations.session.move?.clearsFocus == false)

        #expect(Workspace(threads: []).session.move == nil)
    }

    @Test func theClearStateSpendsItsCueOnceAndLeavesTheMoveForTheList() throws {
        let workspace = Workspace(threads: try single())
        let app = TestWindow(workspace: workspace)
        defer { app.close() }
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        let first = try #require(workspace.session.move)
        #expect(!first.clearsFocus && app.table?.numberOfRows == 0)

        try app.press("n", 45, .command)
        try app.press("\u{1b}", 53)
        #expect(workspace.editor == nil && workspace.session.move?.clearsFocus != true)

        workspace.run(.undo)
        workspace.run(.settle)
        let second = try #require(workspace.session.move)
        #expect(second.clearsFocus && second.id != first.id)
    }

    @Test func switchingBeforeTheClearStateAppearsDropsItsCue() async throws {
        let workspace = Workspace(threads: try single())
        workspace.run(.settle)
        #expect(workspace.work.move?.clearsFocus == true)
        workspace.run(.space(.personal))
        workspace.run(.space(.work))
        #expect(workspace.inbox.threads.isEmpty && workspace.session.move == nil)

        try await RuleTrial.run { trial in
            let account = trial.workspace
            account.run(.settle)
            #expect(account.session.move?.clearsFocus == true)
            account.run(.space(.work))
            #expect(trial.center.current === trial.other && account.session.move == nil)
        }
    }
}
