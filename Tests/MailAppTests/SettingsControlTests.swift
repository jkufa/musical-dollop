import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized, .restartsStoppedRunLoop)
struct SettingsControlTests {
    private let footer = ["Use Sample Mail", "Done"]

    private func sending(_ provider: MailProvider) -> String {
        "Enable real sending for this session from \(provider.rawValue)"
    }

    private func settings(_ trial: RuleTrial) async throws -> SettingsSurface {
        let surface = SettingsSurface(AccountsView(accounts: trial.center))
        try await surface.settle()
        return surface
    }

    @Test func anAccountProblemStaysAboveAnUnmovedFooter() async throws {
        try await RuleTrial.run { trial in
            let surface = try await settings(trial)
            defer { surface.close() }
            let before = try footer.map { try surface.find($0).frame }
            let problem = "Workspace blocked Gmail access. Ask your administrator to review this OAuth client."
            trial.center.problem = problem
            try await surface.settle()
            let shown = try surface.find("Error: " + problem).frame
            #expect(try footer.map { try surface.find($0).frame } == before)
            #expect(surface.host.fittingSize == CGSize(width: 530, height: 520))
            #expect(surface.host.bounds.contains(shown) && shown.maxY <= before.map(\.minY).min() ?? 0)
            #expect(shown.minY >= surface.viewport.maxY)
            try surface.scroll(to: .greatestFiniteMagnitude)
            #expect(try surface.find("Error: " + problem).frame == shown)
        }
    }

    @Test func anAccountProblemRevealsTheActionThatFixesIt() async throws {
        try await RuleTrial.run { trial in
            let action = "Remove unavailable login from Keychain for iCloud"
            try await trial.center.disconnect(trial.workspace)
            trial.center.unavailable = [.iCloud]
            let surface = try await settings(trial)
            defer { surface.close() }
            #expect(surface.elements[action].map { !surface.viewport.contains($0.frame) } ?? true)
            trial.center.problem = "Couldn’t access the login in Keychain."
            try await surface.settle()
            #expect(surface.viewport.contains(try surface.find(action).frame))
        }
    }

    @Test func accountButtonsNameTheirAccount() async throws {
        try await RuleTrial.run { trial in
            let surface = try await settings(trial)
            defer { surface.close() }
            let work = surface.elements
            try surface.scroll(to: .greatestFiniteMagnitude)
            let personal = surface.elements
            for action in ["Open ", "Disconnect ", "Set Up "] {
                let suffix = action == "Set Up " ? " suggestions" : ""
                #expect(work[action + "Gmail" + suffix] != nil)
                #expect(personal[action + "iCloud" + suffix] != nil)
            }
            #expect(work["Remove tracking from links you open for Gmail"] != nil)
            #expect(personal["Remove tracking from links you open for iCloud"] != nil)
        }
    }

