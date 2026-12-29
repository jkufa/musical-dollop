import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
struct FocusReaderTests {
    private let earlier = MailMessage(
        id: 1, sender: "Sam", address: "sam@example.com", timestamp: "Yesterday", body: .plain("First"),
        copies: ["ALIAS@example.org", "ari@example.com"], replyAddress: "team@example.com",
        providerThreadID: "plans", internetMessageID: "<one@example.com>", referenceIDs: ["<root@example.com>"])
    private let latest = MailMessage(
        id: 2, sender: "Lee", address: "lee@example.com", timestamp: "Today", body: .plain("Second"),
        copies: ["alex@example.com"], providerThreadID: "plans", internetMessageID: "<two@example.com>")
    private var thread: MailThread {
        MailThread(id: 42, subject: "Plans", preview: "Second", unread: false, earlier: [earlier], latest: latest)
    }

    @Test func earlierReplyAndLatestCommandsKeepSeparateDrafts() throws {
        let workspace = Workspace(threads: [thread])
        workspace.session.mail.correctFocus(thread: thread.id, message: latest.id, include: false)
        let reader = ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace)
        #expect(reader.focusTarget == earlier.id)
        workspace.reply(to: earlier, threadID: thread.id, in: .work)
        let first = try #require(workspace.editor)
        #expect(first.draft.recipient == "team@example.com")
        #expect(first.draft.copies.isEmpty)
        first.draft.body = "First draft"
        workspace.reply(to: latest, threadID: thread.id, in: .work)
        #expect(workspace.editor === first)
        workspace.run(.fold)
        #expect(workspace.folded === first)
        #expect(workspace.reply == nil)
        workspace.run(.replyAll)
        let second = try #require(workspace.editor)
        #expect(second.draft.recipient == "lee@example.com")
        #expect(second.draft.copies == "alex@example.com")
        workspace.run(.fold)
        workspace.reply(to: earlier, threadID: thread.id, in: .work)
        #expect(workspace.editor === first)
        #expect(first.draft.body == "First draft")
        #expect(first.draft.copies.isEmpty)
        workspace.run(.fold)
        workspace.run(.reply)
        #expect(workspace.editor === second)
        #expect(workspace.drafts.count == 2)
        workspace.choose(.allMail)
        #expect(reader.focusTarget == nil)
    }

    @Test func savedReplyAllRetainsParentAfterRefresh() throws {
        let workspace = Workspace(threads: [thread])
        workspace.reply(to: earlier, threadID: thread.id, in: .work, all: true)
        let editor = try #require(workspace.editor)
        editor.draft.body = "Confirmed"
        let restored = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(editor.draft))
        let refreshed = MailThread(id: thread.id, subject: "Plans", preview: "Second", unread: false, latest: latest)
        let outgoing = try WireMail.outgoing(restored, from: workspace.sender, replyingTo: refreshed, provider: .gmail)
        let headers = try #require(String(data: outgoing.raw, encoding: .utf8))
        #expect(outgoing.threadID == "plans")
        #expect(outgoing.recipients == ["team@example.com", "ALIAS@example.org", "ari@example.com"])
        #expect(headers.contains("In-Reply-To: <one@example.com>"))
        #expect(headers.contains("References: <root@example.com>\r\n <one@example.com>"))
        #expect(!headers.contains("<two@example.com>"))
        #expect(!restored.replies(to: latest, in: refreshed))
    }

    @Test func legacyReplyUsesItsSavedInternetMessageID() throws {
        let draft = try #require(Draft(space: .work, replyingTo: thread, messageID: earlier.id))
        let data = try JSONEncoder().encode(draft)
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var context = try #require(fields["replyContext"] as? [String: Any])
        context.removeValue(forKey: "messageID")
        fields["replyContext"] = context
        let legacy = try JSONDecoder().decode(Draft.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(legacy.replies(to: earlier, in: thread))
        #expect(!legacy.replies(to: latest, in: thread))
        context.removeValue(forKey: "internetMessageID")
        fields["replyContext"] = context
        let unknown = try JSONDecoder().decode(Draft.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(!unknown.replies(to: latest, in: thread))
        #expect(!unknown.replies(to: earlier, in: thread))
    }

    @Test func perMessageReplyAllFiltersTheAccountAlias() throws {
        let identity = MailIdentity(provider: .iCloud, address: "reader@example.com")
        let store = ConnectedStore(identity: identity, client: OfflineClient(), folder: .currentDirectory())
        let connection = ConnectedMailbox(identity: identity, store: store)
        connection.alias = "alias@example.org"
        let prepared = PreparedWorkspace(
            work: AccountMail(space: .work, threads: []), personal: AccountMail(space: .personal, threads: [thread]),
            file: nil, database: try MailDatabase())
        let workspace = Workspace(prepared, connection: connection)
        let onlyAlias = MailMessage(
            id: 3, sender: "Sam", address: "sam@example.com", timestamp: "", body: .plain("Hi"),
            copies: ["ALIAS@example.org"])
        #expect(!workspace.canReplyAll(to: onlyAlias))
        workspace.reply(to: earlier, threadID: thread.id, in: .personal, all: true)
        let draft = try #require(workspace.editor?.draft)
        #expect(draft.from == connection.alias)
        #expect(draft.recipient == "team@example.com")
        #expect(draft.copies == "ari@example.com")
    }

    @Test func staleActionsNeverFallBackToTheLatestMessage() {
        let workspace = Workspace(threads: [thread], personalThreads: [thread])
        #expect(Draft(space: .work, replyingTo: thread, messageID: 999) == nil)
        workspace.reply(to: earlier, threadID: thread.id + 1, in: .work)
        #expect(workspace.drafts.isEmpty)
        workspace.run(.space(.personal))
        workspace.reply(to: earlier, threadID: thread.id, in: .work)
        #expect(workspace.drafts.isEmpty)
    }

    @Test(arguments: [350, 700] as [CGFloat])
    func longThreadOpensWithTheEarlierFocusMessageAtTheTop(height: CGFloat) async throws {
        let messages = (3...30).map { id in
            MailMessage(
                id: id, sender: "Sam", address: "sam@example.com", timestamp: "",
                body: id == 21 ? .html("<p>Target</p>") : .plain("Note"))
        }
        let long = MailThread(
            id: 42, subject: "Plans", preview: "Second", unread: false, earlier: messages, latest: latest)
        let workspace = Workspace(threads: [long])
        for newer in long.messages.suffix(10) {
            workspace.session.mail.correctFocus(thread: long.id, message: newer.id, include: false)
        }
        let reader = ThreadReader(thread: long, reading: false, replying: false, workspace: workspace)
        try #require(reader.focusTarget == 21)
        let app = try ReaderWindow(reader, height: height)
        defer { app.close() }
        try await app.settle { app.showsTargetAtTop }
        try await Task.sleep(for: .milliseconds(200))
        app.host.layoutSubtreeIfNeeded()
        #expect(app.showsTargetAtTop, "Offset \(app.offset), body \(String(describing: app.bodyTop))")
        #expect(app.scroll.documentVisibleRect.maxY < app.scroll.contentView.documentRect.maxY)
        let offset = app.offset
        workspace.run(.reply)
        workspace.editor?.draft.body = "Still reading"
        app.show(ThreadReader(thread: long, reading: false, replying: true, workspace: workspace))
        app.window.setContentSize(NSSize(width: 640, height: height - 100))
        app.host.layoutSubtreeIfNeeded()
        #expect(abs(app.offset - offset) < 2)
        #expect(!app.window.isVisible)
    }

    @Test func replyingAtTheEndKeepsTheEndInView() async throws {
        let thread = longThread(earlier: 2)
        let workspace = Workspace(threads: [thread])
        func reader(replying: Bool) -> ThreadReader {
            ThreadReader(thread: thread, reading: false, replying: replying, workspace: workspace)
        }
        let app = try ReaderWindow(reader(replying: false))
        defer { app.close() }
        try await app.scrollDown()
        app.scroll.contentView.scroll(to: NSPoint(x: 0, y: app.height - app.scroll.documentVisibleRect.height))
        app.scroll.reflectScrolledClipView(app.scroll.contentView)
        try await app.settle { app.distanceFromEnd < 1 }
        app.show(reader(replying: true))
        let margins = 2 * FocusRing.clearance
        app.window.setContentSize(NSSize(width: 640, height: 250 + margins))
        try await app.settle { app.scroll.documentVisibleRect.height == 250 && app.distanceFromEnd < 1 }
        app.window.setContentSize(NSSize(width: 640, height: 220 + margins))
        app.host.layoutSubtreeIfNeeded()
        let readingPosition = app.offset - 180
        app.scroll.contentView.scroll(to: NSPoint(x: 0, y: readingPosition))
        app.scroll.reflectScrolledClipView(app.scroll.contentView)
        for _ in 0..<10 {
            await Task.yield()
            app.host.layoutSubtreeIfNeeded()
        }
        #expect(abs(app.offset - readingPosition) < 1)
        #expect(!app.window.isVisible)
    }

    @Test func askingFromTheToolbarReturnsToTheLatestHeader() async throws {
        let thread = longThread(earlier: 2)
        let workspace = Workspace(threads: [thread])
        func reader(asks: Int) -> ThreadReader {
            ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace, asks: asks)
        }
        let app = try ReaderWindow(reader(asks: 0))
        defer { app.close() }
        try await app.scrollDown()
        app.show(reader(asks: 1))
        try await app.settle { (100..<300).contains(app.offset) }
        #expect(!app.window.isVisible)
    }

    @Test func askingFromTheToolbarExpandsACollapsedEarlierMessage() async throws {
        let thread = longThread(earlier: 29)
        let workspace = Workspace(threads: [thread])
        for newer in thread.messages.dropFirst(20) {
            workspace.session.mail.correctFocus(thread: thread.id, message: newer.id, include: false)
        }
        try #require(workspace.session.mail.focusRow(for: thread).message.id == 20)
        func reader(asks: Int) -> ThreadReader {
            ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace, asks: asks)
        }
        let app = try ReaderWindow(reader(asks: 0))
        defer { app.close() }
        let toggleAll = try app.host.historyButton("all earlier messages").control
        try await app.settle { app.webView != nil }
        try toggleAll.press()
        try await app.settle { app.webView != nil }
        try toggleAll.press()
        try await app.settle { app.webView == nil }
        try await app.scrollDown()
        app.show(reader(asks: 1))
        try await app.settle { app.showsTargetAtTop }
        #expect(!app.window.isVisible)
    }

    private func longThread(earlier: Int) -> MailThread {
        let long = (1...200).map { "Line \($0)" }.joined(separator: "\n")
        let messages = (1...earlier + 1).map { id in
            MailMessage(
                id: id, sender: "Sender \(id)", address: "sam@example.com", timestamp: "",
                body: id == 20 ? .html("<p>Target</p>") : .plain(id > earlier ? long : "Note"))
        }
        return MailThread(
            id: 42, subject: "Plans", preview: "", unread: false, earlier: Array(messages.dropLast()),
            latest: messages[earlier])
    }
}

