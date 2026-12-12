import AppKit
import MailCore
import Testing

@testable import MailApp

@MainActor
struct WorkspaceTests {
    @Test func layoutKeepsSelection() {
        let workspace = Workspace()
        workspace.run(.next)
        let thread = workspace.inbox.selected
        workspace.run(.density)
        workspace.run(.sidebar)
        #expect(workspace.density == .compact)
        #expect(!workspace.sidebar)
        workspace.confirm()
        #expect(workspace.reading)
        #expect(!workspace.enabled(.sidebar))
        workspace.confirm()
        #expect(!workspace.reading)
        #expect(!workspace.sidebar)
        #expect(workspace.inbox.selected == thread)
    }

    @Test func filterAndResizeSamples() {
        let workspace = Workspace()
        workspace.choose(.unread)
        #expect(!workspace.inbox.threads.isEmpty)
        #expect(!workspace.inbox.threads.contains { !$0.unread })
        workspace.run(.next)
        let selected = workspace.inbox.selected
        workspace.run(.samples)
        #expect(workspace.inbox.selected == selected)
        workspace.choose(.inbox)
        #expect(workspace.inbox.threads.count == 10_000)
        workspace.select(9_999)
        #expect(workspace.inbox.selected?.id == 9_999)
        workspace.run(.samples)
        #expect(workspace.inbox.selectedIndex == 0)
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
        #expect(!workspace.reading)
        #expect(!workspace.enabled(.previous))
        #expect(!workspace.enabled(.next))
        #expect(!workspace.enabled(.open))
    }

    @Test func typingAndNavigatingAreSeparate() throws {
        let workspace = Workspace()
        let next = try event("j", code: 38)
        let enter = try event("\r", code: 36)
        let escape = try event("\u{1B}", code: 53)
        #expect(!workspace.handleKey(next, editing: true))
        #expect(!workspace.handleKey(enter, editing: true))
        #expect(workspace.handleKey(next, editing: false))
        #expect(workspace.handleKey(enter, editing: false))
        #expect(workspace.reading)
        let palette = try event("k", code: 40, flags: .command)
        #expect(workspace.handleKey(palette, editing: false))
        #expect(!workspace.handleKey(next, editing: true))
        #expect(workspace.handleKey(escape, editing: true))
        #expect(!workspace.palette)
        #expect(workspace.reading)
        #expect(workspace.handleKey(escape, editing: false))
        #expect(!workspace.reading)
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
