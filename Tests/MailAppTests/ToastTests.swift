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
        #expect(toasts.controls == ["Undo settle", "Undo send"])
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
        for title in ["Undo settle", "Undo send"] {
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
        let recall = try #require(toasts.frame(of: "Undo send"))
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
        for name in ["Undo settle", "Undo send"] {
            let resting = try #require(still.frame(of: name))
            let arriving = try #require(moving.frame(of: name))
            #expect(arriving == resting.offsetBy(dx: 0, dy: -4))
            #expect(moving.shape.contains(arriving))
        }
        let undo = try #require(still.frame(of: "Undo settle"))
        let recall = try #require(still.frame(of: "Undo send"))
        #expect(abs(undo.minX - still.shape.minX - 14) <= 1 && abs(still.shape.maxX - recall.maxX - 14) <= 1)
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
            return try ["Undo settle", "Undo send"].map { try #require(toasts.frame(of: $0)) } + [toasts.shape]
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
        #expect(toasts.controls.contains("Undo send"))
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
        let hits = (0..<5).map { _ in
            RunLoop.letSwiftUIApplyPendingState()
            return app.toastButton(at: .undo)
        }
        #expect(hits.last == .some(nil))
    }

    @Test(arguments: ["Undo settle", "Dismiss"])
    func clicksReachWhatIsUnderAFadingToast(title: String) throws {
        let workspace = Workspace()
        let below = ClickCounter()
        let toasts = ToastSurface(workspace, reduceMotion: false, above: below)
        defer { toasts.close() }
        toasts.receiveClicks()
        func clickLandedWhileFading() throws -> Bool {
            workspace.run(.settle)
            let settled = workspace.inbox.selected
            let control = try #require(toasts.frame(of: title))
            #expect(toasts.target(at: control) !== below)
            workspace.session.expireNotice(at: .distantFuture)
            for _ in 0..<3 {
                RunLoop.letSwiftUIApplyPendingState()
                toasts.layout()
            }
            let target = toasts.target(at: control)
            try #require(target === below, "\(String(describing: target)) would take the click")
            let clicks = below.clicks
            try toasts.click(control)
            #expect(below.clicks == clicks + 1)
            #expect(workspace.inbox.selected == settled && workspace.session.noticeExpired)
            return !toasts.shape.isEmpty
        }
        let landed = try (0..<5).contains { _ in try clickLandedWhileFading() }
        #expect(landed, "Every toast finished fading before its click")
    }

    @Test func fadingToastKeepsItsSurfaceButNoNativeControls() throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: false)
        defer { toasts.close() }
        func surfaceOutlivesControls() -> Bool {
            workspace.run(.settle)
            toasts.layout()
            #expect(toasts.nativeControls.count == 2)
            workspace.session.expireNotice(at: .distantFuture)
            for _ in 0..<3 {
                RunLoop.letSwiftUIApplyPendingState()
                toasts.layout()
            }
            #expect(toasts.nativeControls.isEmpty)
            #expect(toasts.controls.isEmpty)
            return !toasts.shape.isEmpty
        }
        #expect((0..<5).contains { _ in surfaceOutlivesControls() }, "Every toast vanished without fading")
        workspace.run(.settle)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        #expect(toasts.nativeControls.count == 2)
    }

    @Test func fadingLabelsKeepTheSizeOfTheirButtons() {
        let act = Workspace().clearNotice
        let content = NoticeContent(notice: MailNotice("Settled"), dismiss: act) {
            Button("Undo settle", action: act)
        }
        func size(_ toast: some View) -> CGSize {
            NSHostingView(rootView: toast.toastSurface(arrives: false)).fittingSize
        }
        #expect(size(content).width > 0)
        #expect(size(content.buttonStyle(InertButtonStyle())) == size(content))
    }

    @Test(arguments: MailBackdrop.allCases, PaletteVariant.all)
    func sendingLabelsStayReadableOverMail(backdrop: MailBackdrop, variant: PaletteVariant) throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: true, over: backdrop, variant: variant)
        defer { toasts.close() }
        _ = try #require(workspace.sendReply())
        let image = try toasts.image()
        let undo = try #require(toasts.drawnFrame(of: "Undo settle"))
        let recall = try #require(toasts.drawnFrame(of: "Undo send"))
        let provider = CGRect(x: undo.maxX + 28, y: undo.midY + 3, width: recall.minX - undo.maxX - 36, height: 14)
        for (label, area) in [("Undo settle", undo), ("Undo send", recall), ("Simulation", provider)] {
            #expect(image.textContrast(in: area) >= 4.5, "\(label) over \(backdrop), \(variant)")
        }
        _ = try #require(workspace.sendReply())
        let menu = CGRect(x: recall.minX, y: recall.minY, width: recall.width, height: recall.height)
        let several = try toasts.image()
        #expect(toasts.drawnFrame(of: "Undo send") == nil)
        #expect(several.textContrast(in: menu) >= 4.5, "Undo send menu over \(backdrop), \(variant)")
    }

    @Test(arguments: MailBackdrop.allCases, PaletteVariant.all)
    func fadingActionsKeepTheirColor(backdrop: MailBackdrop, variant: PaletteVariant) throws {
        let act = Workspace().clearNotice
        let content = NoticeContent(notice: MailNotice("Settled"), dismiss: act) {
            ToastAction(title: "Undo settle", action: act)
        }
        func image(_ toast: some View) throws -> SurfaceImage {
            let surface = OffscreenSurface(
                toast.toastSurface(arrives: false).over(backdrop, variant), size: CGSize(width: 300, height: 80),
                dark: variant.scheme == .dark)
            defer { surface.close() }
            return try surface.compositedImage()
        }
        let live = try image(content)
        let fading = try image(content.buttonStyle(InertButtonStyle()))
        let action = CGRect(x: 135, y: 26, width: 65, height: 28)
        #expect(live.textContrast(in: action) >= 4.5)
        #expect(fading.textContrast(in: action) == live.textContrast(in: action))
    }

    @Test func aNoticeDuringTheFadeOutlivesTheOldToast() async throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: false)
        defer { toasts.close() }
        func settles(at expected: CGRect) async throws -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while toasts.shape != expected, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            return toasts.shape == expected
        }
        workspace.run(.settle)
        let resting = ToastSurface(workspace, reduceMotion: true)
        defer { resting.close() }
        let expected = resting.shape
        #expect(try await settles(at: expected))
        workspace.session.expireNotice(at: .distantFuture)
        toasts.layout()
        #expect(toasts.shape == expected)
        workspace.run(.settle)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        try await Task.sleep(for: .milliseconds(300))
        #expect(toasts.nativeControls.count == 2)
        #expect(try await settles(at: expected))
        workspace.session.expireNotice(at: .distantFuture)
        #expect(try await settles(at: .zero))
        #expect(toasts.nativeControls.isEmpty)
    }

    @Test(arguments: [false, true])
    func anExpiredToastStaysGoneWhenMotionReturns(fadeInterrupted: Bool) throws {
        let workspace = Workspace()
        let toasts = ToastSurface(workspace, reduceMotion: !fadeInterrupted)
        defer { toasts.close() }
        workspace.run(.settle)
        #expect(!toasts.shape.isEmpty)
        workspace.session.expireNotice(at: .distantFuture)
        #expect(toasts.shape.isEmpty != fadeInterrupted)
        toasts.motion.reduced = true
        #expect(toasts.shape.isEmpty)
        toasts.motion.reduced = false
        for _ in 0..<5 {
            #expect(toasts.shape.isEmpty)
            RunLoop.letSwiftUIApplyPendingState()
        }
        workspace.run(.settle)
        #expect(toasts.controls == ["Undo settle", "Dismiss"])
        workspace.session.expireNotice(at: .distantFuture)
        #expect(!toasts.shape.isEmpty && toasts.nativeControls.isEmpty)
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

private final class ClickCounter: NSView {
    private(set) var clicks = 0

    override func mouseDown(with _: NSEvent) { clicks += 1 }
}

private struct Underlay: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context _: Context) { view.needsDisplay = true }
}

