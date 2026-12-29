import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct RuleSheetWindow {
    enum Shortcut: String {
        case `return` = "\r"
        case escape = "\u{1b}"
        case undo = "z"

        var code: UInt16 {
            switch self {
            case .return: 36
            case .escape: 53
            case .undo: 6
            }
        }
    }

    enum PageKey: String {
        case pageUp = "\u{F72C}"
        case pageDown = "\u{F72D}"

        var code: UInt16 { self == .pageUp ? 116 : 121 }
    }

    let window: KeyTestWindow
    let host: NSView

    init(_ content: some View) {
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: content.background(Color(nsColor: .windowBackgroundColor))
                .environment(\.accessibilityEnabled, true))
        window = KeyTestWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    var elementsUnderPointer: [SheetControl] {
        let step = NSSize(width: 20, height: 10)
        let columns = Array(stride(from: step.width / 2, to: host.bounds.width, by: step.width))
        let rows = Array(stride(from: step.height / 2, to: host.bounds.height, by: step.height))
        let points = rows.flatMap { row in columns.map { NSPoint(x: $0, y: row) } }
        return points.reduce(into: []) { found, point in
            let location = window.convertPoint(toScreen: host.convert(point, to: nil))
            guard let element = host.accessibilityHitTest(location) as? NSObject else { return }
            let control = SheetControl(element)
            if !found.contains(where: control.matches) { found.append(control) }
        }
    }

    var checkboxes: [SheetControl] { elementsUnderPointer.filter { $0.role == .checkBox && !$0.isSwitch } }
    var switches: [SheetControl] { elementsUnderPointer.filter(\.isSwitch) }

    func button(_ name: String) -> SheetControl? {
        elementsUnderPointer.first { $0.role == .button && !$0.isSwitch && $0.name == name }
    }

    func press(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let control = try #require(
            self.button(name), "No “\(name)” in \(summary)", sourceLocation: sourceLocation)
        try control.press(sourceLocation: sourceLocation)
    }

    func send(_ shortcut: Shortcut, _ modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                characters: shortcut.rawValue, charactersIgnoringModifiers: shortcut.rawValue, isARepeat: false,
                keyCode: shortcut.code))
        return window.performKeyEquivalent(with: event)
    }

    func frame(of control: SheetControl) -> NSRect {
        host.convert(window.convertFromScreen(control.frame), from: nil)
    }

    func layoutAndFocusRing(of control: SheetControl) throws -> [NSRect] {
        let view = try #require(control.view)
        return [view.bounds, view.focusRingMaskBounds].map { view.convert($0, to: host) }
    }

    func scrollToEnd() {
        guard let scroll = views(NSScrollView.self).first, let document = scroll.documentView else { return }
        document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.maxY : document.bounds.minY))
        host.layoutSubtreeIfNeeded()
    }

    var viewport: NSRect {
        get throws {
            let scroll = try #require(views(NSScrollView.self).first)
            return scroll.convert(scroll.bounds, to: host)
        }
    }

    func scroll(to offset: CGFloat) throws {
        let document = try #require(views(NSScrollView.self).first?.documentView)
        document.scroll(NSPoint(x: 0, y: document.isFlipped ? offset : document.bounds.maxY - offset))
        host.layoutSubtreeIfNeeded()
    }

    func contentsFromTopToBottom() throws -> [SheetControl] {
        let scroll = try #require(views(NSScrollView.self).first)
        let document = try #require(scroll.documentView)
        let start = scroll.documentVisibleRect.minY
        let pages = stride(from: 0, to: document.bounds.height, by: scroll.documentVisibleRect.height)
        let found = try pages.reduce(into: [SheetControl]()) { found, offset in
            try self.scroll(to: offset)
            for control in elementsUnderPointer where !found.contains(where: control.matches) { found.append(control) }
        }
        try self.scroll(to: start)
        return found
    }

    var offset: CGFloat {
        get throws { try #require(views(NSScrollView.self).first).documentVisibleRect.minY }
    }

    var lastOffset: CGFloat {
        get throws {
            let scroll = try #require(views(NSScrollView.self).first)
            return try #require(scroll.documentView).bounds.height - scroll.documentVisibleRect.height
        }
    }

    func turnPage(_ key: PageKey) async throws {
        let start = try offset
        try strike(key.rawValue, key.code)
        let deadline = ContinuousClock.now + .seconds(3)
        while try offset == start && ContinuousClock.now < deadline { await settle() }
        try #require(try offset != start, "\(key) didn’t scroll. \(summary)")
        var last = start
        while try offset != last {
            try #require(ContinuousClock.now < deadline, "The page kept scrolling")
            last = try offset
            try await Task.sleep(for: .milliseconds(50))
            await settle()
        }
        try #require(key == .pageDown ? last > start : last < start)
    }

    func isFocused(_ control: SheetControl) -> Bool {
        let focused = (window.accessibilityFocusedUIElement as? NSObject).map(SheetControl.init)
        return control.isFocused || focused.map(control.matches) == true
    }

    func tab(to control: SheetControl) async throws -> Bool {
        try #require(window.makeFirstResponder(host))
        for _ in elementsUnderPointer where !isFocused(control) {
            try await pressTab()
        }
        return isFocused(control)
    }

    func pressTab() async throws {
        try strike("\t", 48)
        await settle()
    }

    func pressSpace() throws { try strike(" ", 49) }

    private func strike(_ key: String, _ code: UInt16) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
    }

    func settle() async {
        for _ in 0..<3 {
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
    }

    private func views<View: NSView>(_: View.Type) -> [View] {
        func collect(_ view: NSView) -> [View] {
            [view as? View].compactMap(\.self) + view.subviews.flatMap(collect)
        }
        return collect(host)
    }

    var summary: String {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        let drawn = views(NSControl.self).map { "\(type(of: $0))" }
        let focus = window.firstResponder.map { "\(type(of: $0))" } ?? "nothing"
        let access = NSApp.isFullKeyboardAccessEnabled ? "on" : "off"
        return "\(version), Full Keyboard Access \(access), focus on \(focus): "
            + "\(elementsUnderPointer.map(\.summary)), drawn by \(drawn)"
    }

    func layout() async {
        await Task.yield()
        host.layoutSubtreeIfNeeded()
    }

    func saveImage(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["RULE_RENDERS"] else { return }
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let data = try #require(image.representation(using: .png, properties: [:]))
        try data.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

@MainActor
@Suite(.serialized, .restartsStoppedRunLoop)
struct RuleViewTests {
    private func render(_ view: some View, name: String) async throws -> NSSize {
        let sheet = RuleSheetWindow(view)
        defer { sheet.close() }
        let host = sheet.host
        await sheet.layout()
        try sheet.saveImage(name)
        return host.fittingSize
    }

    @Test func stoppingTheRunLoopLeavesTheTestsRunning() async throws {
        for _ in 1...3 {
            CFRunLoopStop(CFRunLoopGetMain())
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test(arguments: [false, true])
    func undoInRulesTargetsTheChosenAccountEvenWhenTheMailWindowShowsAnother(byKey: Bool) async throws {
        try await RuleTrial.run { trial in
            let personal = trial.workspace
            let work = trial.other
            trial.center.switchAccount(to: .work)
            work.select(try work.thread(RuleTrial.first).id)
            work.run(.settle)
            let rule = try personal.preset(.linkedInJobs)
            try personal.saveRule(rule, applying: personal.session.mail.preview(rule, among: []))
            try #require(try !personal.inFocus(RuleTrial.first))
            try #require(try !work.inFocus(RuleTrial.first))
            trial.center.show(.rules)
            let pane = RulesPane(accounts: trial.center, draft: .constant(nil), chosen: .constant(.personal))
            let sheet = RuleSheetWindow(pane.frame(width: 500, height: 500))
            defer { sheet.close() }
            let undo = "Undo rule change in Personal"
            try await trial.wait(in: sheet) { sheet.button(undo) != nil }
            if byKey { #expect(try sheet.send(.undo, .command)) } else { try sheet.press(undo) }
            try await trial.wait(in: sheet) { personal.session.rules.isEmpty }
            #expect(try personal.inFocus(RuleTrial.first))
            #expect(try !work.inFocus(RuleTrial.first))
            #expect(trial.center.current === work)
        }
    }

    @Test func settingsStayWithinASmallWindowWithTwoAccountsAndManyRules() async throws {
        try await RuleTrial.run([RuleTrial.first, RuleTrial.next, "Mira sent you a message"]) { trial in
            let center = trial.center
            let accounts = try await render(AccountsView(accounts: center), name: "accounts")
            center.show(.rules)
            let empty = try await render(AccountsView(accounts: center), name: "rules-empty")
            try trial.workspace.saveRule(trial.workspace.preset(.linkedInJobs))
            for number in 1...12 {
                let rule = try #require(
                    MailRule(match: .sender("sender\(number)@example.org"), category: "Reading", include: false))
                try trial.workspace.saveRule(rule)
            }
            let full = try await render(AccountsView(accounts: center), name: "rules-full")
            for size in [accounts, empty, full] { #expect(size.width <= 530 && size.height <= 520) }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func applyingEarlierMatchesUsesTheBatchShownWhenSelected(include: Bool, byKey: Bool) async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            var draft = RuleDraft()
            draft.scope = .kind(.linkedInJobs)
            draft.include = include
            draft.category = include ? nil : "Jobs"
            workspace.ruleDraft = draft
            let editor = RuleEditor(workspace: workspace, draft: draft) { workspace.ruleDraft = nil }
            let sheet = RuleSheetWindow(editor.frame(width: 500, height: 500))
            defer { sheet.close() }
            try await trial.wait(in: sheet) {
                sheet.scrollToEnd()
                return !sheet.switches.isEmpty
            }
            let toggle = try #require(sheet.switches.first)
            try toggle.press()
            try await trial.wait(in: sheet) { toggle.isOn }
            await trial.receive(RuleTrial.next)
            sheet.host.layoutSubtreeIfNeeded()
            if byKey { #expect(try sheet.send(.return)) } else { try sheet.press("Create Rule") }
            try await trial.wait(in: sheet) { workspace.ruleDraft == nil }
            #expect(try workspace.inFocus(RuleTrial.first) == include)
            let target = try workspace.offer(RuleTrial.first).target
            #expect(workspace.session.mail.suggestionRequest(for: target, categories: []) == nil)
            #expect(try workspace.inFocus(RuleTrial.next) && workspace.category(RuleTrial.next) == nil)
            await trial.receive("8 new jobs for you")
            #expect(try workspace.inFocus("8 new jobs for you") == include)
        }
    }

    private func senderRule(in workspace: Workspace) async -> RuleSheetWindow {
        var draft = RuleDraft(address: "rail@example.com")
        draft.scope = .sender
        draft.include = false
        let editor = RuleEditor(workspace: workspace, draft: draft) { Issue.record("The editor closed") }
        let sheet = RuleSheetWindow(editor.frame(width: 500, height: 500))
        sheet.window.activate()
        await sheet.layout()
        return sheet
    }

    private func outline(_ controls: [SheetControl]) -> [String] {
        controls.compactMap { control in
            if control.isSwitch { return control.isOn ? "Applying" : "Not applying" }
            if control.role == .checkBox { return control.name }
            return control.name.hasPrefix("Trip receipt") ? control.name.components(separatedBy: ",").first : nil
        }
    }

    @Test(arguments: [false, true], [0, 300] as [CGFloat])
    func showingEveryMatchLeavesItsCheckboxInPlaceAndInFocus(byKey: Bool, offset: CGFloat) async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 140))
        let inbox = workspace.inbox.threads.map(\.id)
        let sheet = await senderRule(in: workspace)
        defer { sheet.close() }
        let box = try #require(sheet.checkboxes.first, "\(sheet.summary)")
        let reached = try await sheet.tab(to: box)
        #expect(reached == NSApp.isFullKeyboardAccessEnabled, "\(sheet.summary)")
        try sheet.scroll(to: offset)
        await sheet.settle()
        let place = try sheet.layoutAndFocusRing(of: box)
        #expect(try sheet.viewport.contains(place[0]))
        for count in [5, 14, 5] {
            let all = count > 5
            if box.isOn != all {
                if byKey && reached { try sheet.pressSpace() } else { try box.press() }
                await sheet.settle()
            }
            #expect(sheet.checkboxes.map(\.name) == ["Show all 14 emails"])
            #expect(box.isOn == all && sheet.isFocused(box) == reached)
            #expect(try sheet.layoutAndFocusRing(of: box) == place)
            let receipts = (1...count).map { "Trip receipt #\($0)" }
            #expect(
                outline(try sheet.contentsFromTopToBottom()) == ["Show all 14 emails"] + receipts + ["Not applying"])
        }
        #expect(workspace.inbox.threads.map(\.id) == inbox && workspace.session.rules.isEmpty)
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func pageKeysReachEveryMatchFromTheFocusedCheckbox() async throws {
        let workspace = Workspace(threads: SampleMail.work(count: 140))
        let sheet = await senderRule(in: workspace)
        defer { sheet.close() }
        let box = try #require(sheet.checkboxes.first, "\(sheet.summary)")
        try #require(try await sheet.tab(to: box), "\(sheet.summary)")
        let place = try sheet.layoutAndFocusRing(of: box)
        try sheet.pressSpace()
        await sheet.settle()
        var pages = [outline(sheet.elementsUnderPointer)]
        while try sheet.offset < sheet.lastOffset {
            try await sheet.turnPage(.pageDown)
            pages.append(outline(sheet.elementsUnderPointer))
            #expect(sheet.isFocused(box) && box.isOn)
        }
        let read = pages.joined().reduce(into: [String]()) { read, name in
            if !read.contains(name) { read.append(name) }
        }
        #expect(read == ["Show all 14 emails"] + (1...14).map { "Trip receipt #\($0)" } + ["Not applying"])
        while try sheet.offset > 0 { try await sheet.turnPage(.pageUp) }
        #expect(sheet.isFocused(box) && box.isOn)
        #expect(try sheet.layoutAndFocusRing(of: box) == place)
        try sheet.pressSpace()
        await sheet.settle()
        #expect(!box.isOn && workspace.session.rules.isEmpty)
    }

    @Test func theEditorRendersEachKindOfRule() async throws {
        try await RuleTrial.run([RuleTrial.first, "Weekly notes 12", "Weekly notes 13", RuleTrial.next]) { trial in
            let workspace = trial.workspace
            workspace.openRule(try workspace.offer(RuleTrial.first))
            var draft = try #require(workspace.ruleDraft)
            @MainActor func editor(_ draft: RuleDraft, _ name: String) async throws {
                let view = RuleEditor(workspace: workspace, draft: draft, onClose: workspace.clearNotice).frame(
                    width: 500, height: 500)
                let size = try await render(view, name: name)
                #expect(size.width <= 500 && size.height <= 500)
            }
            try await editor(draft, "editor-kind")
            draft.include = false
            draft.category = "Jobs"
            try await editor(draft, "editor-ready")
            draft.scope = .subject
            draft.subjects = ["new jobs", "weekly notes"]
            try await editor(draft, "editor-subject")
            try await editor(RuleDraft(), "editor-blank")
            try await editor(RuleDraft(editing: workspace.preset(.linkedInApplications)), "editor-edit")
        }
    }
}

extension HotkeyTests {
    @Test func theRuleEditorOpensFromCommandsAndProtectsMailShortcuts() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("k", 40, .command)
        workspace.query = "create rule"
        try #require(workspace.results.first == .rule)
        try app.press("\r", 36)
        #expect(!workspace.palette && workspace.ruleDraft != nil)
        let selected = workspace.inbox.selected
        try app.press("e", 14)
        try app.press("k", 40, .command)
        try app.press("A", 0, [.command, .shift])
        #expect(!workspace.palette && workspace.inbox.selected == selected)
        #expect(workspace.session.mail.lastDestination == nil)
        workspace.ruleDraft = nil
        try app.focus(ConversationTable.self)
        try app.press("A", 0, [.command, .shift])
        #expect(workspace.ruleDraft == nil)
        if workspace.palette { try app.press("\u{1b}", 53) }
        try app.press("e", 14)
        #expect(workspace.session.mail.lastDestination == .settled)
    }

    @Test func undoShortcutReversesAnAppliedRule() throws {
        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        let thread = try #require(workspace.inbox.threads.first { $0.messages.count == 1 })
        let count = workspace.inbox.threads.count
        let rule = try #require(MailRule(match: .sender(thread.latest.address), include: false))
        try workspace.saveRule(rule, applying: workspace.session.mail.preview(rule, among: []))
        #expect(workspace.inbox.threads.count < count)
        try app.focus(ConversationTable.self)
        try app.press("z", 6, .command)
        #expect(workspace.inbox.threads.count == count && workspace.session.rules.isEmpty)
    }
}
