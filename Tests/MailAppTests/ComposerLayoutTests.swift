import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

private let longSender = "avery.studio+printmaking.workshops.and.open.studios@northside-community.example"
private let longAlias = "exhibitions.and.gallery.visits+spring.programme@northside-community.example"

private struct IdleClient: MailProviderClient {
    func inbox(limit _: Int) -> [RemoteMessage] { [] }
    func submit(_: OutgoingMail) throws { throw ProviderError.offline }
}

@MainActor
@Suite(.serialized)
struct ComposerLayoutTests {
    @Test(arguments: [false, true], [false, true])
    func everyActionFitsTheNarrowReader(reply: Bool, paused: Bool) throws {
        let workspace = connected(alias: longAlias, sending: !paused)
        workspace.run(reply ? .reply : .compose)
        let narrow = ComposerSurface(workspace, width: 380)
        let narrowActions = narrow.actions
        narrow.close()
        let wide = ComposerSurface(workspace, width: 900)
        defer { wide.close() }
        let card = CGRect(x: 16, y: 0, width: 348, height: 502)
        let titles = [reply ? "Send & Settle" : "Send", "Send later…", "Attach file", "iCloud", "Discard draft"]
        for title in titles + (paused ? ["Enable Sending…"] : []) {
            let action = try #require(narrowActions[title])
            #expect(card.contains(action), "\(title)")
            #expect(try action.size == #require(wide.actions[title]).size, "\(title)")
        }
        #expect((narrowActions["Enable Sending…"] != nil) == paused)
        let row = try titles.map { try #require(narrowActions[$0]) }
        for (leading, trailing) in zip(row, row.dropFirst()) { #expect(leading.maxX <= trailing.minX) }
    }

    @Test(arguments: [380.0, 900], [false, true])
    func quietActionsFillTheirRowsWithoutMovingTheirNeighbors(width: Double, reply: Bool) throws {
        let workspace = connected(sending: false)
        workspace.run(reply ? .reply : .compose)
        let surface = ComposerSurface(workspace, width: width)
        defer { surface.close() }
        let target = MailTheme(density: .comfortable).toolTarget
        let actions = surface.actions
        let account = try #require(actions["iCloud"])
        let copies = try #require(actions["Show Cc and Bcc"])
        let enable = try #require(actions["Enable Sending…"])
        let discard = try #require(actions["Discard draft"])
        let fold = try #require(actions["Fold draft"])
        for action in [account, copies, enable] { #expect(action.height == target) }
        #expect(surface.elements.count { $0.label == "Enable Sending…" } == 1)
        #expect(account.midY == discard.midY)
        #expect(abs(copies.midY - fold.midY) <= 1)

        let inset: CGFloat = 4
        for (frame, title, style) in [
            (account, "iCloud", NSFont.TextStyle.subheadline), (enable, "Enable Sending…", .subheadline),
            (copies, "Cc, Bcc", .body),
        ] {
            let lettering = title.size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: style)]).width
            #expect(abs(frame.width - lettering - 2 * inset) <= 1, "\(title)")
        }
        #expect(discard.minX - (account.maxX - inset) == 6)
        #expect(fold.minX - (copies.maxX - inset) == 8)

        let status = try #require(surface.elements.first { $0.value == "Sending is paused" }).frame
        let editor = surface.frame(of: workspace.editor?.bodyView.enclosingScrollView)
        #expect(abs(status.midY - enable.midY) <= 1)
        #expect(enable.minY == editor.maxY + 10)
        #expect(discard.minY == enable.maxY + 10)
    }

