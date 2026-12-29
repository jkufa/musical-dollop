import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct WindowControlTests {
    nonisolated private static let small = CGSize(width: 910, height: 550)
    private static let longCategory = "Reservation changes and upcoming international journeys"
    private static let readerTools = [
        "Enter Zen Mode", "Reply", "Reply all", "Settle", "Change category…", "Ask Delight", "More Actions",
        "Commands", "Previous thread", "Next thread",
    ]

    @Test func everyReaderToolFitsTheNarrowestReader() async throws {
        try await withAskDelight { workspace in
            let app = ControlWindow(workspace, size: Self.small, list: 340)
            defer { app.close() }
            #expect(app.panes.last?.width == 380)
            let tools = try Self.readerTools.map(app.frame)
            #expect(tools.allSatisfy { $0.size == CGSize(width: 28, height: 28) })
            #expect(zip(tools, tools.dropFirst()).allSatisfy { $0.maxX < $1.minX })
            #expect(tools.allSatisfy { $0.minX >= Self.small.width - 380 && $0.maxX <= Self.small.width })
        }
    }

    @Test func toolsStayPutWhenSelectionReplyOrSidebarChanges() throws {
        let app = ControlWindow(size: Self.small, list: 285)
        defer { app.close() }
        let names = ["Settle", "Change category…", "More Actions", "Commands", "Next thread"]
        let resting = try names.map(app.frame)
        app.workspace.run(.next)
        #expect(try names.map(app.frame) == resting)
        app.workspace.run(.reply)
        #expect(try names.map(app.frame) == resting)
        app.workspace.run(.fold)
        app.workspace.run(.sidebar)
        app.setList(285)
        #expect(try names.map(app.frame) == resting)
    }

    @Test func densityStaysReachableBesideEveryTitleWhenTheSidebarIsHidden() throws {
        let app = ControlWindow(size: Self.small, list: 285)
        defer { app.close() }
        try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
        app.workspace.run(.sidebar)
        app.setList(285)
        let names = ["Show sidebar", "Use compact rows", "Search mail", "New message"]
        let resting = try names.map(app.frame)
        let disclosure = try app.trailingInk("Focus")
        #expect(disclosure.contains(true))
        #expect(resting.allSatisfy { $0.size == CGSize(width: 28, height: 28) && $0.maxX <= 285 })
        func check(_ title: String) throws {
            let heading = try app.frame(title)
            #expect(try names.map(app.frame) == resting, "\(title)")
            #expect(heading.minX >= resting[0].maxX && heading.maxX <= resting[1].minX, "\(title) at \(heading)")
            #expect(try app.trailingInk(title) == disclosure, "\(title)")
        }
        try check("Focus")
        for mailbox in [Mailbox.allMail, .reminders, .newsletters, .conversations] {
            app.workspace.choose(mailbox)
            try check(mailbox.displayName)
        }
        app.workspace.chooseCategory(Self.longCategory)
        try check(Self.longCategory)
        app.workspace.run(.density)
        #expect(try app.frame("Use comfortable rows") == resting[1])
    }

    @Test(arguments: [550.0, 578, 582, 600])
    func theSidebarDrawsOnlyWholeRows(height: Double) async throws {
        let app = ControlWindow(size: CGSize(width: 910, height: height))
        defer { app.close() }
        try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
        let scroll = try #require(app.sidebarScroll)
        let document = try #require(scroll.documentView)
        let viewport = try app.sidebarViewport
        func rowsAreWhole() throws {
            let rows = try app.sidebarRows
            #expect(rows.count == 12)
            let image = try app.image()
            let cut = rows.filter { $0.intersects(viewport) && !viewport.insetBy(dx: 0, dy: -0.5).contains($0) }
            let whole = rows.filter(viewport.insetBy(dx: 0, dy: -0.5).contains)
            func draws(_ row: CGRect) -> Bool {
                let shown = row.intersection(viewport).insetBy(dx: 9, dy: 0)
                let background = image.color(at: CGPoint(x: 4, y: shown.midY))
                return image.strongestColor(in: shown, on: background).contrast(with: background) > 1.3
            }
            #expect(!cut.contains(where: draws), "Cut rows \(cut) in \(viewport)")
            #expect(whole.count >= 9)
            #expect(whole.allSatisfy(draws), "Viewport \(viewport)")
        }
        try rowsAreWhole()
        for offset in [12.0, 20, .infinity] {
            let end = document.frame.height - viewport.height
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(offset, max(end, 0))))
            scroll.reflectScrolledClipView(scroll.contentView)
            await app.settle()
            try rowsAreWhole()
        }
        let last = try #require(try app.sidebarRows.last)
        #expect(viewport.contains(last))
        #expect(try app.frame("Command guide, ⌘/").maxY + 13 <= height - last.maxY)
    }

    @Test func choosingACategoryPastTheEndScrollsItIntoView() async throws {
        let app = ControlWindow(size: Self.small)
        defer { app.close() }
        try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
        let scroll = try #require(app.sidebarScroll)
        func showsLastRow() throws -> Bool { try app.sidebarViewport.contains(#require(try app.sidebarRows.last)) }
        #expect(try !showsLastRow())
        app.workspace.chooseCategory(Self.longCategory)
        await app.settle()
        #expect(try showsLastRow())
        app.workspace.choose(.inbox)
        await app.settle()
        #expect(scroll.contentView.bounds.minY == 0)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [1, 3], [true, false])
    func tabVisitsEveryPaneInOrder(thread: Int, sidebar: Bool) async throws {
        let app = ControlWindow(size: Self.small)
        defer { app.close() }
        try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
        app.workspace.select(thread)
        if !sidebar { app.workspace.run(.sidebar) }
        app.activate()
        await app.settle()
        let list = ["Focus", "Use compact rows", "Search mail", "New message"]
        let scrolled = Array(repeating: "", count: 13)
        let expected =
            sidebar
            ? ["Hide sidebar", "Space", "Connect an account…"] + scrolled
                + ["Command guide, ⌘/", "Commands, ⌘K"] + list
            : ["Show sidebar"] + list
        let forward = try await app.tabStops(backward: false)
        #expect(forward.first == "Enter Zen Mode")
        #expect(Array(forward.suffix(expected.count)) == expected)
        if sidebar { #expect(try app.sidebarViewport.contains(#require(try app.sidebarRows.last))) }
        #expect(try await app.tabStops(backward: true) == forward.reversed())
        if sidebar { #expect(app.sidebarScroll?.contentView.bounds.minY == 0) }
    }

    @Test(arguments: [("Connect an account…", false), ("Exit Zen Mode", true)])
    func textControlsLeaveRoomInsideTheirFocusRings(name: String, zen: Bool) async throws {
        let app = ControlWindow(size: Self.small)
        defer { app.close() }
        if zen { app.workspace.run(.zen) }
        app.activate()
        await app.settle()
        let ring = try app.checkFocusRing(around: name)
        #expect(ring.minX >= (zen ? 72 : 0) && ring.maxX <= (zen ? Self.small.width : 188))
    }

    @Test(arguments: [true, false], [(CGSize(width: 1220, height: 780), 390), (small, 285)] as [(CGSize, CGFloat)])
    func listHeadingsLeaveRoomInsideTheirFocusRings(sidebar: Bool, layout: (size: CGSize, list: CGFloat)) async throws {
        let app = ControlWindow(size: layout.size)
        defer { app.close() }
        try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
        if !sidebar { app.workspace.run(.sidebar) }
        app.setList(layout.list)
        app.activate()
        #expect(app.panes.first?.width == layout.list)
        func check(_ title: String) async throws {
            await app.settle()
            let heading = try #require(app.controls.last { $0.name == title }, "\(title) is missing").frame
            let ring = try app.checkFocusRing(in: heading)
            #expect(ring.minX >= (sidebar ? 188 : 72) && ring.minY >= 0 && ring.maxY <= 48, "\(title): \(ring)")
            if title == "Focus" {
                let image = try app.image()
                let background = image.color(at: CGPoint(x: ring.midX, y: ring.minY + 3))
                let count = CGRect(x: ring.maxX, y: ring.midY - 7, width: 18, height: 14)
                let (gap, digits) = count.divided(atDistance: 3, from: .minXEdge)
                #expect(!image.strongestColor(in: gap, on: background).differs(from: background, by: 24))
                #expect(image.strongestColor(in: digits, on: background).differs(from: background, by: 24))
            }
        }
        try await check("Focus")
        for mailbox in [Mailbox.allMail, .drafts, .outbox, .reminders] {
            app.workspace.choose(mailbox)
            try await check(mailbox.displayName)
        }
        app.workspace.chooseCategory(Self.longCategory)
        try await check(Self.longCategory)
    }

    @Test func aHeadingsRoomierFocusRingTakesNoClicksFromItsNeighbors() async throws {
        func click(_ name: String, at edge: (CGRect) -> CGFloat) async throws -> Workspace {
            let app = ControlWindow(size: Self.small)
            defer { app.close() }
            try app.workspace.saveCategory(Self.longCategory, appearance: .suggested(for: "Travel"))
            app.workspace.run(.sidebar)
            app.workspace.chooseCategory(Self.longCategory)
            app.setList(285)
            app.activate()
            await app.settle()
            let frame = try app.frame(name)
            try await app.click(at: CGPoint(x: edge(frame), y: frame.midY))
            return app.workspace
        }
        let density = Workspace().density
        let sidebar = try await click("Show sidebar") { $0.maxX - 1 }
        #expect(sidebar.sidebar && !sidebar.palette)
        let rows = try await click("Use compact rows") { $0.minX + 1 }
        #expect(rows.density != density && !rows.palette)
        for edge in [{ $0.minX + 1 }, { $0.maxX - 1 }] as [(CGRect) -> CGFloat] {
            let heading = try await click(Self.longCategory, at: edge)
            #expect(heading.palette && !heading.sidebar && heading.density == density)
        }
    }

    @Test func aHiddenSidebarLeavesTheAccessibilityTree() {
        let app = ControlWindow(size: Self.small)
        defer { app.close() }
        #expect(app.control("Space")?.value == "Work")
        app.workspace.run(.sidebar)
        #expect(app.control("Space") == nil)
        #expect(app.controls.count { $0.name == "Show sidebar" } == 1)
        app.workspace.run(.sidebar)
        #expect(app.control("Space") != nil)
        app.workspace.togglePalette()
        #expect(app.control("Space") == nil && app.control("Settle") == nil)
    }

    @Test func settleIsNotAnnouncedAsSelected() {
        let app = ControlWindow(size: Self.small)
        defer { app.close() }
        #expect(app.control("Settle")?.selected == false)
    }

    @Test func choosingTheCurrentSpaceOrFilterChangesNothing() {
        let workspace = Workspace()
        #expect(checked(SpaceChoices(workspace: workspace)) == ["Work"])
        #expect(checked(FilterChoices(workspace: workspace)).isEmpty)

        choose("Unread", in: FilterChoices(workspace: workspace))
        #expect(workspace.mailbox == .unread)
        #expect(checked(FilterChoices(workspace: workspace)) == ["Unread"])

        workspace.run(.reply)
        let draft = workspace.editor?.id
        #expect(draft != nil)
        choose("Unread", in: FilterChoices(workspace: workspace))
        choose("Work", in: SpaceChoices(workspace: workspace))
        #expect(workspace.mailbox == .unread && workspace.space == .work && workspace.editor?.id == draft)

        choose("Personal", in: SpaceChoices(workspace: workspace))
        #expect(workspace.space == .personal)
        #expect(checked(SpaceChoices(workspace: workspace)) == ["Personal"])
    }

    @Test func editMenuUndoFollowsFilingAndTakesTheKeyOnlyOutsideText() async throws {
        let suite = UUID().uuidString
        let root = URL.currentDirectory().appending(path: ".local/tests/" + suite)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let session = MailSession(preview: MailPreview(accounts: [], root: root, defaultsSuite: suite))
        await session.open()
        let workspace = try #require(session.accounts.current)
        let scene = MailScene(session)
        func undo() throws -> NSMenuItem {
            let items = menu(scene.filingUndo).items
            #expect(items.count == 1)
            return try #require(items.first)
        }
        func ownsKey() throws -> Bool {
            let item = try undo()
            let shown = item.keyEquivalent == "z" && item.keyEquivalentModifierMask == .command
            #expect(shown == scene.filingOwnsUndo && (shown || item.keyEquivalent.isEmpty))
            return shown
        }
        #expect(try !undo().isEnabled && !ownsKey())
        let thread = try #require(workspace.inbox.selected?.id)
        workspace.run(.settle)
        workspace.clearNotice()
        #expect(try undo().isEnabled)
        #expect(try ownsKey())
        #expect(try undo().title == workspace.title(for: .undo))
        workspace.editingText = true
        #expect(try undo().isEnabled && !ownsKey())
        workspace.editingText = false

        workspace.togglePalette()
        #expect(try !undo().isEnabled && !ownsKey())
        workspace.togglePalette()
        session.accounts.presented = true
        #expect(try !undo().isEnabled && !ownsKey())
        session.accounts.presented = false
        workspace.run(.reply)
        #expect(try !undo().isEnabled && !ownsKey())
        workspace.run(.fold)

        let stale = menu(scene.filingUndo)
        workspace.editingText = true
        stale.performActionForItem(at: 0)
        #expect(workspace.session.mail.location(thread) == .settled)
        workspace.editingText = false
        choose(try undo().title, in: scene.filingUndo)
        #expect(workspace.session.mail.location(thread) == .inbox)
        #expect(try !undo().isEnabled)
    }

    @Test func shortcutsListModifiersInMenuOrder() {
        let order = Array("⌃⌥⇧⌘")
        let commands: [MailCommand] = [
            .zen, .next, .previous, .density, .sidebar, .samples, .compose, .reply, .replyAll, .settle, .undo,
            .undoSend, .move, .toggleFocus, .fold, .schedule, .search, .jump, .guide, .nextSection,
            .previousSection, .suggestions, .space(.work), .space(.personal),
        ]
        for command in commands {
            let positions = command.shortcut.compactMap(order.firstIndex)
            #expect(positions == positions.sorted(), "\(command.shortcut)")
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func hoverAndPressAreDistinctAndDisabledToolsIgnoreBoth(_ appearance: NSAppearance.Name) throws {
        func image(pressed: Bool = false, hovering: Bool = false, disabled: Bool = false) throws -> Data {
            let feedback = ToolFeedback(pressed: pressed, hovering: hovering)
            let icon = ToolbarIcon(label: Label("Tag", systemImage: "tag"), feedback: feedback)
            let host = NSHostingView(rootView: icon.disabled(disabled))
            #expect(host.fittingSize == CGSize(width: 28, height: 28))
            host.appearance = NSAppearance(named: appearance)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try #require(bitmap.tiffRepresentation)
        }
        _ = NSApplication.shared
        let disabled = try image(disabled: true)
        #expect(Set([try image(), try image(hovering: true), try image(pressed: true), disabled]).count == 4)
        #expect(try image(hovering: true, disabled: true) == disabled)
        #expect(try image(pressed: true, disabled: true) == disabled)
    }

    private func menu(_ content: some View) -> NSMenu {
        _ = NSApplication.shared
        let menu = NSHostingMenu(rootView: content)
        menu.update()
        return menu
    }

    private func checked(_ content: some View) -> [String] {
        menu(content).items.filter { $0.state == .on }.map(\.title)
    }

    private func choose(_ title: String, in content: some View) {
        let menu = menu(content)
        let index = menu.indexOfItem(withTitle: title)
        guard index >= 0 else {
            Issue.record("No menu item named \(title)")
            return
        }
        menu.performActionForItem(at: index)
    }

    private func withAskDelight(_ test: (Workspace) throws -> Void) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = JevSettings(account: suite, defaults: defaults, vault: InMemoryKeys())
        try await settings.enable(key: UUID().uuidString)
        let prepared = PreparedWorkspace(
            work: AccountMail(space: .work, threads: SampleMail.work()),
            personal: AccountMail(space: .personal, threads: []), file: nil, database: try MailDatabase())
        try test(Workspace(prepared, jev: JevReview(settings: settings)))
    }
}

private actor InMemoryKeys: JevSecrets {
    private var keys: [String: String] = [:]
    func load(_ account: String) -> String? { keys[account] }
    func store(_ key: String, for account: String) { keys[account] = key }
    func forget(_ account: String) { keys[account] = nil }
}

@MainActor
private struct ControlWindow {
    struct Control {
        let name: String
        let value: String
        let selected: Bool
        let focused: Bool
        let frame: CGRect
    }

    let workspace: Workspace
    private let window: KeyTestWindow
    private let host: NSView

    init(_ workspace: Workspace = Workspace(), size: CGSize, list: CGFloat? = nil) {
        _ = NSApplication.shared
        self.workspace = workspace
        host = NSHostingView(rootView: MailWindow(workspace: workspace).environment(\.accessibilityEnabled, true))
        window = KeyTestWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        layout()
        if let list { setList(list) }
    }

    var panes: [CGRect] {
        layout()
        return split(in: host)?.arrangedSubviews.map(\.frame) ?? []
    }

    var controls: [Control] {
        layout()
        return controls(in: host)
    }

    func control(_ name: String) -> Control? { controls.first { $0.name == name } }

    func frame(_ name: String) throws -> CGRect { try #require(control(name), "\(name) is missing").frame }

    func trailingInk(_ name: String) throws -> [Bool] {
        let target = host.convert(try frame(name), from: nil)
        let image = try image()
        let backing = image.color(at: CGPoint(x: target.midX, y: target.minY + 1))
        return (-6..<6).flatMap { row in
            (1...9).map { column in
                let point = CGPoint(x: target.maxX - CGFloat(column), y: target.midY + CGFloat(row))
                return image.color(at: point).differs(from: backing, by: 24)
            }
        }
    }

    var sidebarScroll: NSScrollView? {
        layout()
        return views(NSScrollView.self).first { $0.convert($0.bounds, to: host).minX == 0 }
    }

    var sidebarViewport: CGRect {
        get throws {
            let scroll = try #require(sidebarScroll)
            return scroll.convert(scroll.bounds, to: host)
        }
    }

    var sidebarRows: [CGRect] {
        get throws {
            let scroll = try #require(sidebarScroll)
            let document = try #require(scroll.documentView)
            let categories = workspace.categoryNames.count
            let above = document.frame.height - 6 - CGFloat(categories) * 31
            let edges = (0..<6).map { CGFloat($0) * 31 } + (0..<categories).map { above + CGFloat($0) * 31 }
            return edges.map { document.convert(CGRect(x: 8, y: $0, width: 172, height: 31), to: host) }
        }
    }

    func image() throws -> SurfaceImage {
        layout()
        return try SurfaceImage(host)
    }

    func activate() { window.activate() }

    func settle() async {
        for _ in 0..<2 {
            await Task.yield()
            layout()
        }
    }

    func click(at point: CGPoint) async throws {
        window.drawUnseen()
        try window.press(at: point)
        await settle()
    }

    func tabStops(backward: Bool) async throws -> [String] {
        let table = try #require(views(ConversationTable.self).first)
        try #require(window.makeFirstResponder(table))
        var stops: [String] = []
        for _ in 0..<50 {
            let tab = backward ? "\u{19}" : "\t"
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: backward ? .shift : [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: tab,
                    charactersIgnoringModifiers: tab, isARepeat: false, keyCode: 48))
            window.sendEvent(event)
            await settle()
            if window.firstResponder === table { return stops }
            stops.append(controls.last(where: \.focused)?.name ?? "")
        }
        Issue.record("Tab never returned to the list: \(stops)")
        return stops
    }

    func checkFocusRing(around name: String) throws -> CGRect {
        try checkFocusRing(in: frame(name))
    }

    func checkFocusRing(in frame: CGRect) throws -> CGRect {
        try host.checkShapeOfFocusRing(around: host.convert(frame, from: nil))
    }

    func setList(_ width: CGFloat) {
        layout()
        split(in: host)?.setPosition(width, ofDividerAt: 0)
        layout()
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        RunLoop.letSwiftUIApplyPendingState()
        host.layoutSubtreeIfNeeded()
    }

    private func views<ViewType: NSView>(_: ViewType.Type) -> [ViewType] {
        func collect(_ view: NSView) -> [ViewType] {
            (view as? ViewType).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return collect(host)
    }

    private func split(in view: NSView) -> NSSplitView? {
        view as? NSSplitView ?? view.subviews.lazy.compactMap(split).first
    }

    private func controls(in element: Any) -> [Control] {
        guard let element = element as? NSObject, !(element is ConversationTable) else { return [] }
        func attribute(_ name: Selector) -> Any? {
            element.responds(to: name) ? element.perform(name)?.takeUnretainedValue() : nil
        }
        func text(_ name: Selector) -> String { attribute(name) as? String ?? "" }
        func number(_ key: String) -> NSValue? {
            element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) as? NSValue : nil
        }
        let role = NSAccessibility.Role(rawValue: text(#selector(NSAccessibilityProtocol.accessibilityRole)))
        let children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
        guard [.button, .menuButton, .popUpButton].contains(role) else { return children.flatMap(controls) }
        let label = text(#selector(NSAccessibilityProtocol.accessibilityLabel))
        let control = Control(
            name: label.isEmpty ? text(#selector(NSAccessibilityProtocol.accessibilityTitle)) : label,
            value: text(#selector(NSAccessibilityProtocol.accessibilityValue)),
            selected: (number("isAccessibilitySelected") as? NSNumber)?.boolValue ?? false,
            focused: (number("isAccessibilityFocused") as? NSNumber)?.boolValue ?? false,
            frame: window.convertFromScreen(number("accessibilityFrame")?.rectValue ?? .zero))
        return [control] + children.flatMap(controls)
    }
}
