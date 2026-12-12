import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct InboxListTests {
    @Test func hiddenListCannotAcceptFocus() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0,
            onSelect: workspace.select, onOpen: { workspace.run(.open) }
        )
        let host = NSHostingView(rootView: list.disabled(false))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        #expect(table.acceptsFirstResponder)
        host.rootView = list.disabled(true)
        host.layoutSubtreeIfNeeded()
        #expect(!table.acceptsFirstResponder)
        host.rootView = list.disabled(false)
        host.layoutSubtreeIfNeeded()
        #expect(table.acceptsFirstResponder)
    }

    @Test func changingDensityKeepsSelectedRowInView() throws {
        _ = NSApplication.shared
        let workspace = Workspace(threads: SampleMail.inbox(count: 10_000))
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 7_199,
            onSelect: workspace.select, onOpen: { workspace.run(.open) }
        )
        let host = NSHostingView(rootView: list.environment(\.mailTheme, MailTheme(density: .comfortable)))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        let height = table.rowHeight
        let selected = table.selectedRow
        #expect(selected == 7_199)
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: selected).minY - 100))
        host.rootView = list.environment(\.mailTheme, MailTheme(density: .compact))
        host.layoutSubtreeIfNeeded()
        #expect(table.selectedRow == selected)
        #expect(table.rowHeight < height)
        #expect(table.rect(ofRow: selected).minY - table.visibleRect.minY == 100)
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: selected).maxY - table.visibleRect.height))
        host.rootView = list.environment(\.mailTheme, MailTheme(density: .comfortable))
        host.layoutSubtreeIfNeeded()
        #expect(table.selectedRow == selected)
        #expect(table.visibleRect.contains(table.rect(ofRow: selected)))
        #expect(workspace.inbox.selectedIndex == 0)
    }

    @Test func switchingSpacesRestoresTheViewportEvenWhenSelectionIsOffscreen() throws {
        _ = NSApplication.shared
        let workspace = Workspace(threads: SampleMail.work(count: 500))
        let work = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0, onSelect: workspace.select,
            onOpen: { workspace.run(.open) }, space: .work)
        let personal = InboxList(
            threads: SampleMail.inbox(count: 1), selectedIndex: 0, onSelect: workspace.select,
            onOpen: { workspace.run(.open) }, space: .personal)
        let host = NSHostingView(rootView: work)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        table.scroll(NSPoint(x: 0, y: 4_300))
        #expect(table.visibleRect.minY == 4_300)
        host.rootView = personal
        host.layoutSubtreeIfNeeded()
        #expect(table.visibleRect.minY == 0)
        host.rootView = work
        host.layoutSubtreeIfNeeded()
        #expect(table.visibleRect.minY == 4_300)
        #expect(table.selectedRow == 0)
    }

    @Test func reselectingTheOnlyRowFoldsNewMailWithoutDiscardingIt() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.run(.space(.personal))
        workspace.run(.compose)
        let draft = try #require(workspace.editor)
        draft.draft.body = "A note"
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0, onSelect: workspace.select,
            onOpen: { workspace.run(.open) }, space: .personal)
        let host = NSHostingView(rootView: list)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host) as? ConversationTable)
        #expect(table.selectedRow == 0)
        table.onReselect?()
        #expect(workspace.editor == nil)
        #expect(workspace.folded === draft)
    }

    private func inboxTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.inboxTable(in: $0) }.first
    }
}
