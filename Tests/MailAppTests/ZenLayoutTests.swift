import AppKit
import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized, .restartsStoppedRunLoop)
struct ZenLayoutTests {
    nonisolated static let windows: [(width: CGFloat, list: CGFloat)] = [(910, 340), (1220, 390)]

    @Test(arguments: windows, [nil, 300])
    func theListKeepsItsWidthAfterALongStayInZen(
        window: (width: CGFloat, list: CGFloat), dragged: CGFloat?
    ) async throws {
        let app = PaneWindow(width: window.width)
        defer { app.close() }
        try await app.settle()
        #expect(try app.panes.list.width == window.list)
        if let dragged {
            try app.split.setPosition(dragged, ofDividerAt: 0)
            try await app.settle()
            #expect(try app.panes.list.width == dragged)
        }
        app.workspace.run(.reply)
        try await app.settle()
        let table = try #require(app.table)
        table.scroll(NSPoint(x: 0, y: table.rowHeight * 3 + 7))
        let before = try app.panes
        let place = table.visibleRect
        let reply = try app.replyFrame
        for _ in 0..<2 {
            app.workspace.run(.zen)
            try await app.settle()
            let zen = try app.panes
            #expect(zen.reader == app.host.bounds && zen.list.maxX <= 0 && zen.list.width == before.list.width)
            try app.commitPaneWidths()
            app.workspace.run(.zen)
            try await app.settle()
            #expect(try app.panes == before)
            #expect(try app.replyFrame == reply)
            #expect(table.visibleRect == place && table.selectedRow == 0)
        }
    }

    @Test(arguments: windows)
    func zenChangesTheWholeLayoutAtOnce(window: (width: CGFloat, list: CGFloat)) async throws {
        let app = PaneWindow(width: window.width)
        defer { app.close() }
        try await app.settle()
        let before = try app.panes
        app.workspace.run(.zen)
        let entering = try await app.layouts()
        #expect(entering.count == 2 && entering.first == before && entering.last?.reader == app.host.bounds)
        try app.commitPaneWidths()
        app.workspace.run(.zen)
        #expect(try await app.layouts() == entering.reversed())
    }

    @Test func theListKeepsItsWidthWhenTheWindowChangesDuringZen() async throws {
        let app = PaneWindow(width: 1220)
        defer { app.close() }
        try app.split.setPosition(320, ofDividerAt: 0)
        app.workspace.run(.zen)
        for width in [910, 1400, 1000] as [CGFloat] {
            app.resize(to: width)
            try await app.settle()
            #expect(try app.panes.reader == app.host.bounds)
            try app.commitPaneWidths()
        }
        app.workspace.run(.zen)
        try await app.settle()
        #expect(try app.panes.list.width == 320)
    }

    @Test(arguments: windows)
    func theListKeepsItsWidthWhileTheSidebarIsHidden(window: (width: CGFloat, list: CGFloat)) async throws {
        let app = PaneWindow(width: window.width)
        defer { app.close() }
        try await app.settle()
        let before = try app.panes
        app.workspace.run(.sidebar)
        try await app.settle()
        #expect(try app.panes.list.minX == 0)
        try app.commitPaneWidths()
        app.workspace.run(.sidebar)
        try await app.settle()
        #expect(try app.panes == before)
    }

    @Test(arguments: [nil, 370, 320], [false, true])
    func theListRegainsItsWidthAfterALongStayInANarrowWindow(dragged: CGFloat?, zen: Bool) async throws {
        let app = PaneWindow(width: 1220)
        defer { app.close() }
        try await app.settle()
        if let dragged {
            try app.split.setPosition(dragged, ofDividerAt: 0)
            try await app.settle()
        }
        let before = try app.panes
        #expect(before.list.width == dragged ?? 390)
        for _ in 0..<2 {
            app.resize(to: 910)
            try await app.settle()
            #expect(try app.panes.list.width == min(before.list.width, 340))
            try app.commitPaneWidths()
            if zen {
                app.workspace.run(.zen)
                try await app.settle()
                try app.commitPaneWidths()
            }
            app.resize(to: 1220)
            try await app.settle()
            if zen { app.workspace.run(.zen) }
            try await app.settle()
            #expect(try app.panes == before)
        }
    }

    @Test func draggingInANarrowWindowReplacesTheWiderWidth() async throws {
        let app = PaneWindow(width: 1220)
        defer { app.close() }
        try await app.settle()
        app.resize(to: 910)
        try await app.settle()
        try app.commitPaneWidths()
        for width in [310, 340] as [CGFloat] {
            try app.split.setPosition(width, ofDividerAt: 0)
            try await app.settle()
            #expect(try app.panes.list.width == width)
        }
        app.resize(to: 1220)
        try await app.settle()
        #expect(try app.panes.list.width == 340)
    }

