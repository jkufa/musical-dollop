import AppKit
import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ListControlTests {
    enum Note: CaseIterable {
        case category, oneReply, manyReplies

        func row(for thread: MailThread) -> FocusRow {
            FocusRow(
                message: thread.latest, preview: thread.preview,
                newerCount: self == .category ? 0 : self == .oneReply ? 1 : 128, inFocus: true,
                category: self == .category ? "Reservation confirmations and receipts" : nil)
        }

        var spoken: String {
            switch self {
            case .category: "Reservation confirmations and receipts"
            case .oneReply: "1 newer reply"
            case .manyReplies: "128 newer replies"
            }
        }
    }

    private func thread(sender: String = "Elena Rossi of the Northside Printmaking Workshop") -> MailThread {
        MailThread(
            id: 1, subject: "Prints", preview: "Ready for pickup.", unread: false,
            latest: MailMessage(
                id: 1, sender: sender, address: "workshop@example.com", timestamp: "10:54 AM",
                body: .plain("Ready for pickup.")))
    }

    private func row(
        _ note: Note?, of thread: MailThread, density: Density = .comfortable, selection: RowSelection = .ordinary
    ) -> InboxRow {
        InboxRow(
            thread: thread, theme: MailTheme(density: density), selection: selection,
            focus: note?.row(for: thread), showsCategory: note == .category)
    }

    @Test(arguments: Note.allCases, RowSelection.allCases)
    func aNoteNeverHidesTheSenderOrTime(note: Note, selection: RowSelection) throws {
        let thread = thread()
        func image(_ note: Note?) throws -> SurfaceImage {
            let size = CGSize(width: 285, height: 92)
            let row = row(note, of: thread, selection: selection).background(.background)
            let surface = OffscreenSurface(row, size: size, dark: false)
            defer { surface.close() }
            return try surface.image()
        }
        let plain = try image(nil)
        let noted = try image(note)
        func matches(_ columns: Range<CGFloat>) -> Bool {
            stride(from: columns.lowerBound, to: columns.upperBound, by: 0.5).allSatisfy { column in
                stride(from: CGFloat(12), to: 30, by: 0.5).allSatisfy { line in
                    plain.color(at: CGPoint(x: column, y: line)) == noted.color(at: CGPoint(x: column, y: line))
                }
            }
        }
        #expect(matches(28..<112))
        #expect(matches(218..<269))

        let background = noted.color(at: CGPoint(x: 20, y: 60))
        let separator = CGRect(x: 208, y: 14, width: 7, height: 14)
        #expect(noted.strongestColor(in: separator, on: background).contrast(with: background) >= 2)
    }

    @Test(arguments: Density.allCases, [285.0, 350, 390])
    func notesAndTallScriptsKeepTheRowHeight(density: Density, width: Double) {
        func height(_ note: Note?, sender: String) -> CGFloat {
            let row = row(note, of: thread(sender: sender), density: density)
            return NSHostingView(rootView: row.frame(width: width)).fittingSize.height
        }
        let expected = height(nil, sender: "Elena")
        for sender in ["Elena", "Elena Rossi of the Northside Printmaking Workshop", "مكتبة الميناء", "🎉 ไทยที่นี่"] {
            #expect(([nil] + Note.allCases).allSatisfy { height($0, sender: sender) == expected }, "\(sender)")
        }
    }

    @Test(arguments: Note.allCases)
    func aShortenedNoteIsSpokenInFull(note: Note) throws {
        let thread = thread()
        let surface = AccessibleSurface(row(note, of: thread), size: CGSize(width: 285, height: 92))
        defer { surface.close() }
        let label = try #require(surface.elements.map(\.label).first { $0.contains(note.spoken) })
        #expect(label.contains(thread.latest.sender))
        #expect(label.contains(thread.latest.timestamp))
        #expect(!label.contains("·"))
    }

    @Test func mailAndCollectionsShareOneSearchBar() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        func field(in mailbox: Mailbox) async throws -> CGRect {
            app.workspace.choose(mailbox)
            #expect(
                await app.eventually {
                    app.layout()
                    return app.views(NSTextField.self).allSatisfy { !$0.isEditable }
                })
            app.workspace.run(.search)
            let field = try #require(await app.focusedField())
            return field.convert(field.bounds, to: app.host)
        }
        let list = try #require(app.table?.enclosingScrollView)
        let edge = list.convert(list.bounds, to: app.host).minX
        let mail = try await field(in: .inbox)
        try app.cancel()
        #expect(!app.workspace.session.searching)
        let drafts = try await field(in: .drafts)
        #expect(mail.minX - edge + 2 == 28)
        #expect(mail.minX == drafts.minX && mail.minY == drafts.minY && mail.height == drafts.height)

        try app.cancel()
        #expect(app.workspace.session.collectionSearch == nil)
    }

    @Test(arguments: [false, true])
    func theFocusedSearchFieldHasAVisibleEdge(dark: Bool) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.window.colorSpace = .sRGB
        app.window.activate()
        app.workspace.run(.search)
        let field = try #require(await app.focusedField())
        let frame = field.convert(field.bounds, to: app.host)
        let edge = CGPoint(x: frame.minX + 2 - 28 + 6.5, y: frame.midY)
        let focused = try SurfaceImage(app.host)
        let background = focused.color(at: CGPoint(x: edge.x - 3, y: edge.y))
        #expect(focused.color(at: edge).contrast(with: background) >= 3)
        try app.focus(ConversationTable.self)
        app.layout()
        #expect(try SurfaceImage(app.host).color(at: edge) == background)
        #expect(app.workspace.session.searching)
    }

    @Test func aSlowSearchShowsProgressAndAQuickOneDoesNot() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.workspace.run(.search)
        app.layout()
        var spins: Bool {
            app.layout()
            return !app.views(NSProgressIndicator.self).isEmpty
        }
        app.workspace.session.pendingSearch = "print"
        #expect(!spins)
        await Task.yield()
        app.workspace.session.pendingSearch = nil
        #expect(!spins)
        try await Task.sleep(for: SearchCue.delay * 2)
        #expect(!spins)

        app.workspace.session.pendingSearch = "print"
        #expect(!spins)
        #expect(await app.eventually { spins })
        app.workspace.session.pendingSearch = nil
        #expect(await app.eventually { !spins })
    }

    @Test(arguments: Density.allCases)
    func draftsUseTheInboxColumnAndRowHeight(density: Density) throws {
        let app = TestWindow()
        defer { app.close() }
        if app.workspace.density != density { app.workspace.run(.density) }
        for subject in ["First", "Second"] {
            app.workspace.run(.compose)
            app.workspace.editor?.draft.subject = subject
            app.workspace.editor?.draft.body = String(repeating: "A folder that holds the larger sheets. ", count: 4)
            app.workspace.run(.fold)
        }
        app.workspace.choose(.drafts)
        app.layout()
        let inbox = try #require(app.table)
        let list = try #require(app.views(NSTableView.self).first { !($0 is ConversationTable) })
        let row = try #require(list.rowView(atRow: 1, makeIfNecessary: true))
        #expect(row.frame.height.rounded(.up) == inbox.rowHeight)

        let frame = row.convert(row.bounds, to: app.host)
        let image = try SurfaceImage(app.host)
        let background = image.color(at: CGPoint(x: frame.minX + 4, y: frame.midY))
        let title = stride(from: frame.minX + 8, to: frame.minX + 60, by: 0.5).first { edge in
            let column = CGRect(x: edge, y: frame.minY + 8, width: 0.5, height: 20)
            return image.strongestColor(in: column, on: background).contrast(with: background) > 2
        }
        #expect(abs(try #require(title) - frame.minX - 28) <= 2)
    }

    @Test func draftPreviewAddressesShareAColumnInReadingOrder() throws {
        let app = TestWindow()
        defer { app.close() }
        app.workspace.run(.compose)
        app.workspace.editor?.draft.copies = "sam@example.com"
        app.workspace.run(.fold)
        app.workspace.choose(.drafts)
        let surface = AccessibleSurface(
            CollectionReader(workspace: app.workspace), size: CGSize(width: 480, height: 500))
        defer { surface.close() }
        let elements = surface.elements
        let labels = ["From", "studio@example.com", "To", "No recipient", "Cc", "sam@example.com"]
        let fields = labels.compactMap { name in elements.first { $0.label == name } }
        #expect(elements.map(\.label).filter(labels.contains) == labels)
        #expect(
            Set(fields.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element.frame.minX.rounded() }).count == 1)
    }
}

