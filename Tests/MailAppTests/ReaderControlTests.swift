import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReaderControlTests {
    private nonisolated static let longName = "Northside Community Printmaking Workshop Newsletters and Events"
    private nonisolated static let longSubject =
        "A change to the entrance for this weekend’s open studio and a note about collecting prints"

    private let message = MailMessage(
        id: 1, sender: "Elena Rossi", address: "workshop@example.com", timestamp: "9:54 AM", body: .plain("Hello"))

    private func thread(_ subject: String = "Plans", latest: MailMessage? = nil) -> MailThread {
        MailThread(id: 42, subject: subject, preview: "Hello", unread: false, latest: latest ?? message)
    }

    private func workspace(_ thread: MailThread, category: String?) throws -> Workspace {
        let workspace = Workspace(threads: [thread])
        if let category {
            if !workspace.categoryNames.contains(category) {
                try workspace.saveCategory(category, appearance: CategoryAppearance(emoji: "🖼️", color: .teal))
            }
            workspace.categorize(thread: thread.id, as: category)
        }
        try #require(workspace.session.mail.focusRow(for: thread).category == category)
        return workspace
    }

    @Test(arguments: [324, 380, 680] as [CGFloat])
    func categoryHugsItsNameWithOneNearbyChevron(width: CGFloat) throws {
        let thread = thread()
        let app = ReaderSurface(thread, in: try workspace(thread, category: "Travel"), width: width)
        defer { app.close() }
        let category = try app.category
        #expect(category.frame.width < 90)
        #expect(abs(category.frame.maxX - (width - 28)) <= 0.5)
        #expect(category.frame.height >= 28)
        let ink = try app.inkRuns(in: category.frame)
        let chevron = try #require(ink.last)
        let name = try #require(ink.dropLast().last)
        #expect((2...8).contains(chevron.lowerBound - name.upperBound), "Ink \(ink)")
        #expect(chevron.upperBound - chevron.lowerBound <= 10)
        let target = category.frame.insetBy(dx: 1, dy: 1)
        for corner in [
            CGPoint(x: target.minX, y: target.minY), CGPoint(x: target.maxX, y: target.minY),
            CGPoint(x: target.minX, y: target.maxY), CGPoint(x: target.maxX, y: target.maxY),
        ] {
            #expect(app.opensCategory(at: corner), "No target at \(corner)")
        }
        #expect(category.frame.maxX - chevron.upperBound <= 2)
        let subject = CGRect(x: 44, y: 28, width: 20, height: 24)
        let letters = CGRect(x: name.upperBound - 14, y: 28, width: 14, height: 24)
        #expect(abs(try app.lowestInk(in: subject) - app.lowestInk(in: letters)) <= 0.5)
    }

    @Test(arguments: ["Travel", nil] as [String?])
    func aShortCategoryLeavesRoomForTheSubjectAtMinimumWidth(name: String?) throws {
        let thread = thread("Friday’s studio walkthrough")
        let app = ReaderSurface(thread, in: try workspace(thread, category: name), width: 380)
        defer { app.close() }
        let subject = try #require(app.element(thread.subject))
        let category = try app.category
        #expect(subject.frame.height < 30)
        #expect(subject.frame.maxX + 8 <= category.frame.minX)
    }

    @Test(arguments: [324, 380, 680] as [CGFloat], ["Travel", longName])
    func longSubjectsWrapBesideTheCategory(width: CGFloat, name: String) throws {
        let long = thread(Self.longSubject)
        let app = ReaderSurface(long, in: try workspace(long, category: name), width: width)
        defer { app.close() }
        let category = try app.category
        let subject = try #require(app.element(Self.longSubject))
        #expect(category.frame.width <= 132)
        #expect(abs(category.frame.maxX - (width - 28)) <= 0.5)
        #expect(subject.frame.minX >= 26 && subject.frame.maxX + 4 <= category.frame.minX)
        #expect(subject.frame.height > 30)
        #expect(category.frame.midY < subject.frame.minY + 22)
        #expect(try app.inkRuns(in: category.frame).last.map { category.frame.maxX - $0.upperBound <= 2 } == true)

        let short = thread("Plans")
        let single = ReaderSurface(short, in: try workspace(short, category: name), width: width)
        defer { single.close() }
        #expect(try single.category.frame.minY == category.frame.minY)
        #expect(try single.category.frame.width == category.frame.width)
    }

    @Test(arguments: ["Travel", longName, nil] as [String?])
    func replyingKeepsTheNameInPlaceAndHidesTheChevron(name: String?) throws {
        let thread = thread()
        let workspace = try workspace(thread, category: name)
        let app = ReaderSurface(thread, in: workspace, width: 380)
        defer { app.close() }
        let before = try app.category
        let ink = try app.inkRuns(in: before.frame)
        let image = try app.image()
        #expect(before.enabled)

        workspace.run(.reply)
        try #require(workspace.editor != nil)
        app.layout()
        let after = try app.category
        #expect(!after.enabled)
        #expect(after.frame == before.frame)
        #expect(after.value == before.value)
        #expect(after.help?.contains("Close the draft") == true)
        #expect(try app.inkRuns(in: after.frame) == ink.dropLast())
        let label = CGRect(
            x: before.frame.minX, y: before.frame.minY,
            width: try #require(ink.dropLast().last).upperBound - before.frame.minX, height: before.frame.height)
        let background = image.color(at: CGPoint(x: 4, y: 4))
        #expect(
            try app.image().strongestColor(in: label, on: background)
                == image.strongestColor(in: label, on: background))

        workspace.run(.fold)
        app.layout()
        #expect(try app.category.enabled)
        #expect(try app.inkRuns(in: before.frame) == ink)
    }

    @Test func categoryNamesItselfAndItsValue() throws {
        let thread = thread()
        let workspace = try workspace(thread, category: Self.longName)
        let app = ReaderSurface(thread, in: workspace, width: 380)
        defer { app.close() }
        #expect(try app.category.value == Self.longName)
        #expect(try app.category.help?.contains(Self.longName) == true)
        workspace.categorize(thread: thread.id, as: nil)
        app.layout()
        #expect(try app.category.value == "Uncategorized")
        #expect(try app.category.frame.height >= 28)
        #expect(try app.inkRuns(in: app.category.frame).count == 2)
    }

    @Test func choicesMarkAndAssignEveryCategory() throws {
        let thread = thread()
        let workspace = try workspace(thread, category: "Travel")
        var current: String? { workspace.session.mail.focusRow(for: thread).category }
        func withChoices<Result>(_ body: (HostedView) throws -> Result) rethrows -> Result {
            let surface = HostedView(
                VStack { ReaderCategoryChoices(workspace: workspace, thread: thread.id, current: current) },
                size: CGSize(width: 240, height: 320))
            defer { surface.close() }
            return try body(surface)
        }
        func choose(_ title: String) throws {
            try withChoices { surface in
                let choice = try #require(surface.elements.first { $0.label == title }, "Missing \(title)")
                #expect(choice.enabled)
                choice.press()
                surface.layout()
            }
        }
        func options() -> [String?] {
            withChoices { $0.elements.filter { $0.role == "AXRadioButton" && $0.label != nil }.map(\.label) }
        }
        func checked() -> [String?] {
            withChoices { $0.elements.filter { $0.role == "AXRadioButton" && $0.value == "1" }.map(\.label) }
        }

        #expect(options() == workspace.categoryNames + ["Uncategorized"])
        #expect(checked() == ["Travel"])
        try choose("Jobs")
        #expect(current == "Jobs")
        #expect(checked() == ["Jobs"])

        try choose("Edit Appearance…")
        #expect(workspace.session.categorySettings.editing == "Jobs")
        #expect(workspace.focusSheetOpen)
        workspace.focusSheetOpen = false

        try choose("Uncategorized")
        #expect(current == nil)
        #expect(checked() == ["Uncategorized"])
        #expect(withChoices { !$0.elements.contains { $0.label == "Edit Appearance…" } })
        try choose("New Category…")
        #expect(workspace.session.categorySettings.editing == nil)
        #expect(workspace.session.categorySettings.targetThread == thread.id)
    }

    @Test func historyControlsUseTheWholeRowAtMinimumWidth() throws {
        let thread = try #require(SampleMail.work().first)
        let app = ReaderSurface(thread, in: try workspace(thread, category: nil), width: 380)
        defer { app.close() }
        let count = thread.messages.count - 1
        let disclosure = try #require(app.element("\(count) earlier messages"))
        let expand = try #require(app.element("Expand all earlier messages"))
        #expect(disclosure.frame.height >= 28)
        #expect(expand.frame.height >= 28)
        #expect(disclosure.frame.maxX < expand.frame.minX)
    }

    @Test(arguments: [380, 680] as [CGFloat])
    func historyControlsLeaveRoomInsideTheirFocusRings(width: CGFloat) async throws {
        let thread = try #require(SampleMail.work().first)
        let app = ReaderSurface(thread, in: try workspace(thread, category: "Travel"), width: width)
        defer { app.close() }
        await app.activate()
        let count = thread.messages.count - 1
        let disclosure = try app.checkFocusRing(around: "\(count) earlier messages")
        let expand = try app.checkFocusRing(around: "Expand all earlier messages")
        #expect(disclosure.minX >= 0 && disclosure.maxX < expand.minX && expand.maxX <= width)
        try #require(app.element("Expand all earlier messages")).press()
        app.layout()
        _ = try app.checkFocusRing(around: "Collapse all earlier messages")
    }

    @Test(arguments: [324, 380, 680] as [CGFloat])
    func changingTheHistoryTitleKeepsItsPlace(width: CGFloat) async throws {
        let thread = try #require(SampleMail.work().first)
        let app = ReaderSurface(thread, in: try workspace(thread, category: "Travel"), width: width)
        defer { app.close() }
        await app.activate()
        let count = try #require(app.element("\(thread.messages.count - 1) earlier messages"))
        var titles: [ClosedRange<CGFloat>] = []
        var places: [HistoryPlace] = []
        for name in [Self.expandAll, Self.collapseAll, Self.expandAll] {
            let button = try #require(app.element(name), "\(name) is missing")
            #expect(button.role == NSAccessibility.Role.button.rawValue)
            #expect(app.texts(in: button.frame) == [name])
            #expect(count.frame.maxX < button.frame.minX)
            let ink = try app.inkRuns(in: button.frame)
            titles.append(try #require(ink.first).lowerBound...(try #require(ink.last)).upperBound)
            places.append(HistoryPlace(button: button.frame, ring: try app.checkFocusRing(around: name)))
            button.press()
            app.layout()
        }
        #expect(places.allSatisfy { $0 == places[0] }, "\(places)")
        #expect(titles[1].lowerBound < titles[0].lowerBound && titles[2] == titles[0], "\(titles)")
        #expect(titles.allSatisfy { abs($0.upperBound - (width - 28)) <= 1.5 }, "\(titles)")
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [324, 380, 680] as [CGFloat])
    func spaceChangesTheHistoryTitleWithoutMovingFocus(width: CGFloat) async throws {
        let thread = try #require(SampleMail.work().first)
        let app = ReaderSurface(
            thread, in: try workspace(thread, category: "Travel"), width: width, reduceMotion: true)
        defer { app.close() }
        await app.activate()
        let count = "\(thread.messages.count - 1) earlier messages"
        try await app.tab(to: count)
        try await app.type(" ", 49)
        #expect(app.element(count)?.focused == true && app.element(count)?.value == "Expanded")
        try await app.type("\t", 48)

        let area = try #require(app.element(Self.expandAll)).frame.insetBy(dx: -16, dy: 0)
        var frames: [CGRect] = []
        for name in [Self.expandAll, Self.collapseAll, Self.expandAll] {
            let ringBeforeAccessibilityRefresh = try await app.settledFocusRing(in: area)
            let button = try #require(app.element(name), "\(name) is missing")
            #expect(button.focused && app.element(count)?.focused == false, "\(name) lost focus")
            let ring = ringBeforeAccessibilityRefresh
            #expect(app.hugs(button.frame, ring), "\(name): ring \(ring) on \(button.frame)")
            frames.append(button.frame)
            try await app.type(" ", 49)
        }
        #expect(frames.allSatisfy { $0 == frames[0] }, "\(frames)")
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [["\t"], ["\t", "\t"], ["\t", "\t", "\u{19}"]], [false, true])
    func tabbingWhileEarlierMessagesArriveVisitsEveryControl(tabs: [String], reduceMotion: Bool) async throws {
        let thread = try #require(SampleMail.work().first)
        let app = ReaderSurface(
            thread, in: try workspace(thread, category: "Travel"), width: 380, reduceMotion: reduceMotion)
        defer { app.close() }
        await app.activate()
        let count = "\(thread.messages.count - 1) earlier messages"
        try await app.tab(to: count)
        try await app.type(" ", 49, turns: 1)
        #expect(app.element(count)?.focused == true && app.element(count)?.value == "Expanded")
        for tab in tabs { try await app.type(tab, 48, turns: 1) }
        let focused = try #require(app.focused?.label, "Nothing has focus")
        if tabs == ["\t", "\t"] {
            #expect(focused.hasPrefix(try #require(thread.messages.first).sender))
        } else {
            #expect(focused == Self.expandAll)
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theCountKeepsItsPlaceWhileItsSuggestionHides() async throws {
        try await Trial.run { trial in
            try await trial.enable()
            for _ in 0..<3 { await trial.provider.addReply() }
            await trial.refresh()
            let workspace = trial.workspace
            let thread = try #require(workspace.inbox.threads.first { $0.messages.count == 4 })
            let count = "3 earlier messages"
            let suggested = count + ", Delight suggestion available"

            let plain = ReaderSurface(thread, in: Workspace(threads: [thread]), width: 380)
            let bare = try #require(plain.element(count)).frame
            #expect(bare.maxX - (try #require(try plain.inkRuns(in: bare).last)).upperBound <= 7)
            plain.close()

            workspace.select(thread.id)
            let earlier = MailTarget(thread: thread.id, message: try #require(thread.messages.first).id)
            workspace.askJev(earlier)
            _ = try await trial.proposal(earlier)
            let app = ReaderSurface(thread, in: workspace, width: 380, reduceMotion: true)
            defer { app.close() }
            await app.activate()
            try await app.tab(to: suggested)
            let first = try #require(app.element(suggested)).frame
            let sparkle = CGRect(
                x: bare.maxX - 5, y: first.minY + 6, width: first.maxX - bare.maxX, height: first.height - 12)
            #expect(sparkle.width > 10)
            for (name, value) in [(suggested, "Collapsed"), (count, "Expanded"), (suggested, "Collapsed")] {
                let ring = try await app.settledFocusRing(in: first.insetBy(dx: -16, dy: 0))
                let button = try #require(app.element(name), "\(name) is missing")
                #expect(button.focused && button.value == value)
                #expect(button.frame == first)
                #expect(app.hugs(button.frame, ring), "\(name): ring \(ring) on \(button.frame)")
                #expect(try app.inkRuns(in: sparkle).isEmpty == (name == count))
                try await app.type(" ", 49)
            }
        }
    }

    @Test(.enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
    func theCountFitsASuggestionThatArrivesWhileFocused() async throws {
        try await Trial.run { trial in
            for _ in 0..<3 { await trial.provider.addReply() }
            await trial.refresh()
            try await trial.enable()
            let workspace = trial.workspace
            let thread = try #require(workspace.inbox.threads.first { $0.messages.count == 4 })
            workspace.select(thread.id)
            let earlier = MailTarget(thread: thread.id, message: try #require(thread.messages.first).id)
            let count = "3 earlier messages"
            let app = ReaderSurface(thread, in: workspace, width: 380, reduceMotion: true)
            defer { app.close() }
            await app.activate()
            try await app.tab(to: count)
            let bare = try #require(app.element(count)).frame
            let area = bare.insetBy(dx: -16, dy: 0)
            let original = try await app.settledFocusRing(in: area)
            #expect(app.hugs(bare, original))
            let sparkle = CGRect(x: bare.maxX - 18, y: bare.minY + 6, width: 13, height: bare.height - 12)
            #expect(try app.inkRuns(in: sparkle).isEmpty)

            workspace.askJev(earlier)
            _ = try await trial.proposal(earlier)
            let updated = try await app.settledFocusRing(in: area)
            let marked = try #require(app.element(count + ", Delight suggestion available"))
            #expect(marked.focused && marked.frame == bare)
            #expect(updated == original)
            #expect(try !app.inkRuns(in: sparkle).isEmpty)

            workspace.jev?.reset()
            let restored = try await app.settledFocusRing(in: area)
            #expect(app.element(count)?.focused == true)
            #expect(restored == original)
            #expect(try app.inkRuns(in: sparkle).isEmpty)
        }
    }

    private nonisolated static let expandAll = "Expand all earlier messages"
    private nonisolated static let collapseAll = "Collapse all earlier messages"

    private struct HistoryPlace: Equatable {
        let button: CGRect
        let ring: CGRect
    }

    @Test(arguments: [1, 2] as [CGFloat])
    func longSendersKeepTheAvatarAtTheTop(scale: CGFloat) throws {
        func avatarTop(_ sender: String) throws -> (top: CGFloat, height: CGFloat) {
            let message = MailMessage(
                id: 1, sender: sender, address: "workshop@example.com", timestamp: "9:54 AM", body: .plain("Hello"))
            let thread = thread(latest: message)
            let app = ReaderSurface(thread, in: try workspace(thread, category: "Travel"), width: 380, scale: scale)
            defer { app.close() }
            let name = try #require(app.element(sender))
            let image = try app.image()
            let background = image.color(at: CGPoint(x: 4, y: 4))
            let start = CGPoint(x: 45, y: name.frame.minY - 12)
            let top = try #require(
                stride(from: CGFloat.zero, to: 80, by: 0.5).first { offset in
                    image.color(at: CGPoint(x: start.x, y: start.y + offset)).differs(from: background, by: 4)
                })
            return (top - 12, name.frame.height)
        }
        let short = try avatarTop("Elena Rossi")
        let long = try avatarTop("Elena Rossi · Northside Community Printmaking Workshop")
        #expect(long.height > short.height * 1.9)
        #expect(abs(long.top - short.top) <= 0.5)
        #expect(abs(long.top) <= 2)
    }

    @Test func longAddressesStayClearOfTheImageShield() async throws {
        try await PrivateMail.run { mail in
            let address = "northside-community-printmaking-workshop-newsletters@mail.example.com"
            let raw = """
                From: Elena Rossi <\(address)>
                To: reader@example.org
                Subject: Prints
                Date: Mon, 28 Dec 2026 09:54:00 +0000
                Message-ID: <prints@example.com>
                Content-Type: text/html; charset=utf-8

                <p>Hello</p><img src="\(PictureMailbox.source("prints"))" alt="Print" width="40">
                """
            await mail.mailbox.replace([
                RemoteMessage(id: "prints", threadID: "prints", raw: Data(raw.utf8), unread: true)
            ])
            let workspace = try await mail.connect(await mail.center())
            await mail.refresh(workspace)
            let thread = try #require(workspace.receivedThreads.first { $0.subject == "Prints" })
            let title = try #require(await workspace.privacy.notice(for: thread.latest)?.title)
            let app = ReaderSurface(thread, in: workspace, width: 380)
            defer { app.close() }
            let deadline = ContinuousClock.now + .seconds(5)
            while app.element(title) == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
                RunLoop.letSwiftUIApplyPendingState()
                app.layout()
            }
            let shield = try #require(app.element(title)).frame
            let line = try #require(app.element(address)).frame
            #expect(shield.width >= 28 && shield.height >= 28)
            #expect(line.height > 20)
            #expect(line.maxX <= shield.minX, "Address \(line), shield \(shield)")
            #expect(shield.maxX <= 352.5)
            let symbol = try #require(try app.inkRuns(in: shield).last)
            #expect(shield.maxX - symbol.upperBound <= 2)
        }
    }
}

@MainActor
private struct ReaderElement {
    let role: String?
    let label: String?
    let value: String?
    let help: String?
    let enabled: Bool
    let focused: Bool
    let frame: CGRect
    let children: [Any]
    private let object: NSObject

    var texts: [String] { [label, value].compactMap(\.self) }

    func press() { _ = object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) }

    init?(_ object: Any?, in host: NSView) {
        guard let object = object as? NSObject, object.responds(to: NSSelectorFromString("accessibilityFrame")),
            let window = host.window
        else { return nil }
        func attribute(_ name: Selector) -> Any? {
            object.responds(to: name) ? object.perform(name)?.takeUnretainedValue() : nil
        }
        let screen = (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        let value = attribute(#selector(NSAccessibilityProtocol.accessibilityValue))
        role = attribute(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String
        label = attribute(#selector(NSAccessibilityProtocol.accessibilityLabel)) as? String
        self.value = value as? String ?? (value as? NSNumber)?.stringValue
        help = attribute(#selector(NSAccessibilityProtocol.accessibilityHelp)) as? String
        enabled = (object.value(forKey: "accessibilityEnabled") as? Bool) ?? true
        focused =
            object.responds(to: #selector(NSAccessibilityProtocol.isAccessibilityFocused))
            && object.value(forKey: "accessibilityFocused") as? Bool == true
        frame = host.convert(window.convertFromScreen(screen), from: nil)
        self.object = object
        children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
    }
}

@MainActor
private final class HostedView {
    let window: KeyTestWindow
    let host: NSView

    init(_ view: some View, size: CGSize, scale: CGFloat? = nil) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.environment(\.accessibilityEnabled, true))
        host.sizingOptions = []
        host.appearance = NSAppearance(named: .aqua)
        let window = KeyTestWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.scale = scale
        self.window = window
        window.isReleasedWhenClosed = false
        window.contentView = host
        self.host = host
        layout()
    }

    var elements: [ReaderElement] {
        func descendants(_ object: Any) -> [ReaderElement] {
            ReaderElement(object, in: host).map { [$0] + $0.children.flatMap(descendants) } ?? []
        }
        return descendants(host)
    }

    func element(at point: CGPoint) -> ReaderElement? {
        ReaderElement(
            host.accessibilityHitTest(window.convertPoint(toScreen: host.convert(point, to: nil))), in: host)
    }

    func layout() {
        RunLoop.letSwiftUIApplyPendingState()
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func type(_ key: String, _ code: UInt16, turns: Int) async throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            try window.sendReaderKey(
                #require(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: key == "\u{19}" ? .shift : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                        keyCode: code)))
        }
        for _ in 0..<turns {
            await Task.yield()
            layout()
        }
    }

    func close() {
        #expect(!window.isOnScreen)
        window.contentView = nil
        window.close()
    }
}

@MainActor
private struct ReaderSurface {
    private let surface: HostedView

    init(
        _ thread: MailThread, in workspace: Workspace, width: CGFloat, scale: CGFloat? = nil,
        reduceMotion: Bool = false
    ) {
        surface = HostedView(
            ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace)
                .environment(\._accessibilityReduceMotion, reduceMotion),
            size: CGSize(width: width, height: 500), scale: scale)
    }

    func layout() { surface.layout() }
    func close() { surface.close() }
    func activate() async {
        surface.window.activate()
        await Task.yield()
        layout()
    }
    func checkFocusRing(around name: String) throws -> CGRect {
        try surface.host.checkShapeOfFocusRing(around: try #require(element(name), "\(name) is missing").frame)
    }
    func tab(to name: String) async throws {
        try #require(surface.window.makeFirstResponder(surface.host))
        for _ in 0..<6 where element(name)?.focused != true { try await type("\t", 48) }
        try #require(element(name)?.focused == true, "Tab didn’t reach \(name)")
    }
    func type(_ key: String, _ code: UInt16, turns: Int = 2) async throws {
        try await surface.type(key, code, turns: turns)
    }
    func image() throws -> SurfaceImage { try SurfaceImage(surface.host) }

    func settledFocusRing(in area: CGRect) async throws -> ClosedRange<CGFloat> {
        let steady = 8
        let deadline = ContinuousClock.now + .seconds(5)
        var rings: [ClosedRange<CGFloat>] = []
        while rings.count < steady || Set(rings.suffix(steady)).count > 1 {
            try #require(
                rings.count < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline,
                "The focus ring kept moving: \(rings)")
            try await Task.sleep(for: .milliseconds(20))
            layout()
            let ink = try inkRuns(in: area)
            rings.append(try #require(ink.first).lowerBound...(try #require(ink.last)).upperBound)
        }
        return try #require(rings.last)
    }

    func hugs(_ control: CGRect, _ ring: ClosedRange<CGFloat>) -> Bool {
        [control.minX - ring.lowerBound, ring.upperBound - control.maxX].allSatisfy { (0.5...2).contains($0) }
    }

    func texts(in frame: CGRect) -> Set<String> {
        let target = frame.insetBy(dx: 1, dy: 1)
        let points = stride(from: target.minY, through: target.maxY, by: 2).flatMap { top in
            stride(from: target.minX, through: target.maxX, by: 2).map { CGPoint(x: $0, y: top) }
        }
        return Set(points.compactMap(surface.element(at:)).flatMap(\.texts))
    }

    var category: ReaderElement {
        get throws {
            let trailing = CGPoint(x: surface.host.bounds.width - 28 - 12, y: 42)
            let element = try #require(surface.element(at: trailing))
            try #require(element.role == NSAccessibility.Role.menuButton.rawValue)
            try #require(element.label == "Category")
            return element
        }
    }

    func opensCategory(at point: CGPoint) -> Bool { surface.element(at: point)?.label == "Category" }

    var focused: ReaderElement? { element(where: \.focused) }
    func element(_ text: String) -> ReaderElement? { element { $0.texts.contains(text) } }

    private func element(where matches: (ReaderElement) -> Bool) -> ReaderElement? {
        let bounds = surface.host.bounds
        return stride(from: 30, to: min(bounds.height, 300), by: 6).lazy
            .flatMap { top in stride(from: 32, to: bounds.width - 28, by: 8).lazy.map { CGPoint(x: $0, y: top) } }
            .compactMap { surface.element(at: $0) }
            .first(where: matches)
    }

    func lowestInk(in area: CGRect) throws -> CGFloat {
        let image = try image()
        let background = image.color(at: CGPoint(x: 4, y: 4))
        return try #require(
            stride(from: area.maxY - 0.5, through: area.minY, by: -0.5).first { top in
                let row = CGRect(x: area.minX, y: top, width: area.width, height: 0.5)
                return image.strongestColor(in: row, on: background).contrast(with: background) > 2
            })
    }

    func inkRuns(in frame: CGRect) throws -> [ClosedRange<CGFloat>] {
        let image = try image()
        let background = image.color(at: CGPoint(x: 4, y: 4))
        return stride(from: frame.minX, to: frame.maxX, by: 0.5)
            .filter { left in
                let column = CGRect(x: left, y: frame.minY, width: 0.5, height: frame.height)
                return image.strongestColor(in: column, on: background).differs(from: background, by: 24)
            }
            .reduce(into: []) { runs, left in
                if let last = runs.last, left - last.upperBound < 2 {
                    runs[runs.count - 1] = last.lowerBound...(left + 0.5)
                } else {
                    runs.append(left...(left + 0.5))
                }
            }
    }
}
