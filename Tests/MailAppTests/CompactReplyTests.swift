import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

private struct OfflineClient: MailProviderClient {
    func inbox(limit _: Int) -> [RemoteMessage] { [] }
    func submit(_: OutgoingMail) throws { throw ProviderError.offline }
}

@MainActor
@Suite(.serialized)
struct CompactReplyTests {
    nonisolated private static let compactHeights: [CGFloat] = [550, 578, 600]
    nonisolated private static let fullEditor: CGFloat = 170

    @Test(arguments: compactHeights)
    func aReplyLeavesRoomToReadAndWrite(height: CGFloat) throws {
        let app = CompactWindow(height: height)
        defer { app.close() }
        let original = try app.message
        app.run(.reply)
        #expect(try app.message == original)
        let reader = try app.reader
        let messageLine = NSLayoutManager().defaultLineHeight(for: .preferredFont(forTextStyle: .title3))
        let visibleText = try reader.maxY - app.message.minY
        #expect(visibleText >= 2 * messageLine + PlainMessage.lineSpacing)
        #expect(reader.height >= 220)
        let editorLine = NSLayoutManager().defaultLineHeight(for: MailTheme(density: .comfortable).editorFont)
        #expect(try app.editor.height >= 4 * editorLine)
        try app.expectEverythingFits()
    }

    @Test(arguments: [CGFloat(550), 578], [false, true])
    func aFullReplyFitsBelowTheConversation(height: CGFloat, paused: Bool) throws {
        let app = CompactWindow(height: height, workspace: paused ? Self.paused() : Workspace())
        defer { app.close() }
        app.run(.reply)
        let editor = try #require(app.workspace.editor)
        editor.extraFields = true
        editor.draft.copies = "sam@example.com"
        editor.draft.blindCopies = "noah@example.com"
        for name in ["plan.txt", "proof.txt"] { try editor.draft.attach(name: name, data: Data()) }
        app.layOut()
        #expect(try app.fields.count == 3)
        #expect(try app.attachments != nil)
        #expect(app.control("Enable Sending…") != nil || !paused)
        #expect(try app.editor.height >= 68)
        #expect(try app.reader.height >= 100)
        try app.expectEverythingFits()
    }

    @Test(arguments: compactHeights, [false, true])
    func aReplyLeavesTheLatestMessageReadableBelowAnEarlierPreview(height: CGFloat, categorized: Bool) throws {
        let app = CompactWindow(height: height)
        defer { app.close() }
        app.workspace.select(6)
        if categorized { app.workspace.categorize(thread: 6, as: "Projects") }
        app.layOut()
        let thread = try #require(app.workspace.inbox.selected)
        try #require(thread.messages.count == 2)
        if categorized { try #require(app.workspace.session.mail.focusRow(for: thread).category == "Projects") }
        let original = try app.message
        app.run(.reply)
        #expect(try app.message == original)
        let line = NSLayoutManager().defaultLineHeight(for: .preferredFont(forTextStyle: .title3))
        let visible = try app.reader.maxY - app.message.minY
        #expect(visible >= 2 * line + PlainMessage.lineSpacing)
        try app.expectEverythingFits()
    }

    @Test(arguments: compactHeights, [false, true])
    func pausingSendingOnlyShortensTheEditor(height: CGFloat, attached: Bool) throws {
        let app = CompactWindow(height: height, workspace: Self.paused())
        defer { app.close() }
        app.workspace.connection?.sendingEnabled = true
        app.run(.reply)
        if attached {
            let editor = try #require(app.workspace.editor)
            try editor.draft.attach(name: "plan.txt", data: Data())
            app.layOut()
            #expect(try app.attachments != nil)
        }
        let before = try (app.reader, app.fields, app.editor, app.control("Discard draft"))
        app.workspace.connection?.sendingEnabled = false
        app.layOut()
        #expect(app.control("Enable Sending…") != nil)
        #expect(try app.reader == before.0)
        #expect(try app.fields == before.1)
        #expect(try app.editor.minY == before.2.minY && app.editor.height < before.2.height)
        #expect(app.control("Discard draft") == before.3)
        try app.expectEverythingFits()
    }

    @Test(arguments: [CGFloat(640), 780, 1_000])
    func tallerWindowsKeepTheFullEditor(height: CGFloat) throws {
        let app = CompactWindow(height: height)
        defer { app.close() }
        app.run(.reply)
        #expect(try app.editor.height == Self.fullEditor)
        try app.expectEverythingFits()
        if height >= 780 {
            let editor = try #require(app.workspace.editor)
            try editor.draft.attach(name: "plan.txt", data: Data())
            app.layOut()
            #expect(try app.attachments != nil)
            #expect(try app.editor.height == Self.fullEditor)
            try app.expectEverythingFits()
        }
    }

    @Test(arguments: [CGFloat(550), 780])
    func aNewDraftFillsTheReader(height: CGFloat) throws {
        let app = CompactWindow(height: height)
        defer { app.close() }
        app.run(.compose)
        let first = try #require(app.fields.first)
        #expect(first.minY < 120)
        #expect(try app.editor.height > height - 300)
        #expect(try #require(app.control("Discard draft")).maxY <= height - 24)
    }

    @Test(arguments: [false, true])
    func zenSpacesAndFoldingKeepTheSameSplit(reduceMotion: Bool) async throws {
        let app = CompactWindow(height: 550, reduceMotion: reduceMotion)
        defer { app.close() }
        app.run(.reply)
        try await app.settle()
        let (reader, editor) = try (app.reader, app.editor)
        for command in [MailCommand.zen, .zen, .space(.personal), .space(.work), .fold, .reply] {
            app.run(command)
            if command == .reply { #expect(try app.editor == editor) }
            guard app.workspace.space == .work, app.workspace.editor != nil else { continue }
            try await app.settle()
            #expect(try app.reader.minY == reader.minY && app.reader.height == reader.height, "\(command)")
            #expect(try app.editor.minY == editor.minY && app.editor.height == editor.height, "\(command)")
        }
    }

    private static func paused() -> Workspace {
        let identity = MailIdentity(provider: .iCloud, address: "studio@example.com")
        let store = ConnectedStore(
            identity: identity, client: OfflineClient(),
            folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let mailbox = ConnectedMailbox(identity: identity, store: store)
        mailbox.sendingEnabled = false
        return Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: []),
                personal: AccountMail(space: .personal, threads: SampleMail.inbox(count: 1)), file: nil,
                database: try? MailDatabase()),
            connection: mailbox)
    }
}