private struct AccessibleElement {
    let label: String
    let frame: CGRect

    @MainActor
    static func all(in element: Any) -> [Self] {
        guard let element = element as? NSObject else { return [] }
        func attribute(_ name: Selector) -> Any? {
            element.responds(to: name) ? element.perform(name)?.takeUnretainedValue() : nil
        }
        let texts = [
            #selector(NSAccessibilityProtocol.accessibilityLabel),
            #selector(NSAccessibilityProtocol.accessibilityTitle),
            #selector(NSAccessibilityProtocol.accessibilityValue),
        ]
        .compactMap { attribute($0) as? String }
        let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        let children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
        return [Self(label: texts.first { !$0.isEmpty } ?? "", frame: frame)] + children.flatMap(all)
    }
}

@MainActor
private struct AccessibleSurface {
    private let window: NSWindow
    private let host: NSView

    init(_ content: some View, size: CGSize) {
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: content.environment(\.accessibilityEnabled, true).frame(width: size.width, height: size.height))
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    var elements: [AccessibleElement] { AccessibleElement.all(in: host) }

    func close() {
        window.contentView = nil
        window.close()
    }
}

extension TestWindow {
    fileprivate func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    fileprivate func cancel() throws {
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        layout()
    }

    fileprivate func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
        }
        return true
    }

    fileprivate func focusedField() async -> NSTextField? {
        func field() -> NSTextField? {
            layout()
            return views(NSTextField.self).first { $0.isEditable && $0.currentEditor() != nil }
        }
        return await eventually { field() != nil } ? field() : nil
    }

    fileprivate func views<ViewType: NSView>(_: ViewType.Type) -> [ViewType] {
        func collect(_ view: NSView) -> [ViewType] {
            (view as? ViewType).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return collect(host)
    }
}
