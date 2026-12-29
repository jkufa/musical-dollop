import AppKit
import MailCore
import Testing
import WebKit

@testable import MailApp

extension HotkeyTests {
    enum ZenOrigin: CaseIterable { case list, message }

    @Test(arguments: ZenOrigin.allCases)
    func zenPutsFocusOnTheReaderAndScrollsItWithTheKeyboard(origin: ZenOrigin) async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        app.workspace.select(2)
        app.host.layoutSubtreeIfNeeded()
        if origin == .list { try app.focus(ConversationTable.self) } else { try app.focus(WKWebView.self) }
        let start = try #require(app.window.firstResponder)
        try await app.enterZen()
        let scroll = try #require(app.reader?.enclosingScrollView)
        try await app.until { scroll.documentView.map { $0.frame.height > scroll.contentSize.height * 2 } == true }

        let top = scroll.contentView.bounds.minY
        let line = try app.scroll("\u{f701}", 125, .function, in: scroll)
        #expect(line > top)
        #expect(try app.scroll("\u{f700}", 126, .function, in: scroll) == top)
        let page = try app.scroll(" ", 49, in: scroll)
        #expect(page > line && page - top < scroll.contentSize.height)
        #expect(try app.scroll(" ", 49, .shift, in: scroll) == top)
        #expect(try app.scroll("\u{f72d}", 121, .function, in: scroll) == page)
        #expect(try app.scroll("\u{f72c}", 116, .function, in: scroll) == top)
        let end = try app.scroll("\u{f72b}", 119, .function, in: scroll)
        #expect(end + scroll.contentSize.height >= scroll.contentView.documentRect.maxY - 1)
        #expect(try app.scroll("\u{f729}", 115, .function, in: scroll) == top)
        #expect(app.workspace.inbox.selected?.id == 2 && app.window.firstResponder === app.reader)

        try app.focus(MessageWebView.self)
        #expect(try app.scroll("\u{f701}", 125, .function, in: scroll) == line)

