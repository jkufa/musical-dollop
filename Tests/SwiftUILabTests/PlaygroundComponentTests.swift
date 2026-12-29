import AppKit
import MailApp
import MailCore
import SwiftUI
import Testing

@testable import SwiftUILab

enum PlaygroundChange: CaseIterable {
    case mail, focus, unread, command, filtering, section, category, toast

    @MainActor var page: PlaygroundPage {
        switch self {
        case .mail, .focus, .unread: .inbox
        case .command, .filtering, .section: .navigation
        case .category, .toast: .feedback
        }
    }

    var specimenIndex: Int {
        switch self {
        case .mail, .focus, .unread, .command, .filtering, .category: 0
        case .section: 1
        case .toast: 3
        }
    }

    @MainActor func apply(to state: inout PlaygroundState) {
        switch self {
        case .mail: state.moveMail(by: 1)
        case .focus: state.listFocused = false
        case .unread: state.unread[includes: state.mail] = true
        case .command: state.moveCommand(by: 1)
        case .filtering: state.filtering = true
        case .section: state.moveSection(by: 1)
        case .category: state.category.color = .pink
        case .toast: state.toasts.remove(.error)
        }
    }
}

@MainActor
@Suite(.serialized)
struct PlaygroundComponentTests {
    @Test func selectionStopsAtBothEnds() {
        var state = PlaygroundState()
        state.moveMail(by: -1)
        state.moveCommand(by: -9)
        state.moveSection(by: -1)
        #expect(state.mail == DesignMail.allCases.first)
        #expect(state.command == DesignCommand.allCases.first)
        #expect(state.section == DesignSection.allCases.first)
        for _ in 0..<9 {
            state.moveMail(by: 1)
            state.moveCommand(by: 1)
            state.moveSection(by: 1)
        }
        #expect(state.mail == DesignMail.allCases.last)
        #expect(state.command == DesignCommand.allCases.last)
        #expect(state.section == DesignSection.allCases.last)
    }

    @Test func movingFocusChangesOnlyTheSelectedRowsRole() {
        var state = PlaygroundState(mail: .replies)
        #expect(DesignMail.allCases.map(state.selection(of:)) == [.ordinary, .emphasized, .ordinary, .ordinary])
        state.listFocused = false
        #expect(DesignMail.allCases.map(state.selection(of:)) == [.ordinary, .unemphasized, .ordinary, .ordinary])
    }

    @Test func unreadFollowsTheSelectedConversation() {
        var state = PlaygroundState(mail: .conversation, unread: [.replies])
        state.unread[includes: state.mail].toggle()
        #expect(state.unread == [.conversation, .replies])
        state.moveMail(by: 1)
        state.unread[includes: state.mail].toggle()
        #expect(state.unread == [.conversation])
    }

    @Test func repliesPreviewAnEarlierMessageAndCountTheNewerOnes() throws {
        let thread = DesignMail.replies.thread(unread: true)
        let row = try #require(DesignMail.replies.focus(in: thread))
        #expect(row.newerCount == 2)
        #expect(row.message.id == thread.messages.dropLast(row.newerCount).last?.id)
        #expect(row.message.id != thread.latest.id)
    }

    @Test func dismissedToastsComeBackIndependently() {
        var state = PlaygroundState()
        PlaygroundToast.allCases.forEach { state.toasts.remove($0) }
        #expect(state.toasts.isEmpty)
        state.toasts[includes: .error] = true
        #expect(state.toasts == [.error])
    }

    @Test func everyExampleCommandHasATitle() {
        #expect(DesignCommand.allCases.allSatisfy { !$0.title.isEmpty })
    }

    @Test(arguments: PlaygroundChange.allCases)
    func changingStateRedrawsBothPanesAtTheSameHeight(change: PlaygroundChange) async throws {
        let window = PlaygroundWindow(PlaygroundState(page: change.page))
        defer { window.close() }
        try await window.settle()
        let pair = change.specimenIndex * 2
        let before = try window.panes.dropFirst(pair).prefix(2).map(window.pixels)
        try #require(before.count == 2)
        change.apply(to: &window.model.state)
        try await window.settle()
        let heights = window.panes.map(\.frame.height)
        let after = try window.panes.dropFirst(pair).prefix(2).map(window.pixels)
        try #require(after.count == before.count)
        try #require(heights.count.isMultiple(of: 2))
        for index in stride(from: 0, to: heights.count, by: 2) {
            #expect(heights[index] > 0 && heights[index] == heights[index + 1])
        }
        #expect(before[0] != after[0], "Light preview")
        #expect(before[1] != after[1], "Dark preview")
    }