private struct AccessibleReader: View {
    let reader: ThreadReader

    var body: some View { reader.environment(\.accessibilityEnabled, true) }
}

@MainActor
private final class ReaderWindow {
    let window: NSWindow
    let host: NSHostingView<AccessibleReader>
    let scroll: NSScrollView

    init(_ reader: ThreadReader, height: CGFloat = 350) throws {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: height),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: AccessibleReader(reader: reader))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        scroll = try #require(Self.views(in: host).lazy.compactMap { $0 as? NSScrollView }.first)
    }

    var offset: CGFloat { scroll.documentVisibleRect.minY }
    var webView: WKWebView? { Self.views(in: host).lazy.compactMap { $0 as? WKWebView }.first }
    var showsTargetAtTop: Bool {
        bodyTop.map { (30..<120).contains($0) } ?? false
    }
    var bodyTop: CGFloat? {
        webView.map { host.bounds.height - $0.convert($0.bounds, to: nil).maxY }
    }
    var distanceFromEnd: CGFloat { height - scroll.documentVisibleRect.maxY }
    var height: CGFloat { scroll.contentView.documentRect.height }

    func close() {
        window.contentView = nil
        window.close()
    }

    func show(_ reader: ThreadReader) { host.rootView = AccessibleReader(reader: reader) }

    func scrollDown() async throws {
        try await settle { height - scroll.documentVisibleRect.height > 3_000 }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 3_500))
        scroll.reflectScrolledClipView(scroll.contentView)
        try #require(offset > 3_000)
    }

    func settle(sourceLocation: SourceLocation = #_sourceLocation, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        var turns = 0
        while !done() && (turns < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline) {
            try await Task.sleep(for: .milliseconds(10))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
            turns += 1
        }
        try #require(
            done(), "Offset \(offset) of \(height), body \(String(describing: bodyTop))", sourceLocation: sourceLocation
        )
    }

    private static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views(in: $0) }
    }
}

private struct OfflineClient: MailProviderClient {
    func inbox(limit _: Int) throws -> [RemoteMessage] { throw ProviderError.offline }
    func submit(_: OutgoingMail) throws { throw ProviderError.offline }
}
