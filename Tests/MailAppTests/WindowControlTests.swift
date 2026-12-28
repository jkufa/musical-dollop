import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct WindowControlTests {
    private static let small = CGSize(width: 910, height: 550)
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

    @Test func aLongTitleDropsOnlyDensityWhenTheSidebarIsHidden() throws {
        let app = ControlWindow(size: Self.small, list: 285)
        defer { app.close() }
        app.workspace.run(.sidebar)
        app.setList(285)
        let names = ["Show sidebar", "Search mail", "New message"]
        let resting = try names.map(app.frame)
        #expect(app.control("Use compact rows") != nil)
        app.workspace.choose(.newsletters)
        #expect(app.control("Use compact rows") == nil)
        #expect(app.control("Newsletters") != nil)
        #expect(try names.map(app.frame) == resting)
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
        let frame: CGRect
    }

    let workspace: Workspace
    private let window: NSWindow
    private let host: NSView

    init(_ workspace: Workspace = Workspace(), size: CGSize, list: CGFloat? = nil) {
        _ = NSApplication.shared
        self.workspace = workspace
        host = NSHostingView(rootView: MailWindow(workspace: workspace).environment(\.accessibilityEnabled, true))
        window = NSWindow(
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
            frame: window.convertFromScreen(number("accessibilityFrame")?.rectValue ?? .zero))
        return [control] + children.flatMap(controls)
    }
}
