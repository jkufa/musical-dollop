import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
struct WorkspaceTests {
    @Test func letterAliasesRankOnlyAvailableCommandsAndAllowLongerQueries() {
        let workspace = Workspace()
        workspace.run(.next)
        workspace.togglePalette()
        for command in [MailCommand.move, .settle, .next, .previous] {
            workspace.query = command.shortcut.lowercased()
            #expect(workspace.results.first == command)
            #expect(workspace.results.count == Set(workspace.results).count)
            #expect(workspace.highlight == 0)
        }
        workspace.query = "V"
        #expect(workspace.results.first == .move)
        workspace.query = "ve"
        #expect(workspace.results.contains(.move))
        workspace.query = "view"
        #expect(!workspace.results.contains(.move))
        workspace.query = "e"
        #expect(workspace.results.contains(.compose))
        #expect(workspace.inbox.selected?.id == 2)
        workspace.run(.move)
        workspace.query = "e"
        #expect(!workspace.results.contains(.settle))
        workspace.togglePalette()
        workspace.run(.previous)
        workspace.togglePalette()
        workspace.query = "K"
        #expect(!workspace.results.contains(.previous))
    }

    @Test func singleLettersAndPasteBelongToTextInputs() throws {
        let workspace = Workspace()
        let letters = try [
            event("v", code: 9), event("e", code: 14), event("j", code: 38), event("k", code: 40),
            event("v", code: 9, flags: .command),
        ]
        workspace.togglePalette()
        for letter in letters {
            #expect(!workspace.handleKey(letter, editing: true))
            #expect(!workspace.handleKey(letter, editing: false))
        }
        workspace.togglePalette()
        workspace.run(.reply)
        for letter in letters {
            #expect(!workspace.handleKey(letter, editing: true))
        }
        #expect(workspace.editor != nil)
    }

    @Test func layoutKeepsSelection() {
        let workspace = Workspace()
        workspace.run(.next)
        let thread = workspace.inbox.selected
        workspace.run(.density)
        workspace.run(.sidebar)
        #expect(workspace.density == .compact)
        #expect(!workspace.sidebar)
        workspace.run(.zen)
        #expect(workspace.zen)
        #expect(workspace.enabled(.sidebar))
        workspace.run(.zen)
        #expect(!workspace.zen)
        #expect(!workspace.sidebar)
        #expect(workspace.inbox.selected == thread)
    }

    @Test func samplePreparationPreservesNewFilingAndSelection() async throws {
        let workspace = Workspace()
        workspace.run(.samples)
        let preparation = try #require(workspace.work.sampleTask)
        workspace.run(.settle)
        workspace.select(8)
        await preparation.value
        #expect(workspace.inbox.threads.count == 9999)
        #expect(workspace.inbox.selected?.id == 8)
        #expect(workspace.work.mail.location(1) == .settled)
        workspace.run(.samples)
        workspace.run(.samples)
        let loading = try #require(workspace.work.sampleTask)
        workspace.run(.reply)
        await loading.value
        #expect(workspace.editor?.draft.threadID == 8)
        #expect(!workspace.largeSample)
    }

    @Test func filterAndResizeSamples() async {
        let workspace = Workspace()
        workspace.choose(.unread)
        #expect(!workspace.inbox.threads.isEmpty)
        #expect(!workspace.inbox.threads.contains { !$0.unread })
        workspace.run(.next)
        let selected = workspace.inbox.selected
        workspace.run(.samples)
        await workspace.session.sampleTask?.value
        #expect(workspace.inbox.selected == selected)
        workspace.choose(.inbox)
        #expect(workspace.inbox.threads.count == 10_000)
        workspace.select(9_999)
        #expect(workspace.inbox.selected?.id == 9_999)
        workspace.run(.samples)
        await workspace.session.sampleTask?.value
        #expect(workspace.inbox.selectedIndex == 0)
    }

    @Test func paletteShowsCurrentSpaceAndLatestTenWordPreview() {
        let workspace = Workspace()
        var draft = Draft(space: .work)
        draft.body = "  One\ntwo\tthree four  five six seven eight nine ten eleven twelve"
        let editor = workspace.library.start(draft)
        var other = Draft(space: .personal)
        other.body = draft.body
        _ = workspace.library.start(other)
        workspace.showPalette()
        workspace.query = "One two"
        #expect(workspace.results == [.resume(editor.id)])
        #expect(workspace.paletteOptions.first?.title == "Draft · One two three four five six seven eight nine ten")
        workspace.query = "eleven"
        #expect(workspace.results.isEmpty)
        editor.draft.body = "Eleven"
        #expect(workspace.results == [.resume(editor.id)])
        #expect(workspace.paletteOptions.first?.title == "Draft · Eleven")
    }

