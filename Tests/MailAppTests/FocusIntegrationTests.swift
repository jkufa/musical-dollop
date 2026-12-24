import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct FocusIntegrationTests {
    @Test func customAppearanceAndAssignmentSurviveReloadOnlyInTheOriginalSpace() throws {
        let store = try MailDatabase()
        let workspace = Workspace(database: store)
        let thread = try #require(workspace.inbox.selected)
        let appearance = CategoryAppearance(emoji: "🧑🏽‍💻", color: .purple)
        workspace.session.categorySettings.present(for: thread.id)
        try workspace.saveCategory("Clients", appearance: appearance)
        #expect(!workspace.focusSheetOpen)
        #expect(workspace.inbox.selected == thread)
        #expect(workspace.session.mail.focusRow(for: thread).category == "Clients")

        let reopened = Workspace(database: store)
        #expect(reopened.categoryNames.contains("Clients"))
        #expect(reopened.appearance(for: "Clients") == appearance)
        reopened.chooseCategory("Clients")
        #expect(reopened.inbox.threads == [thread])
        #expect(reopened.sectionTitle == "Clients")
        reopened.run(.space(.personal))
        #expect(!reopened.categoryNames.contains("Clients"))
        #expect(try store.categoryStyles(in: .personal).isEmpty)
    }

    @Test func creatingFromSidebarDoesNotAssignAndReservedNamesAreRejected() throws {
        let workspace = Workspace()
        let thread = try #require(workspace.inbox.selected)
        for name in ["focus", "ALL MAIL", "Receipts", "Shopping", "Unread", "a\nb", String(repeating: "a", count: 65)] {
            #expect(workspace.categoryNameError(name) != nil)
        }
        workspace.session.categorySettings.present()
        try workspace.saveCategory("Research", appearance: .suggested(for: "Reading"))
        #expect(workspace.categoryNameError("research") != nil)
        #expect(workspace.session.mail.focusRow(for: thread).category == nil)
        workspace.session.categorySettings.present("Research")
        let appearance = CategoryAppearance(emoji: "🔬", color: .blue)
        try workspace.saveCategory("Research", appearance: appearance)
        #expect(workspace.appearance(for: "Research") == appearance)
    }

    @Test func rowMenuOnlyChangesTheClickedMessageAndRejectsAStaleAction() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        let workspace = app.workspace
        let first = try #require(workspace.inbox.selected)
        let table = try #require(app.table)
        let target = workspace.inbox.threads[1]
        try #require(target.messages.count == 1 && target.unread)
        let menu = try #require(table.rowMenu?(1))
        #expect(menu.items.first?.title == "Remove from Focus")
        menu.performActionForItem(at: 0)
        app.host.layoutSubtreeIfNeeded()
        #expect(workspace.inbox.selected == first)
        #expect(!workspace.inbox.threads.contains(target))
        menu.performActionForItem(at: 0)
        #expect(!workspace.inbox.threads.contains(target))
        workspace.choose(.allMail)
        #expect(workspace.inbox.threads.contains(target))
        #expect(!workspace.session.mail.focusRow(for: target).inFocus)
    }

    @Test func filteredPreviewMatchesTheEmailTargetedByTheShortcut() throws {
        let workspace = Workspace()
        let thread = try #require(workspace.inbox.selected)
        workspace.run(.toggleFocus)
        let match = workspace.session.mail.focusRow(for: thread)
        try #require(match.message.id != thread.latest.id)
        workspace.choose(.conversations)
        try #require(workspace.inbox.selected?.id == thread.id)
        #expect(workspace.session.mail.focusRow(for: thread).message.id == match.message.id)
        let reader = ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace)
        #expect(reader.focusTarget == match.message.id)
        workspace.run(.toggleFocus)
        #expect(!workspace.session.mail.isInFocus(thread: thread.id, message: match.message.id))
        #expect(!workspace.session.mail.isInFocus(thread: thread.id, message: thread.latest.id))
    }

    @Test func visibleRowReflectsEditsWhenThreadIdentifiersDoNotChange() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.focus(ConversationTable.self)
        let table = try #require(app.table)
        let workspace = app.workspace
        let thread = try #require(workspace.inbox.selected)
        func row() throws -> InboxRow {
            app.host.needsLayout = true
            app.host.layoutSubtreeIfNeeded()
            let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSHostingView<InboxRow>
            return try #require(cell?.rootView)
        }
        #expect(try row().focus?.message == thread.latest)
        workspace.run(.toggleFocus)
        let earlier = try row()
        #expect(earlier.focus?.message != thread.latest)
        #expect(!earlier.showsCategory)
        workspace.choose(.allMail)
        workspace.categorize(thread: thread.id, as: "Reading")
        let latest = try row()
        #expect(latest.showsCategory)
        #expect(latest.focus?.message == thread.latest)
        #expect(latest.focus?.category == "Reading")
    }
}
