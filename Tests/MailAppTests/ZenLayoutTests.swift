import AppKit
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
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
}

@MainActor
private final class PaneWindow {
    struct Panes: Equatable {
        let list: CGRect
        let reader: CGRect
    }

    private let app: TestWindow
    var workspace: Workspace { app.workspace }
    var host: NSView { app.host }
    var table: ConversationTable? { app.table }

    init(width: CGFloat) {
        app = TestWindow(workspace: Workspace(threads: SampleMail.work(count: 40)))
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

    func settle() async throws { _ = try await layouts() }

    private func layOut() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }
}