        app.window.makeFirstResponder(app.reader)
        try app.press("\u{1b}", 53)
        try await app.until { app.window.firstResponder === start }
        #expect(!app.workspace.zen && app.reader == nil)
    }

    @Test func tabReachesEveryReaderActionFromTheZenReader() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try await app.enterZen()
        guard NSApp.isFullKeyboardAccessEnabled else { return }
        let reader = try #require(app.reader)
        var stops: [CGRect] = []
        for _ in 0..<12 {
            app.window.selectNextKeyView(nil)
            await app.settle()
            if app.window.firstResponder === reader { break }
            let stop = try #require(app.window.firstResponder as? NSView)
            stops.append(stop.convert(stop.bounds, to: app.host))
        }
        #expect(app.window.firstResponder === reader)
        #expect(stops.contains { $0.minY < 49 && $0.maxX < 300 })
        #expect(stops.contains { $0.minY > 49 && $0.height == 28 })
    }

    @Test func theZenReaderShowsFocusOnlyWhenTabReachesIt() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        app.workspace.select(2)
        app.host.layoutSubtreeIfNeeded()
        try app.focus(ConversationTable.self)
        try await app.enterZen()
        let reader = try #require(app.reader)
        let scroll = try #require(reader.enclosingScrollView)
        try await app.until { scroll.documentView.map { $0.frame.height > scroll.contentSize.height } == true }
        func ring() -> FocusRing? { scroll.subviews.lazy.compactMap { $0 as? FocusRing }.first { !$0.isHidden } }
        #expect(ring() == nil && scroll.isAccessibilityFocused() && scroll.accessibilityLabel() == "Reader")
        #expect(app.window.accessibilityFocusedUIElement as? NSView === scroll)

        app.window.selectKeyView(following: reader)
        await app.settle()
        if !NSApp.isFullKeyboardAccessEnabled {
            #expect(app.window.firstResponder === reader && scroll.isAccessibilityFocused())
            #expect(ring() == nil)
            #expect(try app.scroll(" ", 49, in: scroll) > 0)
            try #require(app.window.makeFirstResponder(nil))
            #expect(!scroll.isAccessibilityFocused() && ring() == nil)
            return
        }
        try #require(app.window.firstResponder !== reader)
        #expect(!scroll.isAccessibilityFocused())
        for backward in [true, false] {
            for _ in 0..<12 where app.window.firstResponder !== reader {
                if backward { app.window.selectPreviousKeyView(nil) } else { app.window.selectNextKeyView(nil) }
                await app.settle()
            }
            let shown = try #require(ring())
            #expect(app.window.firstResponder === reader && scroll.isAccessibilityFocused())
            func checkClearance() {
                let view = scroll.contentView.frame
                let frame = shown.frame
                #expect(frame.minX == view.minX + 6 && frame.maxX == scroll.bounds.maxX - 6)
                #expect(frame.minY + shown.borderWidth < view.minY)
                #expect(frame.maxY - shown.borderWidth > view.maxY)
                #expect(app.host.convert(frame, from: scroll).minY == 55)
                #expect(app.host.convert(frame, from: scroll).maxY == app.host.bounds.maxY - 6)
            }
            checkClearance()
            app.window.setContentSize(CGSize(width: backward ? 1000 : 1220, height: backward ? 600 : 720))
            await app.settle()
            let frame = shown.frame
            checkClearance()
            #expect(try app.scroll(" ", 49, in: scroll) > 0)
            #expect(ring()?.frame == frame && shown.hitTest(CGPoint(x: frame.midX, y: frame.midY)) == nil)
            _ = try app.scroll("\u{f729}", 115, .function, in: scroll)
            app.window.deactivate()
            #expect(ring() == nil)
            app.window.activate()
            #expect(ring() != nil)
            app.window.selectNextKeyView(nil)
            await app.settle()
            #expect(ring() == nil && !scroll.isAccessibilityFocused())
        }

        app.window.makeFirstResponder(reader)
        try app.press("\u{1b}", 53)
        try await app.until { app.window.firstResponder === app.table }
        #expect(ring() == nil && !scroll.isAccessibilityFocused())
    }

    @Test func zenFollowsTheNextThreadAndReturnsFromAFoldedReply() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try await app.enterZen()
        let first = try #require(app.reader)
        try app.press("j", 38)
        try await app.until { app.reader != nil && app.reader !== first && app.window.firstResponder === app.reader }

        try app.press("r", 15, .command)
        let body = try #require(app.workspace.editor?.bodyView)
        try await app.until { app.window.firstResponder === body }
        try app.insert("ac")
        body.setSelectedRange(NSRange(location: 1, length: 0))
        try app.press("z", 6, [.option, .command])
        await app.settle()
        try app.press("z", 6, [.option, .command])
        await app.settle()
        #expect(app.workspace.zen && app.window.firstResponder === body)
        #expect(body.selectedRange() == NSRange(location: 1, length: 0))
        try app.insert("b")
        try app.press("\u{1b}", 53)
        try await app.until { app.workspace.editor == nil && app.window.firstResponder === app.reader }
        #expect(app.workspace.zen && app.workspace.drafts.first?.draft.body == "abc")
        try app.press("\u{1b}", 53)
        try await app.until { app.window.firstResponder === app.table }
    }

    @Test func zenFromThePaletteFocusesTheReaderAndThePaletteReturnsThere() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try app.press("k", 40, .command)
        app.workspace.query = "zen"
        try app.press("\r", 36)
        try await app.until { app.workspace.zen && app.window.firstResponder === app.reader }
        try app.press("k", 40, .command)
        await app.settle()
        #expect(app.workspace.editingText && app.window.firstResponder !== app.reader)
        try app.press("\u{1b}", 53)
        try await app.until { app.window.firstResponder === app.reader }
        try app.press("\u{1b}", 53)
        try await app.until { app.window.firstResponder === app.table }
    }

    @Test func leavingZenForSearchKeepsTheSearchField() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        try await app.enterZen()
        try app.press("f", 3, .command)
        try await app.until { (app.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        await app.settle()
        #expect(!app.workspace.zen && (app.window.firstResponder as? NSTextView)?.isFieldEditor == true)
    }

    @Test func undoHintAndKeyFollowTheFocusedText() async throws {
        let app = TestWindow()
        defer { app.close() }
        app.window.activate()
        let workspace = app.workspace
        try app.focus(ConversationTable.self)
        try app.press("e", 14)
        #expect(!workspace.editingText && workspace.enabled(.undo))
        #expect(workspace.results.contains(.undo) && MailCommand.undo.paletteHint == "⌘Z")

        try app.press("f", 3, .command)
        try await app.until { (app.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        #expect(workspace.editingText)
        let search = try app.searchEditor()
        search.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0), replacementRange: search.selectedRange())
        try app.press("z", 6, .command)
        #expect(search.hasMarkedText() && workspace.editingText && workspace.enabled(.undo))
        search.unmarkText()

        try app.press("k", 40, .command)
        try app.press("z", 6, .command)
        #expect(workspace.palette && workspace.editingText && workspace.enabled(.undo))
        try app.press("\u{1b}", 53)

        try app.focus(ConversationTable.self)
        #expect(!workspace.editingText)
        try app.press("z", 6, .command)
        #expect(!workspace.enabled(.undo) && workspace.inbox.selected?.id == 1)
    }
}

extension TestWindow {
    fileprivate var reader: ReadingFocus.Target? {
        func find(_ view: NSView) -> ReadingFocus.Target? {
            if let target = view as? ReadingFocus.Target, target.acceptsFirstResponder { return target }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(host)
    }

    fileprivate func enterZen() async throws {
        try press("z", 6, [.option, .command])
        try await until { workspace.zen && reader != nil && window.firstResponder === reader }
    }

    fileprivate func scroll(
        _ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in scroll: NSScrollView
    ) throws -> CGFloat {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
        #expect(!workspace.handleKey(event, editing: false))
        window.sendEvent(event)
        return scroll.contentView.bounds.minY
    }

    func until(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
        try #require(ready())
    }
}
