import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct ListAccessibilityTests {
    private static let inbox = ExposedList(role: .table, name: "Conversations")

    @Test func onlyTheVisibleListIsExposedByName() async throws {
        let app = MailboxWindow(workspace: try Self.filled())
        defer { app.close() }
        for section in [Mailbox.inbox, .drafts, .outbox, .reminders, .allMail, .drafts, .inbox] {
            await app.choose(section)
            #expect(app.exposedLists == [Self.list(in: section)], "\(section)")
            #expect(app.workspace.rowCount > 0)
        }
    }

    @Test(arguments: [Mailbox.drafts, .outbox, .reminders])
    func collectionsKeepTheirNameWhenTheirRowsChange(section: Mailbox) async throws {
        let app = MailboxWindow(workspace: try Self.filled())
        defer { app.close() }
        await app.choose(section)
        app.workspace.moveSelection(by: 1)
        await app.settle()
        #expect(app.exposedLists == [Self.list(in: section)])
        for query in ["nothing like this", ""] {
            app.workspace.session.collectionSearch = query
            await app.settle()
            #expect((app.workspace.rowCount == 0) == !query.isEmpty)
            #expect(app.exposedLists == [Self.list(in: section)])
        }
        app.workspace.run(.space(.personal))
        await app.choose(section)
        #expect(app.workspace.rowCount == 0 && app.exposedLists == [Self.list(in: section)])
    }

    @Test(arguments: [Mailbox.inbox, .drafts])
    func zenExposesNoListUntilItEnds(section: Mailbox) async throws {
        let app = MailboxWindow(workspace: try Self.filled())
        defer { app.close() }
        await app.choose(section)
        for lists in [[], [Self.list(in: section)]] {
            app.workspace.run(.zen)
            await app.settle()
            #expect(app.exposedLists == lists)
        }
    }

    @Test func switchingKeepsTheInboxPlaceAndLeavesFocusAlone() async throws {
        let app = MailboxWindow(workspace: try Self.filled(threads: 60))
        defer { app.close() }
        let table = try #require(app.table(ConversationTable.self))
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: 20).minY + 7))
        let place = table.visibleRect
        let selected = table.selectedRow
        try #require(app.window.makeFirstResponder(table))
        for section in [Mailbox.drafts, .outbox, .reminders] {
            await app.choose(section)
            #expect(app.window.firstResponder === app.window)
            #expect(table.visibleRect == place && table.selectedRow == selected)
        }
        await app.choose(.inbox)
        #expect(app.window.firstResponder === app.window)
        #expect(table.visibleRect == place && table.selectedRow == selected)
    }

    @Test func tabReachesOnlyTheExposedList() async throws {
        let app = MailboxWindow(workspace: try Self.filled())
        defer { app.close() }
        for section in [Mailbox.inbox, .drafts, .outbox, .reminders, .inbox] {
            await app.choose(section)
            app.window.makeFirstResponder(nil)
            var reached: [NSTableView] = []
            for _ in 0..<80 where reached.count < 2 {
                app.window.selectNextKeyView(nil)
                await Task.yield()
                if let table = app.window.firstResponder as? NSTableView { reached.append(table) }
            }
            try #require(reached.count == 2, "Tab didn’t return to \(section)")
            let lists = Set(reached.map { ExposedList(role: $0.accessibilityRole(), name: $0.accessibilityLabel()) })
            #expect(lists == [Self.list(in: section)])
        }
    }

    private static func list(in section: Mailbox) -> ExposedList {
        section.isCollection ? ExposedList(role: .outline, name: section.rawValue) : inbox
    }

    private static func filled(threads: Int = 12) throws -> Workspace {
        let workspace = Workspace(threads: SampleMail.inbox(count: threads))
        for time in [MailCommand.later, .tomorrow] {
            workspace.choose(.inbox)
            workspace.run(.snooze)
            workspace.run(time)
            workspace.run(.reply)
            workspace.editor?.draft.body = "Here you go."
            workspace.run(.schedule)
            workspace.run(time)
            var draft = Draft(space: .work)
            draft.subject = "Proof notes"
            _ = workspace.library.start(draft)
        }
        workspace.choose(.inbox)
        for section in [Mailbox.drafts, .outbox, .reminders] {
            try #require(workspace.collectionCount(section) == 2)
        }
        return workspace
    }
}

private struct ExposedList: Hashable {
    let role: NSAccessibility.Role?
    let name: String?
}

@MainActor
private final class MailboxWindow {
    let workspace: Workspace
    let window: KeyTestWindow
    private let host: NSView

    init(workspace: Workspace) {
        _ = NSApplication.shared
        self.workspace = workspace
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 720), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: MailWindow(workspace: workspace).environment(\.accessibilityEnabled, true))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.drawUnseen()
        window.activate()
    }

    var exposedLists: [ExposedList] {
        SheetControl.all(in: host).filter { [.table, .outline, .list].contains($0.role) }
            .map { ExposedList(role: $0.role, name: $0.name) }
    }

    func choose(_ section: Mailbox) async {
        workspace.choose(section)
        await settle()
    }

    func settle() async {
        for _ in 0..<4 {
            await Task.yield()
            RunLoop.letSwiftUIApplyPendingState()
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
    }

    func table<Table: NSTableView>(_: Table.Type) -> Table? {
        func find(_ view: NSView) -> Table? { view as? Table ?? view.subviews.lazy.compactMap(find).first }
        return find(host)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
