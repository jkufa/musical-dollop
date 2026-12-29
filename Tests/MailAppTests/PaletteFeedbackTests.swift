import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct PaletteFeedbackTests {
    @Test func undoHasOneNameInTheMenuPaletteAndToast() throws {
        let workspace = Workspace()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: Announcements())
        defer { toasts.close() }
        func expectUndo(_ name: String) {
            #expect(workspace.title(for: .undo) == name)
            #expect(workspace.paletteOptions.first { $0.id == .undo }?.title == name)
            #expect(toasts.buttons.contains { $0.name == name })
        }
        let source = workspace.inbox.selected
        workspace.run(.settle)
        expectUndo("Undo settle")
        workspace.showPalette(step: .move)
        workspace.run(.categorize("Travel"))
        expectUndo("Undo change")
        workspace.run(.undo)
        #expect(workspace.title(for: .undo) == "Undo settle")
        workspace.run(.file(.projects))
        expectUndo("Undo filing")
        workspace.run(.undo)
        workspace.run(.undo)
        #expect(workspace.inbox.selected == source)
        #expect(!workspace.enabled(.undo))
    }

    @Test func undoStaysSearchableByFiling() {
        let workspace = Workspace()
        workspace.run(.settle)
        workspace.showPalette()
        workspace.query = "filing"
        #expect(workspace.results == [.undo])
        workspace.query = "settle"
        #expect(workspace.results.first == .settle)
    }

    @Test(arguments: [String?.none, "Travel"], [false, true])
    func onlyTheCurrentCategoryIsCheckedWhileTheHighlightMoves(category: String?, dark: Bool) async throws {
        let workspace = Workspace()
        workspace.showPalette(step: .move)
        #expect(workspace.currentChoice == .categorize(nil))
        if let category {
            workspace.run(.categorize(category))
            #expect(workspace.currentChoice == nil)
            workspace.showPalette(step: .move)
        }
        let choice = MailCommand.categorize(category)
        #expect(workspace.currentChoice == choice)
        #expect(workspace.highlight == 0 && workspace.results.first != choice)
        let row = try #require(workspace.results.firstIndex(of: choice))
        let surface = OffscreenSurface(
            Palette(workspace: workspace).background(.background).transaction { $0.disablesAnimations = true },
            size: CGSize(width: 910, height: 550), dark: dark)
        defer { surface.close() }
        for highlight in [0, row] {
            workspace.highlight = highlight
            let image = try await surface.updatedImage()
            let checked = workspace.results.indices.prefix(8).filter { index in
                let top = 159 + CGFloat(index) * 38
                let background = image.color(at: CGPoint(x: 640, y: top + 18))
                let mark = image.strongestColor(
                    in: CGRect(x: 656, y: top + 8, width: 18, height: 20), on: background)
                return mark.contrast(with: background) >= 4.5
            }
            #expect(checked == [row])
        }
    }

    @Test func theCheckmarkIsSpokenApartFromSelection() {
        func row(current: Bool, selected: Bool) -> FeedbackSurface.Control? {
            let row = CommandRow(
                command: .categorize("Travel"), title: "Travel", selected: selected, current: current,
                appearance: CategoryAppearance.suggested, action: { () })
            let surface = FeedbackSurface(row, announcements: Announcements())
            defer { surface.close() }
            return surface.buttons.first
        }
        for selected in [false, true] {
            let current = row(current: true, selected: selected)
            #expect(current?.name == "Travel" && current?.value == "Current category")
            #expect(current?.selected == selected)
            let other = row(current: false, selected: selected)
            #expect(other?.name == "Travel" && other?.value != "Current category")
            #expect(other?.selected == selected)
        }
    }

    @Test func theCurrentCategoryBelongsToTheTargetedThread() throws {
        let workspace = Workspace()
        let target = try #require(workspace.inbox.selected?.id)
        workspace.showPalette(step: .move)
        workspace.run(.categorize("Travel"))
        workspace.showPalette(step: .move)
        workspace.select(4)
        #expect(workspace.inbox.selected?.id != target)
        #expect(workspace.currentChoice == .categorize("Travel"))
        #expect(workspace.results.isEmpty)
    }

    @Test func everyStepNamesItsField() throws {
        let workspace = Workspace()
        workspace.showPalette()
        let surface = FeedbackSurface(Palette(workspace: workspace), announcements: Announcements())
        defer { surface.close() }
        let steps: [(MailCommand?, String)] = [
            (nil, "Search commands"), (.move, "Filter categories"), (.jump, "Filter sections"),
            (.snooze, "Filter snooze times"), (.followUp, "Filter reminder times"), (nil, "Search commands"),
        ]
        let field = try #require(surface.paletteField)
        for (step, name) in steps {
            workspace.showPalette(step: step)
            surface.layout()
            #expect(surface.paletteField === field)
            #expect(field.accessibilityLabel() == name)
        }
    }

    @Test func highlightSpeechWaitsForMovementToSettle() async throws {
        let workspace = Workspace()
        workspace.showPalette(step: .move)
        workspace.run(.categorize("Travel"))
        workspace.showPalette(step: .move)
        let announcements = Announcements()
        let surface = FeedbackSurface(Palette(workspace: workspace), announcements: announcements)
        defer { surface.close() }
        let first = try #require(workspace.paletteOptions.first?.title)
        try await surface.settle()
        #expect(announcements.messages == [first])
        let travel = try #require(workspace.results.firstIndex(of: .categorize("Travel")))
        for _ in 0..<travel {
            workspace.moveHighlight(by: 1)
            surface.layout()
        }
        try await surface.settle()
        #expect(announcements.messages == [first, "Travel, current category"])
        for text in ["t", "tr", "tra"] {
            workspace.query = text
            surface.layout()
        }
        workspace.query = "travel"
        try await surface.settle()
        #expect(announcements.messages == [first, "Travel, current category"])
        workspace.query = "nothing here"
        try await surface.settle()
        #expect(announcements.messages.last == "No matches")
        workspace.showPalette()
        try await surface.settle()
        #expect(announcements.messages.last == "Commands. Jump to section")
        #expect(announcements.messages.count == 4)
    }

    @Test(arguments: [MailCommand?.none, .move, .jump])
    func paletteFitsTheSmallestWindow(step: MailCommand?) throws {
        let workspace = Workspace()
        workspace.showPalette(step: step)
        let surface = OffscreenSurface(
            Palette(workspace: workspace).background(.background).transaction { $0.disablesAnimations = true },
            size: CGSize(width: 910, height: 550), dark: false)
        defer { surface.close() }
        let image = try surface.image()
        let scrim = image.color(at: CGPoint(x: 10, y: 545))
        #expect(!image.color(at: CGPoint(x: 455, y: 545)).differs(from: scrim, by: 12))
        #expect(image.color(at: CGPoint(x: 455, y: 110)).differs(from: scrim, by: 12))
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay], [false, true])
    func messagesFitTheirRowWithoutScrolling(style: NSScroller.Style, dark: Bool) throws {
        let messages: [(step: MailCommand?, query: String)] = [(nil, "qq"), (.move, "qq"), (.suggestions, "")]
        for (step, query) in messages {
            let workspace = Workspace()
            workspace.showPalette(step: step)
            workspace.query = query
            try #require(workspace.step == step && workspace.paletteOptions.isEmpty)
            let surface = FeedbackSurface(
                Palette(workspace: workspace).background(.background).transaction { $0.disablesAnimations = true },
                announcements: Announcements(), dark: dark)
            defer { surface.close() }
            #expect(surface.overflow(withScrollBars: style) == .zero, "step: \(String(describing: step))")
            let (row, text) = try surface.paletteMessage()
            #expect(abs(row.height - 50) <= 1)
            #expect(abs(text.midX - row.midX) <= 1.5)
            #expect(abs(text.midY - row.midY) <= 2.5)
            #expect(text.minY - row.minY >= 14 && row.maxY - text.maxY >= 14)
        }
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay], [false, true])
    func theWaitForSuggestionsFitsWithoutScrolling(style: NSScroller.Style, dark: Bool) async throws {
        try await FeedbackAccount.run { workspace in
            try await #require(workspace.jevSettings).enable(key: UUID().uuidString)
            let thread = try #require(workspace.inbox.selected)
            workspace.askJev(MailTarget(thread: thread.id, message: thread.latest.id))
            workspace.run(.suggestions)
            try #require(workspace.awaitingSuggestion)
            let surface = FeedbackSurface(
                Palette(workspace: workspace).background(.background).transaction { $0.disablesAnimations = true },
                announcements: Announcements(), dark: dark)
            defer { surface.close() }
            #expect(surface.overflow(withScrollBars: style) == .zero)
            #expect(surface.accessibleText.contains("Asking Delight…"))
            #expect(surface.accessibleText.contains("Esc closes this menu. The request continues."))
        }
    }

    @Test func aLongMessageGrowsItsRow() {
        func height(_ text: String, waiting: Bool = false) -> CGFloat {
            NSHostingView(rootView: PaletteMessage(text: text, waiting: waiting).frame(width: 470)).fittingSize.height
        }
        #expect(height("", waiting: true) == 50)
        let line = height("No matching commands") - 32
        #expect(height("No matching commands") == 50)
        #expect(height("No matching commands\nTry another word\nor press Escape") >= 32 + 3 * (line - 4))
        #expect(height(String(repeating: "No matching commands ", count: 12)) > 32 + 3 * (line - 4))
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay])
    func clearingAFilterWithNoMatchesRestoresTheListFromTheTop(style: NSScroller.Style) throws {
        let workspace = Workspace()
        workspace.showPalette()
        let surface = FeedbackSurface(Palette(workspace: workspace), announcements: Announcements())
        defer { surface.close() }
        let field = try #require(surface.paletteField)
        let window = try #require(field.window)
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor())
        let overflow = surface.overflow(withScrollBars: style)
        #expect(overflow.height > 0 && overflow.width == 0)
        let initialList = try #require(surface.scrollViews.first)
        initialList.contentView.scroll(to: CGPoint(x: 0, y: overflow.height))
        initialList.reflectScrolledClipView(initialList.contentView)
        try #require(initialList.contentView.bounds.minY > 0)
        workspace.query = "qq"
        #expect(surface.overflow(withScrollBars: style) == .zero)
        #expect(window.firstResponder === editor)
        workspace.query = ""
        #expect(surface.overflow(withScrollBars: style) == overflow)
        let list = try #require(surface.scrollViews.first)
        #expect(list.frame.height == 316 && list.contentView.bounds.minY == 0)
        #expect(surface.paletteField === field)
        #expect(window.firstResponder === editor && field.currentEditor() === editor)
    }

    @Test func resultsAreAnnouncedOnceAndNeverReplayed() {
        let workspace = Workspace()
        let announcements = Announcements()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        workspace.run(.settle)
        toasts.layout()
        #expect(announcements.messages == ["Settled"])
        workspace.run(.space(.personal))
        toasts.layout()
        workspace.run(.space(.work))
        toasts.layout()
        #expect(announcements.messages == ["Settled"])
        toasts.close()
        let reopened = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { reopened.close() }
        #expect(reopened.buttons.contains { $0.name == "Undo settle" })
        #expect(announcements.messages == ["Settled"])
        workspace.run(.settle)
        reopened.layout()
        #expect(announcements.messages == ["Settled", "Settled"])
    }

    @Test func aCountdownIsAnnouncedAtItsStartOnly() async throws {
        let workspace = Workspace()
        let announcements = Announcements()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { toasts.close() }
        workspace.run(.reply)
        workspace.editor?.draft.body = "Tomorrow works."
        workspace.undoDelay = 20
        workspace.send()
        toasts.layout()
        let start = "Queued and settled · Simulation. Sending in 20 seconds."
        #expect(announcements.messages == [start])
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(100))
            toasts.layout()
        }
        workspace.run(.space(.personal))
        toasts.layout()
        workspace.run(.space(.work))
        toasts.layout()
        let notice = try #require(workspace.session.notice)
        workspace.session.notice = MailNotice(notice.text, delivery: notice.delivery)
        toasts.layout()
        #expect(announcements.messages == [start])
        workspace.process(now: try #require(workspace.session.outbox.first).due)
        toasts.layout()
        #expect(announcements.messages == [start, "Sent · Simulation"])
    }

    @Test func aRepeatedFilingAttemptReportsItsOwnFailure() {
        let workspace = Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: SampleMail.work()),
                personal: AccountMail(space: .personal, threads: []), file: nil, database: nil))
        workspace.storageWarning = nil
        let announcements = Announcements()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { toasts.close() }
        let selected = workspace.inbox.selected
        for _ in 0..<2 {
            workspace.run(.settle)
            toasts.layout()
            #expect(workspace.inbox.selected == selected)
        }
        #expect(announcements.messages == Array(repeating: "Error: Couldn’t save this change. Try again.", count: 2))
        #expect(announcements.urgent == [true, true])
    }

    @Test func persistentErrorsAreUrgentAndSpokenOnce() {
        let workspace = Workspace()
        let announcements = Announcements()
        workspace.storageWarning = "Couldn’t open saved mail."
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        #expect(announcements.messages == ["Error: Couldn’t open saved mail."])
        for _ in 0..<3 {
            workspace.session.notice = MailNotice("Can’t check delivery. Check the Outbox.", isError: true)
            toasts.layout()
        }
        toasts.close()
        let reopened = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { reopened.close() }
        #expect(
            announcements.messages
                == ["Error: Couldn’t open saved mail.", "Error: Can’t check delivery. Check the Outbox."])
        #expect(announcements.urgent == [true, true])
        workspace.storageWarning = nil
        reopened.layout()
        workspace.storageWarning = "Couldn’t open saved mail."
        reopened.layout()
        #expect(announcements.messages.count == 3)
    }

    @Test func anErrorFromAnotherSpaceIsHeardWhenItFirstAppears() {
        let workspace = Workspace()
        let announcements = Announcements()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { toasts.close() }
        workspace.personal.notice = MailNotice("Couldn’t send a message.", isError: true)
        toasts.layout()
        #expect(announcements.messages.isEmpty)
        for space in [MailSpace.personal, .work, .personal] {
            workspace.run(.space(space))
            toasts.layout()
        }
        #expect(announcements.messages == ["Error: Couldn’t send a message."])
    }

    @Test func aPersistentDeliveryCheckFailureIsNotRepeatedOnReturn() {
        let workspace = Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: SampleMail.work()),
                personal: AccountMail(space: .personal, threads: SampleMail.inbox(count: 1)), file: nil, database: nil))
        let announcements = Announcements()
        let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        let error = "Error: Can’t check delivery. Check the Outbox."
        func spoken() -> Int { announcements.messages.filter { $0 == error }.count }
        func check() {
            workspace.process(now: .now)
            toasts.layout()
        }
        for _ in 0..<3 { check() }
        #expect(spoken() == 1)
        for _ in 0..<3 {
            for space in [MailSpace.personal, .work] {
                workspace.run(.space(space))
                toasts.layout()
                for _ in 0..<2 { check() }
            }
        }
        #expect(spoken() == 2)
        toasts.close()
        workspace.process(now: .now)
        let reopened = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
        defer { reopened.close() }
        #expect(spoken() == 2)
        workspace.clearNotice()
        reopened.layout()
        workspace.process(now: .now)
        reopened.layout()
        #expect(spoken() == 3)
    }

    @Test(arguments: [false, true])
    func everyDeliveryAttemptAnnouncesItsFailure(showsSending: Bool) async throws {
        try await FeedbackAccount.run { workspace in
            let connection = try #require(workspace.connection)
            connection.sendingEnabled = true
            let announcements = Announcements()
            let toasts = FeedbackSurface(MailToasts(workspace: workspace), announcements: announcements)
            defer { toasts.close() }
            workspace.run(.reply)
            workspace.editor?.draft.body = "Thanks"
            workspace.send()
            toasts.layout()
            try #require(announcements.messages.count == 1)
            let queued = try #require(workspace.session.outbox.first)
            workspace.checkConnection(now: queued.due)
            await connection.deliveryTask?.value
            toasts.layout()
            let error = "Message declined. Check the Outbox."
            #expect(announcements.messages.dropFirst() == ["Error: " + error])
            for attempt in 2...3 {
                let failed = try #require(workspace.session.outbox.first)
                try #require(failed.state == .failed)
                workspace.retry(failed)
                try #require(workspace.session.submitting == failed.id)
                if showsSending { toasts.layout() }
                await connection.deliveryTask?.value
                for _ in 0..<3 { toasts.layout() }
                #expect(announcements.messages.dropFirst() == Array(repeating: "Error: " + error, count: attempt)[...])
            }
            for _ in 0..<3 {
                workspace.session.notice = MailNotice(error, isError: true)
                toasts.layout()
            }
            #expect(announcements.messages.count == 4)
            #expect(announcements.urgent == [false, true, true, true])
        }
    }

    @Test func aSuggestionSelectedAgainAfterClearingTheFilterIsSpokenAgain() async throws {
        try await FeedbackAccount.run { workspace in
            try await #require(workspace.jevSettings).enable(key: UUID().uuidString)
            let thread = try #require(workspace.inbox.selected)
            let target = MailTarget(thread: thread.id, message: thread.latest.id)
            workspace.askJev(target)
            for _ in 0..<300 where workspace.jevState(for: target) != .unchanged {
                try await Task.sleep(for: .milliseconds(10))
            }
            workspace.run(.suggestions)
            try #require(workspace.step == .suggestions && workspace.highlight == -1)
            let announcements = Announcements()
            let surface = FeedbackSurface(Palette(workspace: workspace), announcements: announcements)
            defer { surface.close() }
            let intro = "Delight has no suggestions for this email."
            try await surface.settle()
            #expect(announcements.messages == [intro])
            workspace.query = "ask"
            try await surface.settle()
            #expect(announcements.messages == [intro, "Ask Delight Again"])
            workspace.query = ""
            try await surface.settle()
            #expect(workspace.highlight == -1)
            #expect(announcements.messages == [intro, "Ask Delight Again"])
            workspace.moveHighlight(by: 1)
            try await surface.settle()
            #expect(announcements.messages == [intro, "Ask Delight Again", "Ask Delight Again"])
            let guidance = "Select an action with ↑ or ↓, then press Return."
            #expect(surface.accessibleText.contains(guidance))
            workspace.query = "qq"
            try await surface.settle()
            let empty = "No matches. Clear the filter to see all actions."
            #expect(announcements.messages.last == empty)
            #expect(surface.accessibleText.contains(empty))
            #expect(!surface.accessibleText.contains(guidance))
            workspace.query = ""
            try await surface.settle()
            #expect(surface.accessibleText.contains(guidance))
            #expect(workspace.highlight == -1)
        }
    }
}