@MainActor
@Observable
private final class MotionSetting {
    var reduced: Bool

    init(reduced: Bool) { self.reduced = reduced }
}

private struct MotionChoice: ViewModifier {
    let setting: MotionSetting

    func body(content: Content) -> some View {
        content.environment(\._accessibilityReduceMotion, setting.reduced)
    }
}

@MainActor
private struct ToastSurface {
    private struct Control {
        let title: String
        let frame: CGRect
    }

    private static let backdropWithoutGreen = Color(cgColor: CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
    let motion: MotionSetting
    private let window: KeyTestWindow
    private let host: NSView

    init(_ workspace: Workspace, reduceMotion: Bool, above view: NSView = NSView()) {
        self.init(workspace, reduceMotion: reduceMotion, dark: false) { toasts in
            toasts.background { Underlay(view: view) }.background(Self.backdropWithoutGreen)
        }
    }

    init(_ workspace: Workspace, reduceMotion: Bool, over backdrop: MailBackdrop, variant: PaletteVariant) {
        self.init(workspace, reduceMotion: reduceMotion, dark: variant.scheme == .dark) { $0.over(backdrop, variant) }
    }

    private init(
        _ workspace: Workspace, reduceMotion: Bool, dark: Bool, @ViewBuilder on mail: (AnyView) -> some View
    ) {
        _ = NSApplication.shared
        motion = MotionSetting(reduced: reduceMotion)
        host = NSHostingView(
            rootView: mail(
                AnyView(
                    MailToasts(workspace: workspace)
                        .modifier(MotionChoice(setting: motion))
                        .environment(\.accessibilityEnabled, true)
                        .frame(width: 600, height: 300))))
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.scale = 2
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.colorSpace = .sRGB
        window.contentView = host
        layout()
    }

    func image() throws -> SurfaceImage {
        layout()
        return try SurfaceImage(compositing: host)
    }

    func drawnFrame(of title: String) -> CGRect? {
        frame(of: title).map { frame in
            let inWindow = window.convertFromScreen(frame)
            return CGRect(
                x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
        }
    }

    var controls: [String] { buttons.map(\.title) }

    var nativeControls: [NSControl] {
        func controls(in view: NSView) -> [NSControl] {
            [view as? NSControl].compactMap(\.self) + view.subviews.flatMap(controls)
        }
        return controls(in: host)
    }

    func frame(of title: String) -> CGRect? { buttons.first { $0.title == title }?.frame }

    var shape: CGRect {
        layout()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return .zero }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        func greenMaterial(across pixels: [(x: Int, y: Int)]) -> ClosedRange<Int>? {
            let green = pixels.map { bitmap.colorAt(x: $0.x, y: $0.y)?.greenComponent ?? 0 }
            guard let strongest = green.max(), strongest > 0.1 else { return nil }
            let covered = green.indices.filter { green[$0] > strongest / 2 }
            return covered.first.flatMap { first in covered.last.map { first...$0 } }
        }
        guard let rows = greenMaterial(across: (0..<bitmap.pixelsHigh).map { (bitmap.pixelsWide / 2, $0) }),
            let columns = greenMaterial(
                across: (0..<bitmap.pixelsWide).map { ($0, (rows.lowerBound + rows.upperBound) / 2) })
        else { return .zero }
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let drawn = CGRect(
            x: CGFloat(columns.lowerBound) / scale, y: CGFloat(bitmap.pixelsHigh - 1 - rows.upperBound) / scale,
            width: CGFloat(columns.count) / scale, height: CGFloat(rows.count) / scale)
        return window.convertToScreen(drawn)
    }

    func receiveClicks() {
        window.drawUnseen()
        window.activate()
    }

    func target(at control: CGRect) -> NSView? {
        layout()
        return host.hitTest(host.superview?.convert(center(of: control), from: nil) ?? .zero)
    }

    func click(_ control: CGRect) throws {
        layout()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: center(of: control), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.sendEvent(event)
        }
    }

    private func center(of control: CGRect) -> CGPoint {
        window.convertPoint(fromScreen: CGPoint(x: control.midX, y: control.midY))
    }

    private var buttons: [Control] {
        layout()
        return buttons(in: host)
    }

    func layout() {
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
