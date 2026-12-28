import AppKit
import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
struct ViewedTests {
    private func unread(in workspace: Workspace) throws -> [MailThread] {
        let threads = workspace.inbox.threads.filter { workspace.session.mail.isUnread($0) }
        try #require(threads.count > 1)
        return threads
    }

    @Test func clickingAndMovingClearTheDotAndSaveIt() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        let threads = try unread(in: workspace)
        workspace.select(threads[0].id)
        #expect(!workspace.session.mail.isUnread(threads[0]))
        #expect(workspace.session.mail.isUnread(threads[1]))
        #expect(threads[0].unread)
        let index = try #require(workspace.inbox.threads.firstIndex(of: threads[1]))
        workspace.select(workspace.inbox.threads[index - 1].id)
        workspace.run(.next)
        #expect(workspace.inbox.selected == threads[1])
        #expect(!workspace.session.mail.isUnread(threads[1]))
        let reopened = Workspace(database: database)
        #expect(!reopened.session.mail.isUnread(threads[0]))
        #expect(!reopened.session.mail.isUnread(threads[1]))
    }

    @Test func clickingTheConversationAlreadyOpenClearsItsDot() throws {
        let workspace = Workspace()
        workspace.choose(.unread)
        let first = try #require(workspace.inbox.selected)
        #expect(workspace.session.mail.isUnread(first))
        workspace.select(first.id)
        #expect(!workspace.session.mail.isUnread(first))
        #expect(workspace.inbox.selected == first)
    }

    @Test func aNewDraftHidesTheConversationSoItStaysUnread() throws {
        let workspace = Workspace()
        workspace.choose(.unread)
        let first = try #require(workspace.inbox.selected)
        workspace.run(.compose)
        #expect(workspace.openUnread == nil)
        workspace.markViewed()
        #expect(workspace.session.mail.isUnread(first))
    }

    @Test(arguments: [true, false]) func onlyAnActiveWindowClearsTheDotAfterAPause(active: Bool) async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.choose(.unread)
        let first = try #require(workspace.inbox.selected)
        let host = NSHostingView(
            rootView: Color.clear.modifier(ViewedAfterPause(workspace: workspace, pause: .milliseconds(20)))
                .environment(\.appearsActive, active))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let deadline = ContinuousClock.now + (active ? .seconds(30) : .milliseconds(300))
        while workspace.session.mail.isUnread(first), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(workspace.session.mail.isUnread(first) == !active)
    }

    private func wait(_ limit: Duration = .seconds(30), until done: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while try !done(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func leavingUnreadForACollectionDropsOpenedMail() throws {
        let workspace = Workspace()
        workspace.choose(.unread)
        let first = try #require(workspace.inbox.selected)
        workspace.select(first.id)
        #expect(workspace.inbox.threads.contains(first))
        workspace.choose(.drafts)
        workspace.choose(.unread)
        #expect(!workspace.inbox.threads.contains(first))
        #expect(!workspace.inbox.threads.isEmpty)
    }

    @Test func aFailedSaveIsRetriedFromAConversationAlreadyRead() throws {
        let root = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        defer { #expect(throws: Never.self) { try FileManager.default.removeItem(at: root) } }
        let url = root.appending(path: "mail.sqlite")
        let database = try MailDatabase(url: url)
        let workspace = Workspace(database: database)
        let first = try unread(in: workspace)[0]
        let known = try #require(workspace.inbox.threads.first { !$0.unread })
        let other = try MailDatabase(url: url)
        try other.transaction { workspace.select(first.id) }
        #expect(!workspace.session.mail.isUnread(first))
        #expect(workspace.session.mail.hasUnsavedViews)
        workspace.select(known.id)
        #expect(!workspace.session.mail.hasUnsavedViews)
        let reopened = Workspace(database: other)
        #expect(!reopened.session.mail.isUnread(first))
    }

    @Test func thePauseWaitsForThePaletteAndFollowsReplacedMail() async throws {
        _ = NSApplication.shared
        func thread(_ messages: [Int]) throws -> MailThread {
            let notes = messages.map { id in
                MailMessage(
                    id: id, sender: "Alex", address: "alex@example.com", timestamp: "", body: .plain("Note"),
                    order: MailOrder(date: Date(timeIntervalSince1970: TimeInterval(id)), position: 0))
            }
            let latest = try #require(notes.last)
            return MailThread(
                id: 1, subject: "Plans", preview: "", unread: true, earlier: notes.dropLast(), latest: latest)
        }
        func account(_ thread: MailThread) -> AccountMail {
            AccountMail(space: .work, threads: [thread], samplesAllowed: false)
        }
        let original = try thread([1, 9])
        let empty = AccountMail(space: .personal, threads: [], samplesAllowed: false)
        let workspace = Workspace(
            PreparedWorkspace(work: account(original), personal: empty, file: nil, database: try MailDatabase()))
        workspace.togglePalette()
        let host = NSHostingView(
            rootView: Color.clear.modifier(ViewedAfterPause(workspace: workspace, pause: .milliseconds(20)))
                .environment(\.appearsActive, true))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await wait(.milliseconds(300)) { !workspace.session.mail.isUnread(original) }
        #expect(workspace.session.mail.isUnread(original))
        workspace.togglePalette()
        try await wait { !workspace.session.mail.isUnread(original) }
        #expect(!workspace.session.mail.isUnread(original))
        let replied = try thread([1, 12])
        workspace.session.mail.updateInbox(from: account(replied))
        #expect(workspace.session.mail.isUnread(replied))
        try await wait { !workspace.session.mail.isUnread(replied) }
        #expect(!workspace.session.mail.isUnread(replied))
    }

    @Test func theMailWindowClearsTheOpenRowAfterThePause() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.choose(.unread)
        let host = NSHostingView(rootView: MailWindow(workspace: workspace).environment(\.appearsActive, true))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 720), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let table = try #require(conversations(in: host))
        let rows = (0...1).compactMap { row in
            table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSHostingView<InboxRow>
        }
        try #require(rows.count == 2)
        try await wait(.seconds(30)) { !rows[0].rootView.unread }
        let states = rows.map(\.rootView.unread)
        #expect(states == [false, true])
    }

    private func conversations(in view: NSView) -> ConversationTable? {
        (view as? ConversationTable) ?? view.subviews.lazy.compactMap { conversations(in: $0) }.first
    }

    @Test func movingWithTheKeyboardClearsTheRowAtOnce() throws {
        let workspace = Workspace()
        workspace.choose(.unread)
        let app = TestWindow(workspace: workspace)
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let second = try app.row(1)
        let before = second.rootView.unread
        try app.press("j", 38)
        let after = second.rootView.unread
        #expect(before)
        #expect(!after)
        #expect(app.table?.selectedRow == 1)
    }
}