    @Test func reapplyingFilterKeepsSelectionUntilPaletteStepChanges() {
        let workspace = Workspace()
        workspace.showPalette()
        workspace.moveHighlight(by: 5)
        workspace.query = ""
        #expect(workspace.highlight == 5)
        workspace.showPalette(step: .move)
        #expect(workspace.highlight == 0)
        workspace.moveHighlight(by: 1)
        workspace.togglePalette()
        workspace.togglePalette()
        #expect(workspace.highlight == 0)
    }

    @Test func commandsReflectSelectionAndSearch() {
        let workspace = Workspace()
        workspace.togglePalette()
        #expect(!workspace.results.contains(.previous))
        workspace.moveHighlight(by: 1)
        #expect(workspace.highlight == 1)
        workspace.query = "nothing matches"
        workspace.confirm()
        #expect(workspace.palette)
        #expect(workspace.highlight == 0)
        workspace.query = "nExT"
        workspace.confirm()
        #expect(!workspace.palette)
        #expect(workspace.query.isEmpty)
        #expect(workspace.inbox.selectedIndex == 1)
        #expect(workspace.results.contains(.previous))
    }

    @Test func emptySelectionDisablesThreadActions() {
        let workspace = Workspace(threads: [])
        workspace.confirm()
        #expect(!workspace.zen)
        #expect(!workspace.enabled(.previous))
        #expect(!workspace.enabled(.next))
        #expect(!workspace.enabled(.zen))
    }

    @Test func arrowsFollowTheActiveSurface() throws {
        let workspace = Workspace()
        let down = try event("\u{f701}", code: 125, flags: .function)
        let upArrow = try event("\u{f700}", code: 126, flags: .function)
        #expect(workspace.handleKey(down, editing: false))
        #expect(workspace.inbox.selectedIndex == 1)
        workspace.run(.zen)
        #expect(!workspace.handleKey(down, editing: false))
        #expect(!workspace.handleKey(upArrow, editing: false))
        workspace.togglePalette()
        #expect(workspace.handleKey(down, editing: true))
        #expect(workspace.highlight == 1)
        #expect(workspace.handleKey(upArrow, editing: true))
        #expect(workspace.highlight == 0)
        #expect(workspace.inbox.selectedIndex == 1)
    }

    @Test func paletteRestoresThePreviousResponderOnlyInTheSameMode() {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 450), styleMask: .borderless,
            backing: .buffered, defer: false)
        let monitor = WindowKeys.KeyMonitor(workspace: Workspace())
        let reader = NSTextView()
        let search = NSTextView()
        window.contentView = monitor
        monitor.addSubview(reader)
        monitor.addSubview(search)
        window.makeFirstResponder(reader)
        monitor.updatePaletteFocus(visible: true, zen: false)
        window.makeFirstResponder(search)
        monitor.updatePaletteFocus(visible: false, zen: false)
        #expect(window.firstResponder === reader)
        monitor.updatePaletteFocus(visible: true, zen: false)
        window.makeFirstResponder(search)
        monitor.updatePaletteFocus(visible: false, zen: true)
        #expect(window.firstResponder !== reader)
    }

    @Test func typingAndNavigatingAreSeparate() throws {
        let workspace = Workspace()
        let next = try event("j", code: 38)
        let enter = try event("\r", code: 36)
        let escape = try event("\u{1B}", code: 53)
        #expect(!workspace.handleKey(next, editing: true))
        #expect(!workspace.handleKey(enter, editing: true))
        #expect(workspace.handleKey(next, editing: false))
        #expect(!workspace.handleKey(enter, editing: false))
        #expect(!workspace.zen)
        let zen = try event("z", code: 6, flags: [.command, .option])
        #expect(workspace.handleKey(zen, editing: false))
        #expect(workspace.zen)
        let palette = try event("k", code: 40, flags: .command)
        #expect(workspace.handleKey(palette, editing: false))
        #expect(!workspace.handleKey(next, editing: true))
        #expect(workspace.handleKey(escape, editing: true))
        #expect(!workspace.palette)
        #expect(workspace.zen)
        #expect(workspace.handleKey(escape, editing: false))
        #expect(!workspace.zen)
        #expect(workspace.inbox.selectedIndex == 1)
    }

    private func event(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
    }
}
