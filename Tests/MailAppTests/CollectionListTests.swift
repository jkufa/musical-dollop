import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct CollectionListTests {
    @Test(arguments: [CGFloat(285), 390], Density.allCases)
    func theSelectedRowMatchesTheInbox(width: CGFloat, density: Density) throws {
        let theme = MailTheme(density: density)
        let threads = SampleMail.inbox(count: 3)
        let sender = try #require(threads.first?.latest.sender)
        let inbox = try ListSurface(
            Self.inbox(threads), theme: theme, width: width)
        defer { inbox.close() }
        let drafts = try ListSurface(
            CollectionList(workspace: Self.drafts(3, recipient: sender)), theme: theme, width: width)
        defer { drafts.close() }
        for active in [false, true] {
            let expected = try inbox.selectedRow(active: active)
            let actual = try drafts.selectedRow(active: active)
            #expect(actual.frame.minY == 0 && actual.frame.width == width)
            #expect(actual.fill == expected.fill)
            #expect(actual.titleColumn == expected.titleColumn)
            #expect(actual.highlight.minX == 6 && actual.highlight.maxX == width - 6)
            #expect(actual.highlight.minY == 1 && actual.highlight.maxY == actual.frame.maxY - 1)
            #expect(zip(actual.corners, expected.corners).allSatisfy { !$0.differs(from: $1) })
        }
    }

    @Test(arguments: PaletteVariant.all, [false, true])
    func eachSelectionIsReadableAndDrawnOnce(variant: PaletteVariant, withoutColor: Bool) throws {
        let restoreContrast = try NSWorkspace.simulate(variant.contrast)
        defer { restoreContrast() }
        let threads = SampleMail.inbox(count: 2)
        let inbox = try ListSurface(
            Self.inbox(threads), dark: variant.scheme == .dark,
            withoutColor: withoutColor)
        defer { inbox.close() }
        let drafts = try ListSurface(
            CollectionList(workspace: Self.drafts(2)), dark: variant.scheme == .dark, withoutColor: withoutColor)
        defer { drafts.close() }
        let rows = try [false, true].map { active in
            let expected = try inbox.selectedRow(active: active)
            let actual = try drafts.selectedRow(active: active)
            #expect(actual.fill == expected.fill && actual.edge == expected.edge)
            #expect(actual.outside == Set([actual.list]))
            let required = variant.contrast == .increased ? 7.0 : 4.5
            #expect(actual.title.contrast(with: actual.fill) >= required)
            #expect(actual.detail.contrast(with: actual.fill) >= required)
            let outlined = withoutColor || variant.contrast == .increased
            #expect(actual.edge.differs(from: actual.fill) == outlined)
            return actual
        }
        #expect(rows[0].fill.colorfulness <= 8)
        #expect(rows[0].fill != rows[1].fill && rows[0].fill != rows[0].list)
    }

    @Test(arguments: [false, true])
    func theWindowCanIncreaseContrastOnBothLists(dark: Bool) throws {
        let restoreContrast = try NSWorkspace.simulate(.standard)
        defer { restoreContrast() }
        let inbox = try ListSurface(
            Self.inbox(SampleMail.inbox(count: 2)).environment(\._colorSchemeContrast, .increased), dark: dark)
        defer { inbox.close() }
        let drafts = try ListSurface(
            CollectionList(workspace: Self.drafts(2)).environment(\._colorSchemeContrast, .increased), dark: dark)
        defer { drafts.close() }
        for active in [false, true] {
            for (name, list) in [("Inbox", inbox), ("Drafts", drafts)] {
                let context: Comment = "\(name), active \(active)"
                let row = try list.selectedRow(active: active)
                #expect(row.edge.differs(from: row.fill), context)
                #expect(row.edge.contrast(with: row.list) >= 3, context)
                #expect(row.detail.contrast(with: row.fill) >= 7, context)
            }
        }
    }

    @Test(arguments: [Mailbox.inbox, .drafts], [false, true])
    func theSplitViewPreservesWindowContrast(section: Mailbox, dark: Bool) async throws {
        let restoreContrast = try NSWorkspace.simulate(.standard)
        defer { restoreContrast() }
        let workspace = Self.drafts(2)
        workspace.choose(section)
        let app = TestWindow(workspace: workspace, contrast: .increased)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.window.drawUnseen()
        app.window.activate()
        await app.settle()
        let table = try #require(ListSurface.table(in: app.host) { ($0 is ConversationTable) == (section == .inbox) })
        try #require(app.window.makeFirstResponder(table))
        func selectionFill() async throws -> SampledColor {
            await app.settle()
            try #require(table.selectedRow >= 0)
            let image = try SurfaceImage(app.host)
            let row = table.convert(table.rect(ofRow: table.selectedRow), to: app.host)
            let edge = image.color(at: CGPoint(x: row.minX + 6.5, y: row.midY))
            let fill = image.color(at: CGPoint(x: row.midX, y: row.minY + 5))
            let list = image.color(at: CGPoint(x: row.minX + 1, y: row.midY))
            #expect(edge.differs(from: fill))
            #expect(edge.contrast(with: list) >= 3)
            return fill
        }
        let active = try await selectionFill()
        app.window.deactivate()
        let inactive = try await selectionFill()
        #expect(inactive.colorfulness <= 8 && inactive.differs(from: active))
    }

    @Test func aLightSelectionKeepsDarkText() throws {
        let palette = SeedPalette(seed: SRGB(red: 1, green: 0.9, blue: 0), neutrals: .tinted, system: .system())
        let drafts = try ListSurface(
            CollectionList(workspace: Self.drafts(2)), theme: MailTheme(density: .comfortable, palette: palette))
        defer { drafts.close() }
        let row = try drafts.selectedRow(active: true)
        #expect(row.title.contrast(with: row.fill) >= 4.5)
        #expect(row.detail.contrast(with: row.fill) >= 4.5)
    }

    @Test(arguments: Density.allCases)
    func arrowsKeepTheActiveSelectionInView(density: Density) async throws {
        let workspace = Self.drafts(22)
        let drafts = try ListSurface(CollectionList(workspace: workspace), theme: MailTheme(density: density))
        defer { drafts.close() }
        drafts.focus(active: true)
        for row in 1..<22 {
            try drafts.press(NSDownArrowFunctionKey, 125)
            try await drafts.settle()
            #expect(workspace.selectedIndex == row && drafts.table.selectedRow == row)
            #expect(drafts.table.visibleRect.contains(drafts.table.rect(ofRow: row)))
        }
        let bottom = try drafts.selectedRow(active: true)
        #expect(bottom.highlight.minX == 6 && bottom.highlight.height == bottom.frame.height - 2)
        #expect(bottom.fill.contrast(with: bottom.list) >= 3)
        workspace.moveSelection(by: -21)
        try await drafts.settle()
        #expect(drafts.table.selectedRow == 0 && drafts.table.visibleRect.minY == 0)
    }

    @Test func clickingSelectsAndClickingBelowTheRowsKeepsTheSelection() throws {
        let workspace = Self.drafts(3)
        let drafts = try ListSurface(CollectionList(workspace: workspace))
        defer { drafts.close() }
        drafts.focus(active: false)
        for (row, column) in [(1, CGFloat(3)), (2, 140), (0, 282)] {
            try drafts.click(at: CGPoint(x: column, y: drafts.table.rect(ofRow: row).midY))
            #expect(workspace.selectedIndex == row && drafts.table.selectedRow == row)
            #expect(drafts.window.firstResponder === drafts.table)
        }
        try drafts.click(at: CGPoint(x: 140, y: drafts.table.rect(ofRow: 2).maxY + 60))
        #expect(workspace.selectedIndex == 0 && drafts.table.selectedRow == 0)
        let first = try drafts.selectedRow(active: true)
        #expect(first.fill.contrast(with: first.list) >= 3)
    }

    @Test func searchingRestoresTheSelectionAndOrder() throws {
        let workspace = Self.drafts(5)
        let drafts = try ListSurface(CollectionList(workspace: workspace))
        defer { drafts.close() }
        drafts.focus(active: true)
        let order = workspace.collectionItems.map(\.id)
        workspace.moveSelection(by: 3)
        drafts.layout()
        let selected = try #require(workspace.selectedItem?.id)
        for query in ["Draft 4", "nothing like this", "Draft"] {
            workspace.session.collectionSearch = query
            drafts.layout()
            #expect(drafts.table.numberOfRows == workspace.rowCount)
            #expect(drafts.table.selectedRow == workspace.selectedIndex ?? -1)
        }
        workspace.session.collectionSearch = nil
        drafts.layout()
        #expect(workspace.collectionItems.map(\.id) == order)
        #expect(workspace.selectedItem?.id == selected && drafts.table.selectedRow == 3)
    }

    @Test(arguments: [false, true])
    func removingTheSelectedDraftSelectsTheFirst(active: Bool) throws {
        let workspace = Self.drafts(5)
        let drafts = try ListSurface(CollectionList(workspace: workspace))
        defer { drafts.close() }
        drafts.focus(active: active)
        workspace.moveSelection(by: 3)
        drafts.layout()
        workspace.library.remove(workspace.drafts[3])
        drafts.layout()
        #expect(workspace.rowCount == 4 && drafts.table.numberOfRows == 4)
        #expect(workspace.selectedIndex == 0 && drafts.table.selectedRow == 0)
    }

    @Test func accessibilityKeepsRowsTextAndSelection() throws {
        let workspace = Self.drafts(3)
        let drafts = try ListSurface(CollectionList(workspace: workspace))
        defer { drafts.close() }
        for selected in 0..<3 {
            let rows = drafts.accessibilityRows
            #expect(rows.map(\.role) == ["AXRow", "AXRow", "AXRow"])
            #expect(rows.map(\.isSelected) == (0..<3).map { $0 == selected })
            #expect(
                try (0..<3).map(drafts.rowText) == workspace.collectionItems.map { [$0.title, $0.subject, $0.detail] })
            workspace.moveSelection(by: 1)
            drafts.layout()
        }
    }

    @Test(arguments: [Mailbox.drafts, .outbox, .reminders])
    func tabReachesTheListAndActivatesItsSelection(section: Mailbox) async throws {
        let workspace = Self.drafts(2)
        for time in [MailCommand.later, .tomorrow] {
            workspace.choose(.inbox)
            workspace.run(.snooze)
            workspace.run(time)
            workspace.run(.reply)
            workspace.editor?.draft.body = "Here you go."
            workspace.run(.schedule)
            workspace.run(time)
        }
        workspace.choose(section)
        workspace.moveSelection(by: -1)
        try #require(workspace.rowCount == 2 && workspace.selectedIndex == 0)
        let app = TestWindow(workspace: workspace)
        defer { app.close() }
        app.window.drawUnseen()
        app.window.activate()
        await app.settle()
        let table = try #require(ListSurface.table(in: app.host) { !($0 is ConversationTable) })
        for _ in 0..<60 where app.window.firstResponder !== table {
            app.window.selectNextKeyView(nil)
            await app.settle()
        }
        try #require(app.window.firstResponder === table)
        func fill() throws -> SampledColor {
            app.host.layoutSubtreeIfNeeded()
            let row = table.convert(table.rect(ofRow: table.selectedRow), to: app.host)
            return try SurfaceImage(app.host).color(at: CGPoint(x: row.midX, y: row.minY + 4))
        }
        let active = try fill()
        for (key, code) in [("j", UInt16(38)), ("k", 40)] {
            try app.press(key, code)
            await app.settle()
            #expect(table.selectedRow == workspace.selectedIndex && table.selectedRow == (key == "j" ? 1 : 0))
            #expect(try fill() == active)
        }
        app.window.deactivate()
        await app.settle()
        let inactive = try fill()
        #expect(inactive.colorfulness <= 8 && inactive.differs(from: active))
    }

    private static func inbox(_ threads: [MailThread]) -> InboxList {
        InboxList(threads: threads, selectedIndex: 0, onSelect: { _ in Issue.record("Unexpected selection") })
    }

    private static func drafts(_ count: Int, recipient: String = "ari@example.com") -> Workspace {
        let workspace = Workspace()
        for number in (0..<count).reversed() {
            var draft = Draft(space: .work)
            draft.recipient = recipient
            draft.subject = "Draft \(number)"
            draft.body =
                "The proofs are ready for the open studio. Could you check the captions before Friday’s walkthrough?"
            _ = workspace.library.start(draft)
        }
        workspace.choose(.drafts)
        return workspace
    }
}