@MainActor
private struct CompactWindow {
    let workspace: Workspace
    private let window: KeyTestWindow
    private let host: NSView

    init(height: CGFloat, workspace: Workspace = Workspace(), reduceMotion: Bool = true) {
        self.workspace = workspace
        _ = NSApplication.shared
        let size = CGSize(width: 910, height: height)
        let host = NSHostingView(
            rootView: MailWindow(workspace: workspace)
                .environment(\._accessibilityReduceMotion, reduceMotion)
                .environment(\.accessibilityEnabled, true))
        self.host = host
        window = KeyTestWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        layOut()
    }

    var reader: CGRect {
        get throws {
            let scroll = try mark.enclosingScrollView
            return frame(of: try #require(scroll))
        }
    }

    var message: CGRect { get throws { frame(of: try mark) } }

    var editor: CGRect {
        get throws { frame(of: try #require(workspace.editor?.bodyView.enclosingScrollView)) }
    }

    var fields: [CGRect] {
        get throws {
            let pane = try editor
            return views(NSTextField.self, in: host).filter(\.isEditable).map(frame)
                .filter { $0.minX >= pane.minX && $0.maxY <= pane.minY }
                .sorted { $0.minY < $1.minY }
        }
    }

    var attachments: CGRect? {
        get throws {
            let pane = try editor
            return views(NSScrollView.self, in: host).map(frame)
                .first { $0.minX >= pane.minX && $0.minY >= pane.maxY }
        }
    }

    func control(_ name: String) -> CGRect? {
        SheetControl.all(in: host).first { $0.name == name }
            .map { host.convert(window.convertFromScreen($0.frame), from: nil) }
    }

    func expectEverythingFits(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let actions = ["Send & Settle", "Send later…", "Attach file", "Discard draft"]
        let row = try actions.map { try #require(control($0), "\($0)", sourceLocation: sourceLocation) }
        let actionRow = row.dropFirst().reduce(row[0]) { $0.union($1) }
        let sections =
            try [reader, #require(control("Fold draft"))] + fields + [editor]
            + [attachments, control("Enable Sending…"), actionRow].compactMap(\.self)
        for (upper, lower) in zip(sections, sections.dropFirst()) {
            #expect(upper.maxY <= lower.minY + 1, "\(upper) overlaps \(lower)", sourceLocation: sourceLocation)
        }
        #expect(actionRow.maxY <= host.bounds.height - 24, sourceLocation: sourceLocation)
        #expect(actionRow.maxX <= host.bounds.width - 16, sourceLocation: sourceLocation)
    }

    func run(_ command: MailCommand) {
        workspace.run(command)
        layOut()
    }

    func layOut() {
        RunLoop.letSwiftUIApplyPendingState()
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func settle() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        var steady = 0
        var last = CGRect.null
        while steady < 6, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
            layOut()
            let now = (try? reader) ?? .null
            steady = now == last ? steady + 1 : 0
            last = now
        }
        try #require(steady == 6)
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private var mark: NSView {
        get throws { try #require(views(ReadingMark.Mark.self, in: host).first) }
    }

    private func frame(of view: NSView) -> CGRect { view.convert(view.bounds, to: host) }

    private func views<ViewType: NSView>(_ type: ViewType.Type, in view: NSView) -> [ViewType] {
        [view as? ViewType].compactMap(\.self) + view.subviews.flatMap { views(type, in: $0) }
    }
}
