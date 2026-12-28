import AppKit
import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PrivateReaderTests {
    @MainActor
    private final class Reader {
        private let window: NSWindow
        private let host = NSHostingView(rootView: AnyView(EmptyView()))
        private(set) var direct: [[String]] = []
        private let picture: Data
        private(set) var started = false
        var gate: Task<Void, Never>?

        init(_ workspace: Workspace) throws {
            _ = NSApplication.shared
            picture = try PrivateMail.picture()
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 640), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            host.sizingOptions = []
            window.contentView = host
            let services = ReaderServices(load: { [weak self] sources, inline, remote in
                guard remote, let self else {
                    return await ReaderImages.load(sources, inline: inline, allowRemote: false)
                }
                started = true
                await gate?.value
                guard !Task.isCancelled else { return [:] }
                direct.append(sources)
                return [0: ReaderImage(data: picture, mimeType: "image/png")]
            })
            host.rootView = AnyView(Selected(workspace: workspace).environment(\.readerServices, services))
        }

        func close() {
            window.contentView = nil
            window.close()
        }

        private var body: WKWebView? {
            func find(in view: NSView) -> WKWebView? {
                view as? WKWebView ?? view.subviews.lazy.compactMap { find(in: $0) }.first
            }
            return find(in: host)
        }

        var document: ReaderDocument? { body?.navigationDelegate as? ReaderDocument }

        func wait(for remote: ReaderDocument.RemoteImages) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while document?.remote != remote {
                try #require(ContinuousClock.now < deadline, "Timed out waiting for \(remote)")
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        func waitUntilStarted() async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while !started {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        func wait(_ condition: String) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if let body, body.alphaValue > 0, !body.isLoading {
                    let result = try await body.callAsyncJavaScript(
                        "return Boolean(\(condition))", contentWorld: .defaultClient)
                    if result as? Bool == true { return }
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Timed out waiting for \(condition)")
        }

        func shield() async throws -> NSButton? {
            func buttons(in view: NSView) -> [NSButton] {
                [view as? NSButton].compactMap(\.self) + view.subviews.flatMap { buttons(in: $0) }
            }
            let deadline = ContinuousClock.now + .seconds(20)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                let plain = buttons(in: host).filter { !$0.isBordered && !($0 is NSPopUpButton) }
                if let shield = plain.first { return shield }
                try await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }

        func takesClicks(_ button: NSButton) -> Bool {
            let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: host.superview)
            return host.hitTest(center)?.isDescendant(of: button) == true
        }
    }

    private struct Selected: View {
        let workspace: Workspace

        var body: some View {
            if let thread = workspace.inbox.selected {
                ThreadReader(thread: thread, reading: false, replying: false, workspace: workspace).id(thread.id)
            }
        }
    }

    private static let shown = "document.images[0].naturalWidth === 40"
    private static let blocked = "document.images.length === 2 && !document.images[0].hasAttribute('src')"

    private func reading(
        _ mode: ImageMode, _ body: (PrivateMail, Workspace, Reader) async throws -> Void
    ) async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            if mode != .ask { await workspace.chooseImages(mode) }
            let reader = try Reader(workspace)
            defer { reader.close() }
            try await reader.wait(Self.blocked)
            try await body(mail, workspace, reader)
        }
    }

    @Test func askingLoadsOnceAndSkipsTrackers() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center(relayed: false)
            let workspace = try await mail.connect(center)
            let reader = try Reader(workspace)
            defer { reader.close() }
            try await reader.wait(Self.blocked)
            try await reader.wait(for: .blocked)
            #expect(reader.direct.isEmpty)
            reader.document?.loadRemoteImages()
            try await reader.wait(Self.shown)
            #expect(reader.direct == [[PictureMailbox.source("old"), ""]])
            let notice = await workspace.privacy.notice(for: try mail.message("old", in: workspace))
            #expect(notice?.outcome == .direct)
            #expect(notice?.notes == ["1 known tracker is never requested."])
            await workspace.chooseImages(.never)
            try await reader.wait(Self.blocked)
            try await reader.wait(for: .unavailable)
            #expect(reader.direct.count == 1)
        }
    }

    @Test(arguments: ImageMode.allCases) func everyModeShowsAShieldThatTakesItsOwnClicks(_ mode: ImageMode) async throws
    {
        try await reading(mode) { _, _, reader in
            let shield = try #require(try await reader.shield())
            #expect(reader.takesClicks(shield))
        }
    }

    @Test(arguments: [false, true]) func aChangeOfMindStopsADirectLoad(disconnecting: Bool) async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center(relayed: false)
            let workspace = try await mail.connect(center)
            let reader = try Reader(workspace)
            defer { reader.close() }
            try await reader.wait(Self.blocked)
            try await reader.wait(for: .blocked)
            let (stream, gate) = AsyncStream<Void>.makeStream()
            reader.gate = Task { for await _ in stream { continue } }
            reader.document?.loadRemoteImages()
            try await reader.waitUntilStarted()
            if disconnecting {
                try await center.disconnect(workspace)
            } else {
                await workspace.chooseImages(.never)
            }
            gate.finish()
            try await Task.sleep(for: .milliseconds(50))
            #expect(reader.direct.isEmpty)
            try await reader.wait(Self.blocked)
        }
    }

    @Test func imagesThatArriveTogetherAreReadOnce() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let document = ReaderDocument()
        let view = document.makeView()
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        let markup = "<p>Body</p><img src=\"https://images.example.org/a.png\">"
        let message = MailMessage(
            id: 1, sender: "Notes", address: "notes@example.org", timestamp: "Today", body: .html(markup))
        let input = ReaderInput(message: message, markup: markup, fontSize: 13, access: .background)
        var (active, peak, total) = (0, 0, 0)
        let gates = (0..<2).map { _ in AsyncStream<Void>.makeStream() }
        var services = ReaderServices(
            load: { _, _, _ in
                (active, total) = (active + 1, total + 1)
                peak = max(peak, active)
                defer { active -= 1 }
                for await _ in gates[min(total, gates.count) - 1].stream { continue }
                return [:]
            }, access: .background)
        func wait(until ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while !ready() {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        document.show(input, services: services, dark: false)
        try await wait { active == 1 }
        for revision in 1...6 {
            services.revision = revision
            document.show(input, services: services, dark: false)
        }
        gates[0].continuation.finish()
        try await wait { total == 2 }
        services.revision = 7
        document.show(input, services: services, dark: false)
        document.detach(view)
        gates[1].continuation.finish()
        try await wait { active == 0 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(peak == 1)
        #expect(total == 2)
    }

    @Test(arguments: [ImageMode.never, .background]) func stricterModesOfferNoDirectLoad(_ mode: ImageMode) async throws
    {
        try await reading(mode) { mail, _, reader in
            #expect(reader.document?.remote == .unavailable)
            reader.document?.loadRemoteImages()
            try await Task.sleep(for: .milliseconds(50))
            try await reader.wait(Self.blocked)
            #expect(reader.direct.isEmpty)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func imagesThatArriveWhileReadingAppearByThemselves() async throws {
        try await reading(.background) { mail, workspace, reader in
            mail.relay.connect(false)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            let thread = try #require(workspace.session.mail.cachedThreads.first { $0.subject == "new" })
            workspace.select(thread.id)
            try await reader.wait("\(Self.blocked) && document.images[0].alt === 'new'")
            let sent = mail.relay.count
            mail.relay.connect(true)
            try await Task.sleep(for: .milliseconds(5))
            await mail.refresh(workspace)
            try await reader.wait("\(Self.shown) && document.images[0].alt === 'new'")
            #expect(mail.relay.count == sent + 4)
            #expect(reader.direct.isEmpty)
            await workspace.chooseImages(.never)
            try await reader.wait(Self.blocked)
            #expect(mail.relay.count == sent + 4)
        }
    }
}