    @Test(arguments: [380.0, 900])
    func quietActionsRespondAtTheEdgesOfTheirRows(width: Double) async throws {
        try await RuleTrial.run { trial in
            let workspace = try #require(trial.center.connected[.personal])
            workspace.run(.compose)
            let editor = try #require(workspace.editor)
            let surface = ComposerSurface(workspace, width: width)
            defer { surface.close() }
            for edge in [CGRectEdge.minYEdge, .maxYEdge] {
                trial.center.presented = false
                try surface.click("iCloud", near: edge)
                #expect(trial.center.presented && trial.center.requestedSending == nil)

                trial.center.presented = false
                try surface.click("Enable Sending…", near: edge)
                #expect(trial.center.presented && trial.center.requestedSending == .iCloud)

                try surface.click("Show Cc and Bcc", near: edge)
                #expect(editor.extraFields)
                try surface.click("Hide Cc and Bcc", near: edge)
                #expect(!editor.extraFields)
            }
        }
    }

    @Test(
        arguments: ["iCloud", "Enable Sending…", "Show Cc and Bcc"], [NSAppearance.Name.aqua, .darkAqua])
    func quietActionsShowAPressHeldAtTheEdgesOfTheirRows(title: String, appearance: NSAppearance.Name) throws {
        for edge in [CGRectEdge.minYEdge, .maxYEdge] {
            let workspace = connected(sending: false)
            workspace.run(.compose)
            let surface = ComposerSurface(workspace, width: 380, appearance: appearance)
            defer { surface.close() }
            let frame = try #require(surface.actions[title])
            let resting = try #require(surface.image(of: frame).tiffRepresentation)
            #expect(try surface.image(of: frame).tiffRepresentation == resting)
            var held: Data?
            try surface.click(title, near: edge) {
                held = try? surface.image(of: frame).tiffRepresentation
            }
            let pressed: Data = try #require(held)
            #expect(pressed != resting)
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func enableSendingStandsOutFromTheQuietActions(appearance: NSAppearance.Name) throws {
        let workspace = connected(sending: false)
        workspace.run(.compose)
        let surface = ComposerSurface(workspace, width: 380, appearance: appearance)
        defer { surface.close() }
        func saturation(_ title: String) throws -> CGFloat {
            let image = try surface.image(of: #require(surface.actions[title]))
            return (0..<image.pixelsHigh).flatMap { row in
                (0..<image.pixelsWide).map { column in
                    image.colorAt(x: column, y: row)?.usingColorSpace(.sRGB)?.saturationComponent ?? 0
                }
            }.max() ?? 0
        }
        #expect(try saturation("Enable Sending…") > 0.4)
        #expect(try saturation("iCloud") < 0.1)
    }

    @Test(arguments: [String?.none, longAlias])
    func aLongSenderStaysOnOneLineWithItsFullAddress(alias: String?) throws {
        let workspace = connected(alias: alias)
        workspace.run(.reply)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let sender = try #require(surface.elements.first { $0.label == "From" })
        let fold = try #require(surface.actions["Fold draft"])
        #expect(sender.value == alias ?? longSender)
        #expect(sender.frame.height < 20)
        #expect(sender.frame.maxX <= fold.minX)
        let textInset: CGFloat = 2
        #expect(try abs(sender.frame.minX - #require(surface.fields.first).minX - textInset) <= 1)
    }

    @Test func theChosenSenderIsShownAndAMissingOneAsksForAChoice() async throws {
        let workspace = connected(alias: "studio@example.com")
        workspace.run(.reply)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        func sender() async throws -> String {
            await Task.yield()
            return try #require(surface.elements.first { $0.label == "From" }).value
        }
        #expect(try await sender() == "studio@example.com")
        workspace.editor?.draft.from = longSender
        #expect(try await sender() == longSender)
        workspace.editor?.draft.from = "retired@example.com"
        #expect(try await sender() == "Choose a sender")
        #expect(!workspace.canSendDraft)
        #expect(surface.elements.first { $0.label == "Send & Settle" }?.help == "Choose a sender before sending")
    }

    @Test func disabledSendActionsExplainWhatTheDraftNeeds() async throws {
        let workspace = Workspace()
        workspace.run(.compose)
        let editor = try #require(workspace.editor)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        func check(_ requirement: String) async throws {
            await Task.yield()
            #expect(!editor.ready && !workspace.enabled(.schedule))
            for title in ["Send", "Send later…"] {
                let action = try #require(surface.elements.first { $0.label == title })
                #expect(action.help == requirement)
            }
        }
        editor.draft.recipient = " \n"
        editor.draft.copies = "sam@example.com"
        try await check("Add a recipient in To")
        editor.draft.recipient = "ari@example.com"
        editor.draft.body = " \n"
        try editor.draft.attach(name: "Labels.txt", data: Data("Proofs".utf8))
        try await check("Write a message before sending")
        editor.draft.body = "Here are the proofs."
        await Task.yield()
        #expect(editor.ready && workspace.enabled(.schedule))
        #expect(surface.elements.first { $0.label == "Send" }?.help == "Simulate send (⌘↩)")
        #expect(surface.elements.first { $0.label == "Send later…" }?.help == "Send later… (⇧⌘S)")
    }

    @Test func sendActionsExplainTheWaitForAnAttachment() async throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        editor.draft.body = "Here are the proofs."
        let directory = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { do { try FileManager.default.removeItem(at: directory) } catch { Issue.record(error) } }
        let file = directory.appending(path: "Proofs.txt")
        try Data("Sample".utf8).write(to: file)

        editor.importFile(at: file)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let buttons = surface.elements
        for title in ["Send & Settle", "Send later…"] {
            #expect(buttons.first { $0.label == title }?.help == "Wait for the attachment to finish loading")
        }
        await editor.importTask?.value
        #expect(editor.ready && !editor.importFailed)
        #expect(surface.elements.first { $0.label == "Send & Settle" }?.help == "Simulate send (⌘↩)")
    }

    @Test(arguments: [false, true])
    func pausingSendingLeavesTheDraftInPlace(reply: Bool) async throws {
        let workspace = connected()
        workspace.run(reply ? .reply : .compose)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let body = try #require(workspace.editor?.bodyView)
        body.insertText("See you at ten.", replacementRange: body.selectedRange())
        body.setSelectedRange(NSRange(location: 7, length: 0))
        let before = (surface.fields, surface.frame(of: body.enclosingScrollView), surface.actions)
        workspace.connection?.sendingEnabled = false
        await Task.yield()
        let after = (surface.fields, surface.frame(of: body.enclosingScrollView), surface.actions)
        #expect(surface.elements.contains { $0.value == "Sending is paused" })
        #expect(surface.elements.first { $0.label == "Send later…" }?.help == "Sending is paused")
        #expect(after.0 == before.0)
        #expect(after.1.minY == before.1.minY)
        #expect(after.1.height < before.1.height)
        for (title, frame) in before.2 { #expect(after.2[title] == frame, "\(title)") }
        #expect(workspace.editor?.bodyView === body)
        #expect(body.window != nil)
        #expect(body.selectedRange() == NSRange(location: 7, length: 0))
        body.undo(nil)
        #expect(workspace.editor?.draft.body.isEmpty == true)
    }

    @Test(arguments: [MailProvider.gmail, .iCloud])
    func enableSendingAsksAccountsForThisDraftsAccount(provider: MailProvider) async throws {
        try await RuleTrial.run { trial in
            let workspace = try #require(trial.center.connected[provider.space])
            workspace.run(.compose)
            let surface = ComposerSurface(workspace, width: 380)
            defer { surface.close() }
            try surface.press("Enable Sending…")
            #expect(trial.center.presented && trial.center.section == .accounts)
            #expect(trial.center.requestedSending == provider)
            #expect(workspace.connection?.sendingEnabled == false)
        }
    }

    @Test func previewAccountsSayTheyCannotSendWithoutOfferingToEnableIt() async throws {
        let suite = UUID().uuidString
        let root = URL.currentDirectory().appending(path: ".local/tests/" + suite)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let identity = MailIdentity(provider: .gmail, address: longSender)
        let account = PreviewAccount(identity: identity, client: IdleClient())
        let center = AccountCenter(preview: MailPreview(accounts: [account], root: root, defaultsSuite: suite))
        try await center.connectSynthetic(.gmail)
        let workspace = try #require(center.connected[.work])
        workspace.run(.compose)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let status = try #require(surface.elements.first { $0.value == "Preview accounts can’t send mail" })
        #expect(status.frame.minX >= 32 && status.frame.maxX <= 348)
        #expect(surface.elements.first { $0.label == "Send" }?.help == "Preview accounts can’t send mail")
        #expect(!surface.elements.contains { $0.value == "Sending is paused" })
        #expect(surface.actions["Enable Sending…"] == nil)
        #expect(surface.actions["Gmail"] != nil)
        #expect(!workspace.canSendDraft)
    }

    @Test func localMailSimulatesSendingWithoutAStatus() throws {
        let workspace = Workspace()
        workspace.run(.compose)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let values = surface.elements.map(\.value)
        #expect(values.contains("Simulation"))
        #expect(!values.contains("Sending is paused") && !values.contains("Preview accounts can’t send mail"))
        #expect(surface.actions["Enable Sending…"] == nil)
    }

    @Test func emptyCopyFieldsOpenAndCloseWithoutMovingTheRecipient() async throws {
        let workspace = Workspace()
        workspace.run(.compose)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let closed = surface.fields
        let recipient = try #require(closed.first)
        let toggle = try #require(surface.actions["Show Cc and Bcc"])
        #expect(toggle.height >= MailTheme(density: .comfortable).toolTarget)
        try surface.press("Show Cc and Bcc")
        await Task.yield()
        #expect(workspace.editor?.extraFields == true)
        let open = surface.fields
        #expect(open.count == closed.count + 2)
        #expect(open.first == recipient)
        #expect(open.allSatisfy { $0.minX == recipient.minX })
        #expect(surface.actions["Hide Cc and Bcc"] == toggle)
        try surface.press("Hide Cc and Bcc")
        await Task.yield()
        #expect(surface.fields == closed)

        workspace.editor?.extraFields = true
        workspace.editor?.draft.blindCopies = "sam@example.com"
        await Task.yield()
        #expect(surface.actions["Hide Cc and Bcc"] == nil)
        #expect(surface.actions["Show Cc and Bcc"] == nil)
        #expect(surface.fields.count == open.count)
    }

    @Test func repliesUseTheWholeReaderWidth() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        for width in [380.0, 900] {
            let surface = ComposerSurface(workspace, width: width)
            defer { surface.close() }
            #expect(try surface.frame(of: #require(workspace.editor).bodyView.enclosingScrollView).width == width - 64)
        }
    }

    @Test func foldedDraftsPreviewTheWholeLineAndSayHowToResume() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        editor.draft.body = "\n\n  One two three four five six\nseven eight nine ten eleven   twelve"
        workspace.run(.fold)
        let surface = ComposerSurface(workspace, width: 380)
        defer { surface.close() }
        let resume = try #require(surface.elements.first { $0.label == "Resume draft" })
        #expect(resume.value == "One two three four five six seven eight nine ten eleven twelve")
        #expect(resume.frame.width == 348)
        try surface.press("Resume draft")
        #expect(workspace.editor === editor)

        editor.draft.body = String(repeating: "a", count: 1_000)
        #expect(editor.draft.foldedPreview.count == 240)
        editor.draft.body = " \n"
        #expect(editor.draft.foldedPreview == editor.draft.subject)
    }