    @Test func aFailedSuggestedRuleExplainsItselfWithoutScrolling() async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            for number in 1...12 {
                try workspace.saveRule(
                    try #require(MailRule(match: .sender("sender\(number)@example.org"), include: false)))
            }
            let rule = try workspace.preset(.linkedInJobs)
            _ = try workspace.database?.save(rule, replacing: nil, applying: nil, in: .personal)
            trial.center.show(.rules)
            let surface = try await settings(trial)
            defer { surface.close() }
            let before = try footer.map { try surface.find($0).frame }
            try surface.scroll(to: .greatestFiniteMagnitude)
            let note = "The most specific rule wins. If two are equally specific, the newest wins."
            #expect(try surface.find(note).frame.minX < 40)
            try surface.press("Turn on " + rule.title)
            try await surface.settle()
            let problem = "Another rule already covers this mail. Edit that rule instead."
            let shown = try surface.find("Error: " + problem).frame
            #expect(shown.minY >= surface.viewport.maxY && shown.maxY <= before.map(\.minY).min() ?? 0)
            #expect(try footer.map { try surface.find($0).frame } == before)
        }
    }

    @Test func eachPhraseHasItsOwnRemoveButton() async throws {
        try await RuleTrial.run { trial in
            var draft = RuleDraft(address: "notes@example.com")
            draft.subjects = ["one", "two", "three", "four", "five"]
            let surface = SettingsSurface(
                RuleEditor(workspace: trial.workspace, draft: draft, onClose: trial.workspace.clearNotice).frame(
                    width: 530, height: 520))
            defer { surface.close() }
            try await surface.settle()
            #expect(surface.elements.keys.filter { $0.hasPrefix("Remove phrase") }.count == 5)
            try surface.press("Remove phrase 3")
            try await surface.settle()
            #expect(
                surface.elements.keys.filter { $0.hasPrefix("Remove phrase") }.sorted()
                    == (1...4).map { "Remove phrase \($0)" })
            #expect(surface.fields == ["notes@example.com", "one", "two", "four", "five"])
        }
    }

    @Test func emptySetupIsCentered() async throws {
        try await RuleTrial.run([]) { trial in
            trial.center.openFocusSetup(fromAccounts: true)
            let surface = try await settings(trial)
            defer { surface.close() }
            #expect(abs(try surface.find("No recent mail to choose from").frame.midX - 265) <= 1)
        }
    }

    @Test func categoryChoicesShareColumnsWithRoomForFocus() async throws {
        let surface = SettingsSurface(
            CategoryAppearancePicker(appearance: .constant(.suggested(for: "Travel"))).padding(20))
        defer { surface.close() }
        try await surface.settle()
        let emoji = try (CategoryAppearance.emojiChoices.map { "Emoji " + $0 } + ["Custom emoji"])
            .map { try surface.find($0).frame }
        let colors = try CategoryColor.allCases.map { try surface.find("Color " + $0.rawValue).frame }
        #expect(emoji.map(\.midX) == colors.map(\.midX))
        #expect((emoji + colors).allSatisfy { $0.size == CGSize(width: 24, height: 24) })
        #expect(zip(emoji, emoji.dropFirst()).allSatisfy { $1.minX - $0.maxX >= 4 })
        #expect(surface.host.fittingSize.width <= 342 + 40)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [("Travel", "💰"), ("Shopping", "💼")])
    func editingACategoryStartsFocusOnItsEmoji(name: String, next: String) async throws {
        var appearance = CategoryAppearance.suggested(for: name)
        let surface = SettingsSurface(
            CategoryAppearancePicker(
                appearance: Binding(get: { appearance }, set: { appearance = $0 }), focusesSelection: true
            )
            .padding(20))
        defer { surface.close() }
        surface.window.activate()
        try await surface.settle()
        try await surface.type("\t", 48)
        try await surface.type(" ", 49)
        #expect(appearance.emoji == next)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [("✈️", "Emoji ✈️"), ("🛍️", "Emoji 🛍️"), ("🧵", "Custom emoji")])
    func theAppearanceSheetOpensOnItsSelectedEmoji(emoji: String, choice: String) async throws {
        let workspace = Workspace()
        let saved = CategoryAppearance(emoji: emoji, color: .blue)
        try workspace.saveCategory("Trips", appearance: saved)
        workspace.session.categorySettings.present("Trips")
        let surface = SettingsSurface(CategorySettingsSheet(workspace: workspace))
        defer { surface.close() }
        try await surface.presentAsSheet()
        #expect(try surface.isFocused(choice))
        #expect(workspace.appearance(for: "Trips") == saved)
    }

    @Test(arguments: [MailProvider.gmail, .iCloud], [false, true])
    func enableSendingOpensOnThatAccountsCheckbox(provider: MailProvider, failed: Bool) async throws {
        try await RuleTrial.run { trial in
            let workspace = try #require(trial.center.connected[provider.space])
            if failed { trial.center.problem = "Couldn’t refresh mail. Check your connection." }
            trial.center.showSending(for: workspace)
            let surface = try await settings(trial)
            defer { surface.close() }
            try await surface.presentAsSheet()
            let name = sending(provider)
            #expect(surface.viewport.contains(try surface.find(name).frame))
            if NSApp.isFullKeyboardAccessEnabled {
                #expect(try surface.isFocused(name))
            }
            #expect(trial.center.connected.values.allSatisfy { $0.connection?.sendingEnabled == false })
            #expect(trial.center.requestedSending == nil)
            for button in footer {
                let frame = try surface.find(button).frame
                #expect(surface.host.bounds.contains(frame) && frame.minY >= surface.viewport.maxY)
            }
            try surface.scroll(to: 0)
            try await surface.settle()
            #expect(surface.offset == 0)
        }
    }

    @Test func closingAccountsForgetsTheSendingRequest() async throws {
        try await RuleTrial.run { trial in
            trial.center.showSending(for: trial.other)
            trial.center.presented = false
            trial.center.show(.accounts)
            let surface = try await settings(trial)
            defer { surface.close() }
            try await surface.presentAsSheet()
            #expect(try surface.offset == 0 && !surface.isFocused(sending(.gmail)))
        }
    }

    @Test(arguments: [MailProvider.gmail, .iCloud])
    func aSingleAccountShowsItsSendingControlWithoutScrolling(provider: MailProvider) async throws {
        try await RuleTrial.run { trial in
            try await trial.center.disconnect(provider == .gmail ? trial.workspace : trial.other)
            let surface = try await settings(trial)
            defer { surface.close() }
            #expect(surface.offset == 0)
            #expect(surface.viewport.contains(try surface.find(sending(provider)).frame))
        }
    }

    @Test(arguments: [1, 2] as [CGFloat])
    func aRejectedCategoryNameDoesNotMoveTheButtons(scale: CGFloat) async throws {
        let workspace = Workspace()
        workspace.session.categorySettings.present()
        let surface = SettingsSurface(CategorySettingsSheet(workspace: workspace), scale: scale)
        defer { surface.close() }
        surface.window.activate()
        try await surface.settle()
        let size = surface.host.fittingSize
        let button = try surface.find("Create Category").frame
        #expect(surface.elements.keys.allSatisfy { !$0.hasPrefix("Error") })
        let colors = try surface.find("Color gray").frame
        let gap = CGRect(x: 0, y: colors.maxY, width: surface.host.bounds.width, height: button.minY - colors.maxY)
        #expect(surface.names(in: gap).isEmpty)
        let fields = surface.controls.compactMap { $0 as? NSTextField }
        let name = fields.first { $0.isEditable && $0.stringValue.isEmpty }
        let field = try #require(name)
        try #require(surface.window.makeFirstResponder(field))
        field.currentEditor()?.insertText("Travel")
        try await surface.settle()
        #expect(gap.contains(try surface.find("Error: That name is already in use.").frame))
        #expect(surface.host.fittingSize == size)
        #expect(try surface.find("Create Category").frame == button)
    }
}

@MainActor
private struct SettingsSurface {
    struct Element {
        let node: NSObject
        let frame: CGRect
    }

    let window: KeyTestWindow
    let host: NSView
    private let parent = KeyTestWindow(
        contentRect: NSRect(x: -9000, y: -9000, width: 910, height: 578), styleMask: .borderless, backing: .buffered,
        defer: false)

    init(_ content: some View, scale: CGFloat? = nil) {
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: content.background(Color(nsColor: .windowBackgroundColor))
                .environment(\.accessibilityEnabled, true))
        window = KeyTestWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.scale = scale
        window.isReleasedWhenClosed = false
        parent.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    func presentAsSheet() async throws {
        try await settle()
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        parent.drawUnseen()
        parent.beginSheet(window, completionHandler: nil)
        window.activate()
        try await settle()
    }

    func close() {
        if window.sheetParent != nil { parent.endSheet(window) }
        parent.close()
        window.contentView = nil
        window.close()
    }

    func settle() async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(2))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
        }
    }

    var elements: [String: Element] {
        points.reduce(into: [:]) { found, point in
            guard let node = hit(point), let label = text(of: node), found[label] == nil else { return }
            found[label] = element(node)
        }
    }

    func find(_ label: String) throws -> Element {
        let node = points.lazy.compactMap(hit).first { text(of: $0) == label }
        return element(try #require(node, "Missing \(label) among \(elements.keys.sorted())"))
    }

    func names(in area: CGRect) -> Set<String> {
        let points = stride(from: area.minY + 0.5, to: area.maxY, by: 1).flatMap { height in
            stride(from: area.minX + 0.5, to: area.maxX, by: 1).map { CGPoint(x: $0, y: height) }
        }
        return Set(points.compactMap(hit).compactMap(text))
    }

    private var points: [CGPoint] {
        stride(from: CGFloat(4), to: host.bounds.height, by: 8).flatMap { height in
            stride(from: CGFloat(4), to: host.bounds.width, by: 8).map { CGPoint(x: $0, y: height) }
        }
    }

    private func element(_ node: NSObject) -> Element {
        let screen = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        return Element(node: node, frame: host.convert(window.convertFromScreen(screen), from: nil))
    }

    func isFocused(_ label: String) throws -> Bool { SheetControl(try find(label).node).isFocused }

    func press(_ label: String) throws {
        let node = try find(label).node
        let action = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
        try #require(node.responds(to: action))
        node.perform(action)
    }

    func type(_ characters: String, _ code: UInt16) async throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: characters, charactersIgnoringModifiers: characters,
                        isARepeat: false, keyCode: code)))
        }
        try await settle()
    }

    var controls: [NSControl] { views(in: host).compactMap { $0 as? NSControl } }

    var fields: [String] {
        controls.compactMap { $0 as? NSTextField }.filter(\.isEditable)
            .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
            .map(\.stringValue)
    }

    var offset: CGFloat { scroll?.contentView.bounds.minY ?? 0 }

    var viewport: CGRect { scroll.map { $0.convert($0.bounds, to: host) } ?? .null }

    func scroll(to offset: CGFloat) throws {
        let scroll = try #require(scroll)
        let end = (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, min(offset, end))))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layoutSubtreeIfNeeded()
    }

    private var scroll: NSScrollView? {
        views(in: host).compactMap { $0 as? NSScrollView }.max { $0.frame.height < $1.frame.height }
    }

    private func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    private func hit(_ point: CGPoint) -> NSObject? {
        host.accessibilityHitTest(window.convertPoint(toScreen: host.convert(point, to: nil))) as? NSObject
    }

    private func text(of node: NSObject) -> String? {
        [
            #selector(NSAccessibilityProtocol.accessibilityLabel),
            #selector(NSAccessibilityProtocol.accessibilityTitle),
            #selector(NSAccessibilityProtocol.accessibilityValue),
        ]
        .lazy.filter(node.responds).compactMap { node.perform($0)?.takeUnretainedValue() as? String }
        .first { !$0.isEmpty }
    }
}