    @Test(arguments: [nil, 370, 320])
    func switchingAccountsInZenKeepsTheListWidth(dragged: CGFloat?) async throws {
        let suite = UUID().uuidString
        let root = URL.currentDirectory().appending(path: ".local/tests/" + suite)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let accounts = [
            PreviewAccount(identity: .init(provider: .gmail, address: "work@preview.example"), client: OneMessage()),
            PreviewAccount(identity: .init(provider: .iCloud, address: "home@preview.example"), client: OneMessage()),
        ]
        let session = MailSession(preview: MailPreview(accounts: accounts, root: root, defaultsSuite: suite))
        await session.open()
        let center = session.accounts
        let work = try #require(center.current)
        let app = PaneWindow(width: 1220, workspace: work, accounts: center)
        defer { app.close() }
        try await app.settle()
        if let dragged {
            try app.split.setPosition(dragged, ofDividerAt: 0)
            try await app.settle()
        }
        let before = try app.panes
        #expect(before.list.width == dragged ?? 390)
        work.run(.zen)
        try await app.settle()
        try app.commitPaneWidths()

        work.run(.space(.personal))
        try await app.settle()
        let personal = try #require(center.current)
        #expect(personal !== work && !personal.zen)
        #expect(try app.panes == before)
        try app.commitPaneWidths()

        personal.run(.space(.work))
        try await app.settle()
        #expect(center.current === work && work.zen)
        #expect(try app.panes.reader == app.host.bounds && app.panes.list.maxX <= 0)
        try app.commitPaneWidths()
        work.run(.zen)
        try await app.settle()
        #expect(try app.panes == before)
    }

    @Test(arguments: windows)
    func zenHidesTheListPastTheRightEdgeWhenMirrored(window: (width: CGFloat, list: CGFloat)) async throws {
        let app = PaneWindow(width: window.width, direction: .rightToLeft)
        defer { app.close() }
        try await app.settle()
        try app.commitPaneWidths()
        try await app.settle()
        let before = try app.panes
        try #require(before.reader.minX == 0 && before.list.minX > before.reader.maxX)
        #expect(before.list.width == window.list)
        for _ in 0..<2 {
            app.workspace.run(.zen)
            try await app.settle()
            #expect(try app.panes.reader == app.host.bounds && app.panes.list.minX >= window.width)
            try app.commitPaneWidths()
            app.workspace.run(.zen)
            try await app.settle()
            #expect(try app.panes == before)
        }
    }
}

private actor OneMessage: MailProviderClient {
    func inbox(limit _: Int) -> [RemoteMessage] {
        let raw = "From: Alex <alex@example.com>\r\nSubject: Preview\r\n\r\nSynthetic mail"
        return [RemoteMessage(id: "preview", raw: Data(raw.utf8), unread: true)]
    }

    func submit(_: OutgoingMail) {
        Issue.record("Preview mail must never be submitted.")
    }
}

@MainActor
private final class PaneWindow {
    struct Panes: Equatable {
        let list: CGRect
        let reader: CGRect
    }

    private let app: TestWindow
    let host: NSView
    var workspace: Workspace { app.workspace }
    var table: ConversationTable? { app.table }

    init(
        width: CGFloat, workspace: Workspace? = nil, accounts: AccountCenter? = nil,
        direction: LayoutDirection = .leftToRight
    ) {
        app = TestWindow(
            workspace: workspace ?? Workspace(threads: SampleMail.work(count: 40)), accounts: accounts)
        host =
            direction == .leftToRight
            ? app.host
            : NSHostingView(
                rootView: MailWindow(workspace: app.workspace).environment(\.layoutDirection, direction))
        app.window.contentView = host
        resize(to: width)
    }

    func close() { app.close() }

    var split: NSSplitView {
        get throws {
            func find(in view: NSView) -> NSSplitView? {
                view as? NSSplitView ?? view.subviews.lazy.compactMap(find).first
            }
            return try #require(find(in: host))
        }
    }

    var panes: Panes {
        get throws {
            let frames = try split.arrangedSubviews.map { host.convert($0.bounds, from: $0) }
            try #require(frames.count == 2)
            return Panes(list: frames[0], reader: frames[1])
        }
    }

    var replyFrame: CGRect {
        get throws {
            let reply = try #require(workspace.editor?.bodyView.enclosingScrollView)
            return host.convert(reply.bounds, from: reply)
        }
    }

    func resize(to width: CGFloat) {
        app.window.setContentSize(CGSize(width: width, height: 720))
        layOut()
    }

    func commitPaneWidths() throws {
        let list = try #require(try split.arrangedSubviews.first)
        try split.setPosition(list.frame.width, ofDividerAt: 0)
        layOut()
    }

    func layouts() async throws -> [Panes] {
        var seen = [try panes]
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(5))
            layOut()
            let current = try panes
            if current != seen.last { seen.append(current) }
        }
        return seen
    }

    func settle() async throws {
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(50))
            layOut()
        }
    }

    private func layOut() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }
}