extension NSWorkspace {
    @objc fileprivate var simulatedStandardContrast: Bool { false }
    @objc fileprivate var simulatedIncreasedContrast: Bool { true }

    fileprivate static func simulate(_ contrast: ColorSchemeContrast) throws -> () -> Void {
        let simulated =
            contrast == .increased
            ? #selector(getter: simulatedIncreasedContrast) : #selector(getter: simulatedStandardContrast)
        let methods = try [#selector(getter: accessibilityDisplayShouldIncreaseContrast), simulated].map { selector in
            try #require(class_getInstanceMethod(NSWorkspace.self, selector))
        }
        method_exchangeImplementations(methods[0], methods[1])
        return { method_exchangeImplementations(methods[0], methods[1]) }
    }
}

private struct SampledRow {
    let frame: CGRect
    let highlight: CGRect
    let titleColumn: CGFloat
    let list: SampledColor
    let fill: SampledColor
    let edge: SampledColor
    let outside: Set<SampledColor>
    let title: SampledColor
    let detail: SampledColor
    let corners: [SampledColor]

    @MainActor
    init(_ image: SurfaceImage, frame: CGRect, theme: MailTheme) throws {
        self.frame = frame
        func color(_ column: CGFloat, _ row: CGFloat) -> SampledColor {
            image.color(at: CGPoint(x: column, y: frame.minY + row))
        }
        let steps = { (length: CGFloat) in Array(stride(from: CGFloat(0), to: length, by: 0.5)) }
        let list = color(1, frame.height / 2)
        let fill = color(frame.width / 2, 5)
        let columns = steps(frame.width).filter { color($0, 9).differs(from: list) }
        let rows = steps(frame.height).filter { color(frame.width / 2, $0).differs(from: list) }
        let bounds = try [columns.first, columns.last, rows.first, rows.last].map { try #require($0) }
        highlight = CGRect(
            x: bounds[0], y: bounds[2], width: bounds[1] - bounds[0] + 0.5, height: bounds[3] - bounds[2] + 0.5)
        let titleRows = steps(16).map { theme.rowVerticalPadding + $0 }
        titleColumn = try #require(
            steps(80).first { column in
                column > 14 && titleRows.contains { color(column, $0).differs(from: fill, by: 60) }
            })
        self.list = list
        self.fill = fill
        edge = color(6.5, frame.height / 2)
        outside = Set(
            steps(frame.height).flatMap { row in
                [0, 3, 5.5].flatMap { [color($0, row), color(frame.width - 0.5 - $0, row)] }
            })
        func ink(at offset: CGFloat) -> SampledColor {
            image.strongestColor(
                in: CGRect(
                    x: theme.textColumn, y: frame.minY + theme.rowVerticalPadding + offset, width: 90, height: 15),
                on: fill)
        }
        title = ink(at: 0)
        detail = ink(at: 38)
        corners = steps(12).flatMap { row in
            steps(16).flatMap { column in [color(column, row), color(frame.width - 0.5 - column, row)] }
        }
    }
}