private actor FeedbackServices: AccountSecrets, JevSecrets, MailProviderClient, FocusClassifier {
    func load(_: MailProvider) -> AccountLogin? { nil }
    func store(_: AccountLogin) throws { try Task.checkCancellation() }
    func forget(_: MailProvider) throws { try Task.checkCancellation() }
    func load(_: String) -> String? { nil }
    func store(_: String, for _: String) throws { try Task.checkCancellation() }
    func forget(_: String) throws { try Task.checkCancellation() }

    func inbox(limit _: Int) -> [RemoteMessage] {
        let raw = "From: them@example.org\nTo: reader@example.com\nSubject: Plans\n\nLunch tomorrow?"
        return [RemoteMessage(id: "1", threadID: "plans", raw: Data(raw.utf8), unread: true)]
    }

    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
    func classify(_: FocusRequest) -> FocusPrediction { FocusPrediction(category: nil, importance: 1) }
}

@MainActor
private enum FeedbackAccount {
    static func run(_ operation: (Workspace) async throws -> Void) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let root = URL.currentDirectory().appending(path: ".local/tests/" + domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let services = FeedbackServices()
        let center = AccountCenter(
            vault: services, defaults: defaults, root: root, jevVault: services, classifier: services)
        try await center.install(
            .apple(address: "reader@example.com", password: UUID().uuidString), connect: true, client: services)
        try await operation(#require(center.current))
        try #require(center.current != nil)
    }
}

@MainActor
private final class Announcements {
    private(set) var messages: [String] = []
    private(set) var urgent: [Bool] = []