    private func connected(alias: String? = nil, sending: Bool = true) -> Workspace {
        let identity = MailIdentity(provider: .iCloud, address: longSender)
        let store = ConnectedStore(
            identity: identity, client: IdleClient(), folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let mailbox = ConnectedMailbox(identity: identity, store: store)
        mailbox.alias = alias
        mailbox.sendingEnabled = sending
        return Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: []),
                personal: AccountMail(space: .personal, threads: SampleMail.inbox(count: 1)), file: nil,
                database: try? MailDatabase()),
            connection: mailbox)
    }
}

private final class ComposerWindow: NSWindow {
    var held: (() -> NSEvent)?

    override func trackEvents(
        matching mask: NSEvent.EventTypeMask, timeout: TimeInterval, mode: RunLoop.Mode,
        handler: (NSEvent?, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stopped = ObjCBool(false)
        if mask.contains(.leftMouseUp), let held {
            self.held = nil
            handler(held(), &stopped)
        }
        if !stopped.boolValue { super.trackEvents(matching: mask, timeout: timeout, mode: mode, handler: handler) }
    }
}

@MainActor
private struct ComposerSurface {
    struct Element {
        let object: NSObject
        let role: String
        let label: String
        let value: String
        let help: String?
        let frame: CGRect
    }

    private let window: ComposerWindow
    private let host: NSView