    @Test(arguments: [0, 1])
    func clickingARowInEitherPaneLetsArrowKeysMoveTheSelection(pane: Int) async throws {
        let window = PlaygroundWindow(PlaygroundState(page: .inbox))
        defer { window.close() }
        window.showTransparentlyOffscreen()
        try await window.settle()
        let list = try #require(window.panes.dropFirst(pane).first)
        let row = list.bounds.height / CGFloat(DesignMail.allCases.count)
        try window.click(CGPoint(x: list.bounds.midX, y: row * 1.5), in: list)
        try await window.settle()
        #expect(window.model.state.mail == .replies)
        try window.press(.downArrow, code: 125)
        #expect(window.model.state.mail == .categorized)
        for _ in 0..<5 { try window.press(.upArrow, code: 126) }
        #expect(window.model.state.mail == .conversation)
    }

    @Test func tabStopsOnceAtEachList() async throws {
        let initial = PlaygroundState(page: .navigation)
        let window = PlaygroundWindow(initial)
        defer { window.close() }
        window.showTransparentlyOffscreen()
        try await window.settle()
        let seedField = try window.hexField
        try #require(window.window.makeFirstResponder(seedField))
        try #require(seedField.currentEditor() != nil)
        for _ in 0..<24 where window.model.state.section == initial.section {
            try window.press(.tab, code: 48)
            try await window.settle()
            let responder = window.window.firstResponder
            if !(responder is NSControl || responder is NSText) { try window.press(.downArrow, code: 125) }
        }
        #expect(window.model.state.page == .navigation)
        #expect(window.model.state.command == initial.command.moved(by: 1))
        #expect(window.model.state.section == initial.section.moved(by: 1))
    }
}

@MainActor
@Observable
final class PlaygroundModel {
    var state: PlaygroundState

    init(state: PlaygroundState) {
        self.state = state
    }
}

struct PlaygroundRoot: View {
    @Bindable var model: PlaygroundModel
    let height: CGFloat

    var body: some View {
        DesignPlayground(state: $model.state) { Issue.record("Unexpected dismissal") }
            .frame(width: 978, height: height)
            .environment(\._accessibilityReduceMotion, true)
            .transaction { $0.disablesAnimations = true }
    }
}

@MainActor
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PlaygroundWindow {
    let model: PlaygroundModel
    let window: NSWindow
    let host: NSHostingView<PlaygroundRoot>

    init(_ state: PlaygroundState, height: CGFloat = 1600) {
        _ = NSApplication.shared
        model = PlaygroundModel(state: state)
        host = NSHostingView(rootView: PlaygroundRoot(model: model, height: height))
        window = KeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 978, height: height), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
    }

    func showTransparentlyOffscreen() {
        window.alphaValue = 0
        window.setFrameOrigin(CGPoint(x: -4000, y: -4000))
        window.orderBack(nil)
    }

    var panes: [NSView] { host.appearancePanes }

    var paneFrames: [CGRect] { panes.map(host.frame(of:)) }

    func close() {
        window.contentView = nil
        window.close()
    }

    func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func settle() async throws {
        for _ in 0..<6 {
            layout()
            for _ in 0..<4 {
                try Task.checkCancellation()
                processPendingWindowEvents()
                await Task.yield()
            }
        }
    }

    private func processPendingWindowEvents() {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.01
        var remaining: TimeInterval = 0.01
        while remaining > 0 {
            if CFRunLoopRunInMode(.defaultMode, remaining, false) == .finished { return }
            remaining = deadline - ProcessInfo.processInfo.systemUptime
        }
    }

    func pixels(of view: NSView) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }

    func click(_ point: CGPoint, in view: NSView) throws {
        let flipped = view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: view.convert(flipped, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
    }

    func press(_ key: KeyEquivalent, code: UInt16) throws {
        let characters = String(key.character)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        window.sendEvent(event)
        host.layoutSubtreeIfNeeded()
    }
}