    var announcer: Announcer {
        Announcer { message, urgent in
            self.messages.append(message)
            self.urgent.append(urgent)
        }
    }
}

@MainActor
private struct FeedbackSurface {
    struct Control {
        let role: String?
        let name: String
        let value: String?
        let selected: Bool
    }

    private let window: NSWindow
    private let host: NSView

    init(_ content: some View, announcements: Announcements, dark: Bool = false) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 910, height: 550)
        host = NSHostingView(
            rootView:
                content
                .environment(\.announcer, announcements.announcer)
                .environment(\._accessibilityReduceMotion, true)
                .environment(\.accessibilityEnabled, true)
                .frame(width: frame.width, height: frame.height))
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        layout()
    }

    var scrollViews: [NSScrollView] {
        func find(in view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find)
        }
        return find(in: host)
    }

    func overflow(withScrollBars style: NSScroller.Style) -> CGSize {
        layout()
        for scroll in scrollViews { scroll.scrollerStyle = style }
        layout()
        return scrollViews.reduce(into: .zero) { overflow, scroll in
            let (content, visible) = (scroll.documentView?.frame.size ?? .zero, scroll.contentView.bounds.size)
            overflow.width = max(overflow.width, content.width - visible.width)
            overflow.height = max(overflow.height, content.height - visible.height)
        }
    }

    func paletteMessage() throws -> (row: CGRect, text: CGRect) {
        layout()
        let image = try SurfaceImage(host)
        let (left, top, width) = (CGFloat(220), CGFloat(153), CGFloat(470))
        let background = image.color(at: CGPoint(x: left + 20, y: top + 4))
        let bottom = try #require(
            stride(from: top + 4, to: host.bounds.maxY, by: 1).first { edge in
                image.color(at: CGPoint(x: left + 20, y: edge)).differs(from: background, by: 12)
            })
        let row = CGRect(x: left, y: top, width: width, height: (bottom - top).rounded())
        func hasText(_ area: CGRect) -> Bool {
            image.strongestColor(in: area, on: background).contrast(with: background) >= 3
        }
        let inside = row.insetBy(dx: 2, dy: 2)
        let rows = stride(from: inside.minY, to: inside.maxY, by: 1).filter { line in
            hasText(CGRect(x: inside.minX, y: line, width: inside.width, height: 1))
        }
        let columns = stride(from: inside.minX, to: inside.maxX, by: 1).filter { column in
            hasText(CGRect(x: column, y: inside.minY, width: 1, height: inside.height))
        }
        let (first, last) = (try #require(rows.first), try #require(rows.last))
        let (leading, trailing) = (try #require(columns.first), try #require(columns.last))
        return (row, CGRect(x: leading, y: first, width: trailing + 1 - leading, height: last + 1 - first))
    }

    var paletteField: PaletteField? {
        func find(in view: NSView) -> PaletteField? {
            view as? PaletteField ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return find(in: host)
    }

    var buttons: [Control] {
        layout()
        return controls(in: host).filter { $0.role == NSAccessibility.Role.button.rawValue }
    }

    var accessibleText: String {
        layout()
        return controls(in: host).flatMap { [$0.name, $0.value ?? ""] }.joined(separator: " ")
    }

    func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func settle() async throws {
        layout()
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(100))
            layout()
        }
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private func controls(in element: Any) -> [Control] {
        guard let element = element as? NSObject else { return [] }
        func attribute(_ name: Selector) -> Any? {
            element.responds(to: name) ? element.perform(name)?.takeUnretainedValue() : nil
        }
        let role = attribute(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String
        let name = [
            #selector(NSAccessibilityProtocol.accessibilityLabel),
            #selector(NSAccessibilityProtocol.accessibilityTitle),
        ]
        .lazy.compactMap { attribute($0) as? String }.first { !$0.isEmpty }
        let value = attribute(#selector(NSAccessibilityProtocol.accessibilityValue)) as? String
        let selected =
            element.responds(to: #selector(NSAccessibilityProtocol.isAccessibilitySelected))
            && element.value(forKey: "accessibilitySelected") as? Bool == true
        let children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
        let own = [Control(role: role, name: name ?? "", value: value, selected: selected)]
        return own + children.flatMap(controls)
    }
}