    init(_ workspace: Workspace, width: CGFloat, height: CGFloat = 502, appearance: NSAppearance.Name = .aqua) {
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: DraftSurface(workspace: workspace)
                .environment(\._accessibilityReduceMotion, true)
                .environment(\.accessibilityEnabled, true)
                .frame(width: width, height: height, alignment: .bottom)
                .background(.background))
        window = ComposerWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        layout()
    }

    var actions: [String: CGRect] {
        let buttons = elements.filter { $0.role == NSAccessibility.Role.button.rawValue && !$0.label.isEmpty }
        return Dictionary(buttons.map { ($0.label, $0.frame) }, uniquingKeysWith: { first, _ in first })
    }

    var fields: [CGRect] {
        func fields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
        }
        layout()
        return fields(in: host).filter(\.isEditable).map(frame).sorted { $0.minY < $1.minY }
    }

    func frame(of view: NSView?) -> CGRect {
        layout()
        return view.map { $0.convert($0.bounds, to: host) } ?? .zero
    }

    func press(_ title: String) throws {
        let button = try #require(elements.first { $0.label == title })
        _ = button.object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        layout()
    }

    func click(_ title: String, near edge: CGRectEdge, whileHeld: (() -> Void)? = nil) throws {
        let frame = try #require(actions[title])
        let point = CGPoint(x: frame.midX, y: edge == .minYEdge ? frame.minY + 2 : frame.maxY - 2)
        let release = try mouse(.leftMouseUp, at: point)
        window.held = {
            whileHeld?()
            return release
        }
        let target = try #require(host.hitTest(host.convert(point, to: host.superview)))
        target.mouseDown(with: try mouse(.leftMouseDown, at: point))
        if let held = window.held { target.mouseUp(with: held()) }
        window.held = nil
        layout()
    }

    func image(of frame: CGRect) throws -> NSBitmapImageRep {
        RunLoop.letSwiftUIApplyPendingState()
        layout()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: frame))
        host.cacheDisplay(in: frame, to: image)
        return image
    }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }

    var elements: [Element] {
        layout()
        return elements(in: host)
    }

    private func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    private func elements(in element: Any) -> [Element] {
        guard let element = element as? NSObject else { return [] }
        func attribute(_ name: Selector) -> Any? {
            element.responds(to: name) ? element.perform(name)?.takeUnretainedValue() : nil
        }
        let label = [
            #selector(NSAccessibilityProtocol.accessibilityLabel),
            #selector(NSAccessibilityProtocol.accessibilityTitle),
        ]
        .lazy.compactMap { attribute($0) as? String }.first { !$0.isEmpty }
        let screen = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        let frame = host.convert(window.convertFromScreen(screen), from: nil)
        let own = Element(
            object: element,
            role: attribute(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String ?? "",
            label: label ?? "",
            value: attribute(#selector(NSAccessibilityProtocol.accessibilityValue)) as? String ?? "",
            help: attribute(#selector(NSAccessibilityProtocol.accessibilityHelp)) as? String,
            frame: frame)
        let children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? []
        return [own] + children.flatMap(elements)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
