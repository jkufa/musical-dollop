import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct ToastTests {
    @Test func repeatedFilingRestartsTheTimeoutAndKeepsKeyboardUndo() throws {
        let workspace = Workspace()
        workspace.run(.settle)
        let first = try #require(workspace.session.notice?.expiresAt)
        let secondThread = workspace.inbox.selected
        workspace.run(.settle)
        let second = try #require(workspace.session.notice?.expiresAt)
        #expect(second > first)
        workspace.run(.next)
        workspace.process(now: first)
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        workspace.process(now: second)
        #expect(workspace.session.visibleNotice == nil)
        workspace.run(.undo)
        #expect(workspace.inbox.selected == secondThread)
    }

    @Test func countdownHasItsOwnLifetimeAndOnlyOneConfirmation() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.undoDelay = 30
        workspace.send()
        let pending: Delivery = try #require(workspace.session.outbox.first)
        workspace.select(4)
        workspace.run(.next)
        workspace.run(.space(.personal))
        #expect(workspace.session.notice == nil)
        #expect(!workspace.enabled(.undo))
        workspace.run(.space(.work))
        workspace.process(now: pending.due.addingTimeInterval(-1))
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.session.showingCountdown)
        #expect(workspace.session.notice?.undoFiling == true)
        #expect(workspace.enabled(.undoSend))
        workspace.process(now: pending.due)
        workspace.run(.previous)
        #expect(!workspace.session.showingCountdown)
        #expect(workspace.session.visibleNotice?.text == "Sent · Simulation")
        #expect(workspace.session.visibleNotice?.undoFiling == true)
        workspace.process(now: pending.due.addingTimeInterval(5))
        #expect(workspace.session.visibleNotice == nil)
        #expect(!workspace.enabled(.undoSend))
    }

    @Test func undoSettleAfterNavigationLeavesDeliveryQueued() throws {
        let workspace = Workspace()
        let source = workspace.inbox.selected
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.send()
        let pending = try #require(workspace.session.outbox.first)
        workspace.select(4)
        #expect(workspace.session.showingCountdown)
        #expect(workspace.session.notice?.undoFiling == true)
        workspace.run(.undo)
        #expect(workspace.inbox.selected == source)
        #expect(workspace.session.notice == nil)
        #expect(workspace.session.undoableSends == [pending])
        workspace.run(.undoSend)
        #expect(workspace.editor?.draft.body == "Tomorrow works.")
    }

    @Test func expiredScheduleToastLeavesTheOutboxIntact() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Hello."
        workspace.run(.schedule)
        workspace.run(.later)
        let notice = try #require(workspace.session.visibleNotice)
        let item = try #require(workspace.session.outbox.first)
        #expect(notice.delivery == item.id)
        workspace.run(.space(.personal))
        workspace.process(now: try #require(notice.expiresAt))
        workspace.run(.space(.work))
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.session.outbox == [item])
        workspace.recall(item)
        #expect(workspace.editor?.draft.body == "Hello.")
    }

    @Test func failuresStayUntilDismissedAndLeaveTheDraftIntact() {
        let workspace = Workspace()
        workspace.run(.reply)
        workspace.editor?.draft.body = "Hello."
        workspace.run(.failure)
        workspace.process(now: .distantFuture)
        #expect(workspace.session.visibleNotice?.isError == true)
        workspace.clearNotice()
        #expect(workspace.session.visibleNotice == nil)
        #expect(workspace.editor?.draft.body == "Hello.")
    }

    @Test func oneToastFollowsADeliveryFromCountdownToSent() throws {
        let workspace = Workspace()
        let item = try #require(workspace.sendReply())
        let session = workspace.session
        #expect(session.toastPhases == [.countdown])
        session.submitting = item.id
        #expect(session.toastPhases == [.sending])
        #expect(session.undoableSends.isEmpty)
        #expect(try session.recallableDelivery(for: #require(session.notice)) == nil)
        #expect(!workspace.enabled(.undoSend))
        session.expireNotice(at: .distantFuture)
        workspace.run(.next)
        #expect(session.toastPhases == [.sending])
        #expect(session.notice?.undoFiling == true)
        #expect(!session.noticeExpired)
        session.submitting = nil
        workspace.process(now: item.due)
        #expect(session.toastPhases == [.notice("Sent · Simulation")])
        #expect(session.notice?.undoFiling == true)
    }

    @Test func undoingTheSettleWhileSendingLeavesTheDeliveryAlone() throws {
        let workspace = Workspace()
        let source = workspace.inbox.selected
        let item = try #require(workspace.sendReply())
        workspace.session.submitting = item.id
        workspace.run(.undo)
        #expect(workspace.inbox.selected == source)
        #expect(workspace.session.notice == nil)
        #expect(workspace.session.toastPhases == [.sending])
        #expect(workspace.session.outbox == [item])
    }

    @Test func otherPendingMessagesStayRecallableWhileOneIsSending() throws {
        let workspace = Workspace()
        let first = try #require(workspace.sendReply())
        let second = try #require(workspace.sendReply())
        workspace.run(.settle)
        let session = workspace.session
        #expect(session.toastPhases == [.countdown, .notice("Settled")])
        session.submitting = first.id
        #expect(session.toastPhases == [.countdown, .sending, .notice("Settled")])
        #expect(session.undoableSends == [second])
        workspace.run(.recall(first.id))
        #expect(session.outbox == [first, second])
        session.expireNotice(at: .distantFuture)
        #expect(session.toastPhases == [.countdown, .sending])
        #expect(session.noticeExpired)
    }

    @Test func onlyATimeoutExpiresANotice() throws {
        let workspace = Workspace()
        let session = workspace.session
        workspace.run(.settle)
        workspace.clearNotice()
        #expect(!session.noticeExpired)
        workspace.run(.undo)
        #expect(!session.noticeExpired)
        workspace.run(.settle)
        let deadline = try #require(session.notice?.expiresAt)
        workspace.process(now: deadline.addingTimeInterval(-1))
        #expect(!session.noticeExpired)
        workspace.process(now: deadline)
        #expect(session.notice == nil && session.noticeExpired)
        session.notice = MailNotice("Couldn’t save this change. Try again.", isError: true)
        workspace.process(now: .distantFuture)
        #expect(session.notice != nil && !session.noticeExpired)
    }

    @Test(arguments: [false, true])
    func controlsMatchTheToastOnItsFirstFrame(reduceMotion: Bool) throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: reduceMotion)
        defer { toasts.close() }
        #expect(toasts.controls.isEmpty)
        workspace.run(.settle)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        workspace.session.expireNotice(at: .distantFuture)
        #expect(toasts.controls.isEmpty)
        workspace.run(.settle)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        workspace.clearNotice()
        #expect(toasts.controls.isEmpty)
        let item = try #require(workspace.sendReply())
        #expect(toasts.controls == ["Undo settle", "Undo Send"])
        workspace.session.submitting = item.id
        #expect(toasts.controls == ["Undo settle"])
        workspace.session.submitting = nil
        workspace.process(now: item.due)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        workspace.run(.space(.personal))
        #expect(toasts.controls.isEmpty)
        workspace.run(.space(.work))
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
    }

    @Test func noticeAndCountdownActionsHaveFullHeightTargets() throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: true)
        defer { toasts.close() }
        let size = MailTheme(density: .comfortable).toolTarget
        workspace.run(.settle)
        for title in ["Undo settle", "Dismiss"] {
            let target = try #require(toasts.frame(of: title))
            #expect(target.height >= size && target.width >= size)
        }
        _ = try #require(workspace.sendReply())
        for title in ["Undo settle", "Undo Send"] {
            let target = try #require(toasts.frame(of: title))
            #expect(target.height >= size && target.width >= size)
        }
    }

    @Test(arguments: [1, 10])
    func undoSettleNeverTakesThePlaceOfUndoSend(delay: Int) throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: false)
        defer { toasts.close() }
        workspace.undoDelay = delay
        let item = try #require(workspace.sendReply())
        let recall = try #require(toasts.frame(of: "Undo Send"))
        func undoStaysClear() throws -> Bool {
            let undo = try #require(toasts.frame(of: "Undo settle"))
            return !undo.isEmpty && undo.maxX < recall.minX
        }
        #expect(try undoStaysClear())
        workspace.session.submitting = item.id
        #expect(try undoStaysClear())
        workspace.session.submitting = nil
        workspace.process(now: item.due)
        #expect(workspace.session.toastPhases == [.notice("Sent · Simulation")])
        #expect(try undoStaysClear())
        workspace.session.notice = .sent(undoFiling: true)
        #expect(try undoStaysClear())
    }

    @Test func bothCountdownActionsArriveWithTheToast() throws {
        let workspace = Workspace()
        let still = ToastSurface(workspace, reduceMotion: true)
        let moving = ToastSurface(workspace, reduceMotion: false)
        defer { [still, moving].forEach { $0.close() } }
        let item = try #require(workspace.sendReply())
        for name in ["Undo settle", "Undo Send"] {
            let resting = try #require(still.frame(of: name))
            let arriving = try #require(moving.frame(of: name))
            #expect(arriving == resting.offsetBy(dx: 0, dy: -4))
            #expect(moving.shape.contains(arriving))
        }
        workspace.session.submitting = item.id
        #expect(moving.controls == ["Undo settle"])
        #expect(try moving.shape.contains(#require(moving.frame(of: "Undo settle"))))
    }

    @Test(arguments: [false, true])
    func onlyTheShapeEasesWhenACountdownEnds(submits: Bool) async throws {
        let workspace = Workspace()
        let item = try #require(workspace.sendReply())
        let still = ToastSurface(workspace, reduceMotion: true)
        let moving = ToastSurface(workspace, reduceMotion: false)
        defer { [still, moving].forEach { $0.close() } }
        let countdown = moving.shape.width
        #expect(countdown > 0 && still.shape.width == countdown)
        if submits { workspace.session.submitting = item.id } else { workspace.process(now: item.due) }
        #expect(still.shape.width < countdown)
        #expect(moving.shape.width > still.shape.width)
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            #expect(moving.controls == still.controls)
            let undo = try #require(moving.frame(of: "Undo settle"))
            #expect(try undo == #require(still.frame(of: "Undo settle")))
            #expect(moving.shape.width >= still.shape.width && moving.shape.contains(undo))
            try await Task.sleep(for: .milliseconds(10))
        } while moving.shape != still.shape && ContinuousClock.now < deadline
        #expect(moving.shape == still.shape)
        workspace.session.outbox.removeAll()
        workspace.session.notice = .sent(undoFiling: true)
        #expect(moving.shape == still.shape)
    }

    @Test func undoControlsStayPutAsTheCountdownLosesADigit() throws {
        let workspace = Workspace()
        _ = try #require(workspace.sendReply())
        let toasts = ToastSurface(workspace, reduceMotion: false)
        defer { toasts.close() }
        func frames(secondsLeft: Double) throws -> [CGRect] {
            workspace.session.outbox[0].due = .now + secondsLeft - 0.5
            return try ["Undo settle", "Undo Send"].map { try #require(toasts.frame(of: $0)) } + [toasts.shape]
        }
        let initial = try frames(secondsLeft: 30)
        for seconds in [10.0, 9, 1, 0] {
            #expect(try frames(secondsLeft: seconds) == initial, "\(seconds) seconds left")
        }
    }

    @Test func otherChangesResizeAtOnce() throws {
        let workspace = Workspace()
        let session = workspace.session
        let still = ToastSurface(workspace, reduceMotion: true)
        let moving = ToastSurface(workspace, reduceMotion: false)
        defer { [still, moving].forEach { $0.close() } }
        func resizesAtOnce(_ change: () -> Void) -> Bool {
            let previous = still.shape.width
            change()
            return still.shape.width != previous && moving.shape.width == still.shape.width
        }
        func error(_ text: String) -> MailNotice { MailNotice(text, isError: true) }
        #expect(resizesAtOnce { workspace.run(.settle) })
        #expect(resizesAtOnce { session.notice = MailNotice("Snoozed until tomorrow") })
        #expect(resizesAtOnce { workspace.clearNotice() })
        let item = try #require(workspace.sendReply())
        #expect(moving.shape.width == still.shape.width)
        #expect(resizesAtOnce { session.outbox[0].due += 100 })
        #expect(resizesAtOnce { session.notice = nil })
        #expect(resizesAtOnce { workspace.run(.space(.personal)) })
        #expect(resizesAtOnce { workspace.run(.space(.work)) })
        #expect(
            resizesAtOnce {
                session.outbox.removeAll { $0.id == item.id }
                session.notice = error("Couldn’t send.")
            })
        #expect(resizesAtOnce { session.notice = error("Couldn’t send a message. Check the Outbox.") })
    }

    @Test(arguments: [false, true])
    func switchingSpacesPreservesTheCurrentUndoPosition(reduceMotion: Bool) throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: reduceMotion)
        defer { toasts.close() }
        func undoPosition() throws -> CGFloat { try #require(toasts.frame(of: "Undo settle")).minX }
        func returnToWork() {
            workspace.run(.space(.personal))
            #expect(toasts.controls.isEmpty)
            workspace.run(.space(.work))
        }

        workspace.run(.settle)
        let ordinary = try undoPosition()
        workspace.clearNotice()
        #expect(toasts.controls.isEmpty)
        let item = try #require(workspace.sendReply())
        #expect(toasts.controls.contains("Undo Send"))
        workspace.process(now: item.due)
        let sent = try undoPosition()
        #expect(sent < ordinary)
        returnToWork()
        #expect(try undoPosition() == sent)
        workspace.run(.settle)
        #expect(try undoPosition() == ordinary)
        returnToWork()
        #expect(try undoPosition() == ordinary)
    }

    @Test(arguments: [false, true])
    func expiringToastLetsClicksThrough(reduceMotion: Bool) throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        let source = app.workspace.inbox.selected
        #expect(app.toastButton(at: .undo) == nil)
        app.workspace.run(.settle)
        try #require(app.toastButton(at: .undo)).performClick(nil)
        #expect(app.workspace.inbox.selected == source)
        #expect(app.toastButton(at: .undo) == nil)
        app.workspace.run(.settle)
        #expect(app.toastButton(at: .undo) != nil)
        app.workspace.session.expireNotice(at: .distantFuture)
        let hits = (0..<5).map { _ in app.toastButton(at: .undo) }
        #expect(hits.last == .some(nil))
    }

    @Test(arguments: [false, true])
    func controlsHeldPastExpiryDoNothing(reduceMotion: Bool) throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        let session = app.workspace.session
        app.workspace.run(.settle)
        let settled = app.workspace.inbox.selected
        let undo = try #require(app.toastButton(at: .undo))
        let dismiss = try #require(app.toastButton(at: .dismiss))
        session.expireNotice(at: .distantFuture)
        app.host.layoutSubtreeIfNeeded()
        for button in [undo, dismiss] { button.performClick(nil) }
        #expect(app.workspace.inbox.selected == settled)
        #expect(session.noticeExpired)
    }

    @Test func actionsFromAReplacedNoticeLeaveNewerMailAlone() throws {
        let workspace = Workspace()
        workspace.run(.settle)
        let first = try #require(workspace.session.notice)
        workspace.run(.settle)
        let second = try #require(workspace.session.notice)
        let selected = workspace.inbox.selected
        workspace.act(on: first) { workspace.run(.undo) }
        workspace.act(on: first, workspace.clearNotice)
        #expect(workspace.inbox.selected == selected)
        #expect(workspace.session.notice?.id == second.id)
        workspace.run(.space(.personal))
        workspace.act(on: second) { Issue.record("Acted on another Space’s notice") }
        workspace.run(.space(.work))
        workspace.act(on: second) { workspace.run(.undo) }
        #expect(workspace.inbox.selected != selected)
        #expect(workspace.session.notice == nil)
    }

    @Test(arguments: [false, true])
    func heldControlsStayWithTheOriginalFiling(reduceMotion: Bool) throws {
        let app = TestWindow(reduceMotion: reduceMotion)
        defer { app.close() }
        app.workspace.run(.settle)
        let previous = app.workspace.inbox.selected
        let undo = try #require(app.toastButton(at: .undo))
        let dismiss = try #require(app.toastButton(at: .dismiss))
        app.workspace.run(.settle)
        let latest = try #require(app.workspace.session.notice)
        let selected = app.workspace.inbox.selected
        app.host.layoutSubtreeIfNeeded()
        for button in [undo, dismiss] { button.performClick(nil) }
        #expect(app.workspace.inbox.selected == selected)
        #expect(app.workspace.session.notice?.id == latest.id)
        try #require(app.toastButton(at: .undo)).performClick(nil)
        #expect(app.workspace.inbox.selected == previous)
    }
}

