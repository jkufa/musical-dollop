import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct CompactButtonTests {
    nonisolated private static let reviews = ["Approve", "Dismiss"].flatMap { action in
        ["Categorize this conversation as Shopping", "Remove this message from Focus"].map { "\(action). \($0)" }
    }
    private let target = MailTheme(density: .comfortable).toolTarget

    @Test(arguments: [324, 680] as [CGFloat], reviews)
    func theWholeTargetReviewsASuggestion(width: CGFloat, name: String) throws {
        var decisions: [String] = []
        let suggestion = MailSuggestion(category: "Shopping", removeFromFocus: true)
        let sheet = card(
            .suggested(UUID(), suggestion), width: width,
            review: { field, approve in decisions.append("\(field) \(approve)") })
        defer { sheet.close() }
        let field = name.hasSuffix("Focus") ? "focus" : "category"
        try expectFullTarget(name, in: sheet) {
            defer { decisions = [] }
            #expect(decisions.allSatisfy { $0 == "\(field) \(name.hasPrefix("Approve"))" })
            return decisions.count
        }
    }

    @Test(
        arguments: [
            (.unchanged, "Ask Again"), (.failed("You’re offline. Try again when you’re connected."), "Try Again"),
        ] as [(JevState, String)])
    func theWholeTargetAsksAgain(state: JevState, title: String) throws {
        var requests = 0
        let sheet = card(state, width: 260, ask: { requests += 1 })
        defer { sheet.close() }
        try expectFullTarget(title, in: sheet) {
            defer { requests = 0 }
            return requests
        }
    }

    @Test func theWholeTargetOpensFocusSetup() async throws {
        try await RuleTrial.run { trial in
            let sheet = offer(trial)
            defer { sheet.close() }
            try expectFullTarget("Choose what matters to you", in: sheet) {
                defer { trial.center.closeFocusSetup() }
                return trial.center.presented ? 1 : 0
            }
            #expect(trial.workspace.offersFocusSetup)
        }
    }

    @Test(arguments: Press.allCases)
    func theWholeTargetPutsFocusSetupOff(press: Press) async throws {
        try await RuleTrial.run { trial in
            let sheet = offer(trial)
            defer { sheet.close() }
            try expect(press, on: "Not Now", in: sheet) { trial.workspace.offersFocusSetup ? 0 : 1 }
        }
    }

    @Test func theFocusRingLeavesRoomAroundBorderlessText() throws {
        let sheet = card(.unchanged, width: 324)
        defer { sheet.close() }
        let label = Text("Ask Again").font(MailTheme(density: .comfortable).metadataFont)
        let text = NSHostingView(rootView: label).fittingSize
        let button = sheet.frame(of: try #require(sheet.button("Ask Again")))
        #expect(button.width >= text.width + 8 && button.height >= text.height + 8, "\(button) around \(text)")
    }

    enum Press: CaseIterable {
        case top, middle, bottom, releasedOutside, above, below

        var acts: Bool { [.top, .middle, .bottom].contains(self) }

        func points(in frame: NSRect) -> (down: NSPoint, release: NSPoint) {
            let height =
                switch self {
                case .top: frame.minY + 1
                case .middle, .releasedOutside: frame.midY
                case .bottom: frame.maxY - 1
                case .above: frame.minY - 3
                case .below: frame.maxY + 3
                }
            let down = NSPoint(x: frame.midX, y: height)
            return (down, self == .releasedOutside ? NSPoint(x: down.x, y: frame.maxY + 60) : down)
        }
    }

    private func expectFullTarget(_ name: String, in sheet: RuleSheetWindow, actions: () -> Int) throws {
        for press in Press.allCases { try expect(press, on: name, in: sheet, actions: actions) }
    }

    private func expect(_ press: Press, on name: String, in sheet: RuleSheetWindow, actions: () -> Int) throws {
        let button = try #require(sheet.button(name), "No “\(name)” in \(sheet.summary)")
        let frame = sheet.frame(of: button)
        #expect(frame.height >= target && frame.width >= target, "\(name): \(frame)")
        #expect(sheet.host.bounds.contains(frame), "\(name): \(frame)")
        let (down, release) = press.points(in: frame)
        let resting = try sheet.pixels(in: frame)
        let pressed = try sheet.press(at: down, releasingAt: release, drawing: frame)
        #expect(actions() == (press.acts ? 1 : 0), "\(press) on \(name) in \(frame)")
        let startsInside = frame.contains(down)
        #expect((pressed != resting) == startsInside, "\(press) feedback on \(name) in \(frame)")
    }

    private func offer(_ trial: RuleTrial) -> RuleSheetWindow {
        ready(RuleSheetWindow(FocusSetupOffer(workspace: trial.workspace).frame(width: 285)))
    }

    private func card(
        _ state: JevState, width: CGFloat, ask: @escaping () -> Void = { Issue.record("Unexpected request") },
        review: @escaping (JevField, Bool) -> Void = { _, _ in Issue.record("Unexpected review") }
    ) -> RuleSheetWindow {
        let actions = JevMessageActions(state: state, ask: ask, review: { _, field, approve in review(field, approve) })
        return ready(
            RuleSheetWindow(
                JevSuggestionView(actions: actions, appearance: CategoryAppearance.suggested(for:)).frame(width: width))
        )
    }

    private func ready(_ sheet: RuleSheetWindow) -> RuleSheetWindow {
        sheet.window.drawUnseen()
        sheet.window.activate()
        return sheet
    }
}

extension RuleSheetWindow {
    fileprivate func pixels(in frame: NSRect) throws -> Data {
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: frame))
        host.cacheDisplay(in: frame, to: image)
        return try #require(image.tiffRepresentation)
    }

    fileprivate func press(at point: NSPoint, releasingAt end: NSPoint, drawing frame: NSRect) throws -> Data {
        var pressed: Data?
        window.whileTracking = {
            settle()
            pressed = try? pixels(in: frame)
        }
        window.releaseForTracking = try mouse(.leftMouseUp, at: end)
        NSApp.sendEvent(try mouse(.leftMouseDown, at: point))
        if window.releaseForTracking != nil {
            settle()
            pressed = try pixels(in: frame)
            if end != point { NSApp.sendEvent(try mouse(.leftMouseDragged, at: end)) }
            NSApp.sendEvent(try mouse(.leftMouseUp, at: end))
        }
        window.releaseForTracking = nil
        window.whileTracking = nil
        settle()
        return try #require(pressed)
    }

    private func settle() {
        for _ in 0..<5 {
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
        }
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
}
