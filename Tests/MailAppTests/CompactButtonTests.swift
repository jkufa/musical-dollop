import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct CompactButtonTests {
    private let target = MailTheme(density: .comfortable).toolTarget

    @Test(arguments: [324, 680] as [CGFloat])
    func theWholeTargetReviewsASuggestionOnce(width: CGFloat) async throws {
        var decisions: [String] = []
        let suggestion = MailSuggestion(category: "Shopping", removeFromFocus: true)
        let sheet = card(
            .suggested(UUID(), suggestion), width: width,
            review: { field, approve in decisions.append("\(field) \(approve)") })
        defer { sheet.close() }
        for (title, field) in [
            ("Categorize this conversation as Shopping", "category"), ("Remove this message from Focus", "focus"),
        ] {
            for (action, approve) in [("Approve", true), ("Dismiss", false)] {
                try await expectFullTarget("\(action). \(title)", in: sheet) {
                    defer { decisions = [] }
                    return decisions == ["\(field) \(approve)"]
                }
            }
        }
        #expect(sheet.bezelHeights.count == 2 && sheet.bezelHeights.allSatisfy { $0 <= 20 })
    }

    @Test(
        arguments: [
            (.unchanged, "Ask Again"), (.failed("You’re offline. Try again when you’re connected."), "Try Again"),
        ] as [(JevState, String)])
    func theWholeTargetAsksAgain(state: JevState, title: String) async throws {
        var requests = 0
        let sheet = card(state, width: 260, ask: { requests += 1 })
        defer { sheet.close() }
        try await expectFullTarget(title, in: sheet) {
            defer { requests = 0 }
            return requests == 1
        }
    }

    @Test func theWholeTargetAnswersTheSetupOffer() async throws {
        try await RuleTrial.run { trial in
            let sheet = RuleSheetWindow(FocusSetupOffer(workspace: trial.workspace).frame(width: 285))
            defer { sheet.close() }
            try await expectFullTarget("Choose what matters to you", in: sheet) {
                defer { trial.center.closeFocusSetup() }
                return trial.center.presented
            }
            #expect(trial.workspace.offersFocusSetup)
            try await expectFullTarget("Not Now", in: sheet) { !trial.workspace.offersFocusSetup }
            #expect(sheet.bezelHeights.count == 1 && sheet.bezelHeights.allSatisfy { $0 <= 24 })
        }
    }

    @Test func theFocusRingLeavesRoomAroundBorderlessText() throws {
        let suggestion = MailSuggestion(category: nil, removeFromFocus: true)
        let sheet = card(.suggested(UUID(), suggestion), width: 324)
        defer { sheet.close() }
        let label = Text("Dismiss").font(MailTheme(density: .comfortable).metadataFont)
        let text = NSHostingView(rootView: label).fittingSize
        let ringed = try #require(sheet.nativeButtons.first { !$0.isBordered }).frame
        #expect(ringed.width >= text.width + 8 && ringed.height >= text.height + 4, "\(ringed) around \(text)")
        #expect(ringed.height < target)
    }

    private func expectFullTarget(_ name: String, in sheet: RuleSheetWindow, acted: () -> Bool) async throws {
        let button = try #require(sheet.button(name), "No “\(name)” in \(sheet.summary)")
        let frame = sheet.frame(of: button)
        #expect(frame.height >= target && frame.width >= target, "\(name): \(frame)")
        #expect(sheet.host.bounds.contains(frame), "\(name): \(frame)")
        for height in [frame.minY + 1, frame.midY, frame.maxY - 1] {
            try await sheet.click(at: NSPoint(x: frame.midX, y: height))
            #expect(acted(), "\(name) at \(height) in \(frame)")
        }
    }

    private func card(
        _ state: JevState, width: CGFloat, ask: @escaping () -> Void = { Issue.record("Unexpected request") },
        review: @escaping (JevField, Bool) -> Void = { _, _ in Issue.record("Unexpected review") }
    ) -> RuleSheetWindow {
        let actions = JevMessageActions(state: state, ask: ask, review: { _, field, approve in review(field, approve) })
        return RuleSheetWindow(
            JevSuggestionView(actions: actions, appearance: CategoryAppearance.suggested(for:)).frame(width: width))
    }
}

extension RuleSheetWindow {
    fileprivate var nativeButtons: [NSButton] {
        func buttons(in view: NSView) -> [NSButton] {
            [view as? NSButton].compactMap(\.self) + view.subviews.flatMap(buttons)
        }
        return buttons(in: host)
    }

    fileprivate var bezelHeights: [CGFloat] {
        nativeButtons.filter(\.isBordered).map { $0.alignmentRect(forFrame: $0.frame).height }
    }

    fileprivate func click(at point: NSPoint) async throws {
        let events = try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: host.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        }
        let pressed = try #require(host.hitTest(host.convert(point, to: host.superview)))
        window.releaseForTracking = events[1]
        pressed.mouseDown(with: events[0])
        if let releaseLeftByGesture = window.releaseForTracking { pressed.mouseUp(with: releaseLeftByGesture) }
        window.releaseForTracking = nil
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(5))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
        }
    }
}