private enum ToastControl: CGFloat {
    case undo = 630
    case dismiss = 690
}

@MainActor
extension TestWindow {
    fileprivate func toastButton(at control: ToastControl) -> NSButton? {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        let height = MailTheme(density: .comfortable).toastBottomInset + 18
        return host.hitTest(CGPoint(x: control.rawValue, y: height)) as? NSButton
    }
}

@MainActor
extension Workspace {
    fileprivate func sendReply() -> Delivery? {
        run(.reply)
        editor?.draft.body = "Tomorrow works."
        let known = Set(session.outbox.map(\.id))
        send()
        return session.outbox.first { !known.contains($0.id) }
    }
}

@MainActor
extension SpaceSession {
    fileprivate var toastPhases: [Toast.Phase] { toastsFromBottom.map(\.phase) }
}

@MainActor
private struct ToastSurface {
    private struct Control {
        let title: String
        let frame: CGRect
    }

    private let window: NSWindow
    private let host: NSView

    init(_ workspace: Workspace, reduceMotion: Bool) {
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: MailToasts(workspace: workspace)
                .environment(\._accessibilityReduceMotion, reduceMotion)
                .environment(\.accessibilityEnabled, true)
                .frame(width: 600, height: 300))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        layout()
    }

    var controls: [String] { buttons.map(\.title) }

    func frame(of title: String) -> CGRect? { buttons.first { $0.title == title }?.frame }

    var shape: CGRect {
        layout()
        func frames(in view: NSView) -> [CGRect] {
            view.subviews.flatMap { [$0.convert($0.bounds, to: nil)] + frames(in: $0) }
        }
        let largest = frames(in: host).filter { $0.width < host.bounds.width }.max { $0.width < $1.width }
        return window.convertToScreen(largest ?? .zero)
    }

    private var buttons: [Control] {
        layout()
        return buttons(in: host)
    }

    private func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    private func buttons(in element: Any) -> [Control] {
        guard let element = element as? NSObject else { return [] }
        func attribute(_ name: Selector) -> Any? {
            element.responds(to: name) ? element.perform(name)?.takeUnretainedValue() : nil
        }
        let role = attribute(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String
        let title = [
            #selector(NSAccessibilityProtocol.accessibilityLabel),
            #selector(NSAccessibilityProtocol.accessibilityTitle),
        ]
        .lazy.compactMap { attribute($0) as? String }.first { !$0.isEmpty }
        let children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
        let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        let own =
            role == NSAccessibility.Role.button.rawValue ? [Control(title: title ?? "Untitled", frame: frame)] : []
        return own + children.flatMap(buttons)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