@MainActor
private struct AccessibleElement {
    let object: NSObject

    var role: String? { value("AXRole") as? String }
    var isSelected: Bool { value("AXSelected") as? Bool == true }

    func elements(_ attribute: String) -> [Self] {
        (value(attribute) as? [NSObject] ?? []).map { Self(object: $0) }
    }

    private func value(_ attribute: String) -> Any? {
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: read) else { return nil }
        return object.perform(read, with: attribute)?.takeUnretainedValue()
    }
}

@MainActor
private final class ListSurface {
    let window: KeyTestWindow
    let table: NSTableView
    private let host: NSView
    private let field: NSTextView
    private let theme: MailTheme

    init(
        _ list: some View, theme: MailTheme = MailTheme(density: .comfortable), width: CGFloat = 285,
        dark: Bool = false, withoutColor: Bool = false
    ) throws {
        _ = NSApplication.shared
        self.theme = theme
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: width + 100, height: 420), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.scale = 2
        window.colorSpace = .sRGB
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host = NSHostingView(
            rootView: list.environment(\.mailTheme, theme)
                .environment(\.accessibilityEnabled, true)
                .environment(\._accessibilityDifferentiateWithoutColor, withoutColor))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        field = NSTextView(frame: NSRect(x: width, y: 0, width: 100, height: 420))
        window.contentView?.addSubview(host)
        window.contentView?.addSubview(field)
        host.layoutSubtreeIfNeeded()
        table = try #require(Self.table(in: host) { _ in true })
        layout()
    }

    static func table(in view: NSView, where matches: @escaping (NSTableView) -> Bool) -> NSTableView? {
        if let table = view as? NSTableView, matches(table) { return table }
        return view.subviews.lazy.compactMap { Self.table(in: $0, where: matches) }.first
    }

    func layout() {
        for _ in 0..<3 {
            RunLoop.letSwiftUIApplyPendingState()
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
    }

    func settle() async throws {
        for _ in 0..<2 {
            try await Task.sleep(for: .milliseconds(5))
            layout()
        }
    }

    func focus(active: Bool) {
        window.activate()
        window.makeFirstResponder(active ? table : field)
        layout()
    }

    func selectedRow(active: Bool) throws -> SampledRow {
        focus(active: active)
        let row = table.convert(table.rect(ofRow: table.selectedRow), to: host)
        return try SampledRow(SurfaceImage(host), frame: row, theme: theme)
    }

    func rowText(_ row: Int) throws -> [String] {
        let view = try #require(table.rowView(atRow: row, makeIfNecessary: true))
        return SheetControl.all(in: view).map(\.text).filter { !$0.isEmpty }
    }

    var accessibilityRows: [AccessibleElement] { AccessibleElement(object: table).elements("AXRows") }

    func press(_ key: Int, _ code: UInt16) throws {
        let characters = String(try #require(UnicodeScalar(key)))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        window.sendEvent(event)
        layout()
    }

    func click(at point: CGPoint) throws {
        window.releaseForTracking = try mouse(.leftMouseUp, at: point)
        let press = try mouse(.leftMouseDown, at: point)
        let target = try #require(host.hitTest(host.convert(press.locationInWindow, from: nil)))
        target.mouseDown(with: press)
        window.releaseForTracking = nil
        layout()
    }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: table.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
