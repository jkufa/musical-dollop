import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PrivacyTests {
    @Test(arguments: [false, true]) func newAccountsAskAndRequestNothing(relayed: Bool) async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center(relayed: relayed)
            let workspace = try await mail.connect(center)
            #expect(workspace.privacy.mode == .ask)
            #expect(workspace.privacy.offersBackground == relayed)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(try await mail.outcome("new", in: workspace) == .blocked)
            #expect(mail.relay.isIdle)
            #expect(await mail.secrets.uses == 0)
            #expect(!mail.hasCache)
            try await center.disconnect(workspace)
            #expect(await mail.secrets.uses == 0)
        }
    }

    @Test func aBuildWithoutARelayCannotTurnOnPrivateLoading() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center(relayed: false))
            await workspace.chooseImages(.background)
            #expect(workspace.privacy.mode == .ask)
            #expect(workspace.privacy.problem != nil)
            #expect(await mail.secrets.uses == 0)
            #expect(!mail.hasCache)
        }
    }

    @Test(arguments: [false, true]) func turningOnCoversNewMailAndOnlyOldMailOnRequest(existing: Bool) async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background, includingExisting: existing)
            await workspace.privacy.settle()
            #expect(workspace.privacy.mode == .background)
            #expect(mail.relay.fetched == (existing ? [PictureMailbox.source("old")] : []))
            #expect(try await mail.outcome("old", in: workspace) == (existing ? .complete : .skipped))
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(mail.relay.fetched.last == PictureMailbox.source("new"))
            let sent = mail.relay.count
            #expect(try await mail.shown("new", in: workspace) == [0])
            #expect(try await mail.shown("new", in: workspace, remote: true) == [0])
            #expect(try await mail.shown("old", in: workspace, remote: true) == (existing ? [0] : []))
            #expect(try await mail.outcome("new", in: workspace) == .complete)
            for _ in 0..<2 { await mail.refresh(workspace) }
            #expect(mail.relay.count == sent)
        }
    }

    @Test(arguments: [false, true]) func fetchingDoesNotWaitForTheWindow(composing: Bool) async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            if composing { workspace.run(.compose) } else { workspace.togglePalette() }
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(workspace.connection?.pendingMail != nil)
            #expect(!workspace.session.mail.cachedThreads.contains { $0.subject == "new" })
            #expect(mail.relay.fetched == [PictureMailbox.source("new")])
        }
    }

    @Test func anUnchangedMailboxStillRetriesWhatFailed() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            mail.relay.connect(false)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(try await mail.outcome("new", in: workspace) == .retrying)
            #expect(try await mail.shown("new", in: workspace, remote: true).isEmpty)
            mail.relay.connect(true)
            try await Task.sleep(for: .milliseconds(5))
            await mail.refresh(workspace)
            #expect(workspace.connection?.pendingMail == nil)
            #expect(try await mail.outcome("new", in: workspace) == .complete)
            #expect(mail.relay.fetched.count == 2)
        }
    }

    @Test func savedImagesReopenWithoutARequest() async throws {
        try await PrivateMail.run { mail in
            let first = try await mail.connect(await mail.center())
            await first.chooseImages(.background)
            try await mail.mailbox.deliver("new")
            await mail.refresh(first)
            let sent = mail.relay.count
            let center = await mail.center()
            let second = try #require(center.connected[.personal])
            #expect(second.privacy.mode == .background)
            await mail.refresh(second)
            #expect(try await mail.shown("new", in: second) == [0])
            #expect(mail.relay.count == sent)
            #expect(try await mail.outcome("old", in: second) == .skipped)
            let unrelayed = await mail.center(relayed: false)
            let third = try #require(unrelayed.connected[.personal])
            await third.privacy.settle()
            #expect(try await mail.shown("new", in: third) == [0])
            #expect(try await mail.outcome("old", in: third) == .noRelay)
            #expect(third.privacy.offersBackground == false)
        }
    }

    @Test(arguments: [ImageMode.ask, .never]) func leavingPrivateLoadingErasesImagesAndKey(_ mode: ImageMode)
        async throws
    {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(mail.hasCache)
            #expect(await mail.secrets.saved.count == 1)
            await workspace.chooseImages(mode)
            #expect(workspace.privacy.mode == mode)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
            let sent = mail.relay.count
            try await mail.mailbox.deliver("later")
            await mail.refresh(workspace)
            #expect(try await mail.shown("new", in: workspace).isEmpty)
            #expect(mail.relay.count == sent)
        }
    }

    @Test func changingYourMindWhileTurningOnLeavesNothing() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await mail.secrets.hold()
            let enabled = Task { await workspace.chooseImages(.background, includingExisting: true) }
            await mail.secrets.waitUntilHeld()
            let disabled = Task { await workspace.chooseImages(.never) }
            while workspace.privacy.mode != .never { await Task.yield() }
            await mail.secrets.resume()
            _ = await (enabled.value, disabled.value)
            await workspace.privacy.settle()
            #expect(workspace.privacy.mode == .never)
            #expect(!workspace.privacy.changing)
            #expect(workspace.privacy.problem == nil)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func turningOffAndStraightBackOnStillSkipsOldMail() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            let disabled = Task { await workspace.chooseImages(.never) }
            while workspace.privacy.mode != .never { await Task.yield() }
            await workspace.chooseImages(.background)
            await disabled.value
            await workspace.privacy.settle()
            #expect(workspace.privacy.mode == .background)
            #expect(!workspace.privacy.changing)
            #expect(mail.hasCache)
            #expect(await mail.secrets.saved.count == 1)
            let reopened = try #require(await mail.center().connected[.personal])
            await mail.refresh(reopened)
            #expect(try await mail.outcome("old", in: reopened) == .skipped)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func disconnectingWhileImagesOpenSendsNothing() async throws {
        try await PrivateMail.run { mail in
            await (try await mail.connect(await mail.center())).chooseImages(.background)
            await mail.secrets.hold()
            let center = await mail.center()
            let workspace = try #require(center.connected[.personal])
            await mail.secrets.waitUntilHeld()
            try await mail.mailbox.deliver("new")
            workspace.refreshMail()
            await workspace.connection?.refreshTask?.value
            let disconnected = Task { try await center.disconnect(workspace) }
            while workspace.connection?.disconnected != true { await Task.yield() }
            try await Task.sleep(for: .milliseconds(20))
            await mail.secrets.resume()
            try await disconnected.value
            await workspace.privacy.settle()
            try await Task.sleep(for: .milliseconds(20))
            #expect(mail.relay.isIdle)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
            await workspace.chooseImages(.background)
            #expect(workspace.privacy.mode == .ask)
            #expect(!mail.hasCache)
        }
    }

    @Test func choosingNeverStopsTheRoundsThatHaveNotLeft() async throws {
        try await PrivateMail.run { mail in
            try await mail.mailbox.deliver("second")
            let workspace = try await mail.connect(await mail.center(roundSize: 1))
            let release = mail.relay.hold()
            await workspace.chooseImages(.background, includingExisting: true)
            try await mail.relay.waitForRequest()
            await workspace.chooseImages(.never)
            release.finish()
            try await mail.relay.waitForAnswer()
            await workspace.privacy.settle()
            try await Task.sleep(for: .milliseconds(200))
            #expect(mail.relay.count == 1)
        }
    }

    @Test func anInterruptedKeychainReportsAndRecovers() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await mail.secrets.fail(with: CancellationError())
            await workspace.chooseImages(.background)
            #expect(!workspace.privacy.changing)
            #expect(workspace.privacy.problem != nil)
            #expect(workspace.privacy.mode == .ask)
            await mail.secrets.lock(false)
            await mail.refresh(workspace)
            #expect(workspace.privacy.problem == nil)
            #expect(!mail.hasCache)
        }
    }

    @Test func askingWithoutAnAnswerIsStillReported() async throws {
        let privacy = MailPrivacy()
        let source = PictureMailbox.source("photo")
        let message = MailMessage(
            id: 1, sender: "Notes", address: "notes@example.org", timestamp: "Today",
            body: .html("<p>Hi</p><img src=\"\(source)\">"))
        #expect(await privacy.notice(for: message)?.outcome == .blocked)
        let services = privacy.services(for: message, base: ReaderServices(load: { _, _, _ in [:] }))
        #expect(await services.load([source], [:], true).isEmpty)
        #expect(await privacy.notice(for: message)?.outcome == .requested)
        await privacy.choose(.never)
        #expect(await privacy.notice(for: message)?.notes.last?.contains("may have seen your IP address") == true)
    }

    @Test func imagesDelightCannotLoadAreNeverCalledComplete() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            let sources = [
                "https://a.example.com/1.png", "http://a.example.com/2.png", "https://a.example.com:8443/3.png",
            ]
            let message = MailMessage(
                id: 1, sender: "Notes", address: "notes@example.org", timestamp: "Today",
                body: .html(sources.map { "<img src=\"\($0)\">" }.joined()), remoteID: "mixed",
                order: MailOrder(date: .now, position: 0))
            workspace.privacy.received([
                MailThread(id: 1, subject: "Mixed", preview: "", unread: true, latest: message)
            ])
            await workspace.privacy.settle()
            #expect(mail.relay.fetched == [sources[0]])
            let notice = await workspace.privacy.notice(for: message)
            #expect(notice?.outcome == .partial)
            #expect(notice?.notes.first == "Delight can’t load 2 other images.")
        }
    }

    @Test func previewLinksStayInThePreview() async throws {
        try await PrivateMail.run { mail in
            let suite = UUID().uuidString
            defer { UserDefaults().removePersistentDomain(forName: suite) }
            let account = PreviewAccount(identity: mail.login.identity, client: mail.mailbox)
            let center = AccountCenter(
                preview: MailPreview(accounts: [account], root: mail.root, defaultsSuite: suite))
            await center.open(sampleFile: DraftFile(url: mail.root.appending(path: "sample.json")))
            let workspace = try #require(center.current)
            var opened: [URL] = []
            let services = workspace.privacy.services(
                for: try mail.message("old", in: workspace), base: ReaderServices(open: { opened.append($0) }))
            services.open(try #require(URL(string: "https://example.org/story")))
            #expect(opened.isEmpty)
        }
    }

    @Test(arguments: [false, true]) func theMenuOnlyOffersWhatThisBuildCanDo(relayed: Bool) async throws {
        try await PrivateMail.run { mail in
            await (try await mail.connect(await mail.center())).chooseImages(.background)
            let workspace = try #require(await mail.center(relayed: relayed).connected[.personal])
            @MainActor func choices() throws -> [String] {
                func popUp(in view: NSView) -> NSPopUpButton? {
                    if let button = view as? NSPopUpButton { return button }
                    return view.subviews.lazy.compactMap { popUp(in: $0) }.first
                }
                let host = NSHostingView(rootView: ImagePreferences(workspace: workspace))
                host.layoutSubtreeIfNeeded()
                return try #require(popUp(in: host)).itemTitles
            }
            let strict = ["Ask Each Time", "Never Load"]
            #expect(try choices() == strict + [relayed ? "Load Privately" : "Saved Images Only"])
            await workspace.chooseImages(.ask)
            #expect(try choices() == strict + (relayed ? ["Load Privately"] : []))
        }
    }

    @Test func anAliasAddedWhileTurningOnIsStillHeldBack() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await mail.secrets.hold()
            let enabled = Task { await workspace.chooseImages(.background) }
            await mail.secrets.waitUntilHeld()
            workspace.privacy.recognize(["reader@example.org", "shop@example.net"])
            await mail.secrets.resume()
            await enabled.value
            try await mail.mailbox.deliver("shop@example.net")
            await mail.refresh(workspace)
            #expect(try await mail.outcome("shop@example.net", in: workspace) == .heldBack)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func disconnectingErasesImagesAndKeepsNeverStrict() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let first = try await mail.connect(center)
            await first.chooseImages(.background, includingExisting: true)
            await first.privacy.settle()
            #expect(mail.hasCache)
            try await center.disconnect(first)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
            let second = try await mail.connect(center)
            #expect(second.privacy.mode == .ask)
            await second.chooseImages(.never)
            try await center.disconnect(second)
            let third = try await mail.connect(center)
            #expect(third.privacy.mode == .never)
        }
    }

    @Test func anUnavailableAccountCanStillBeErased() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background, includingExisting: true)
            await workspace.privacy.settle()
            try await mail.logins.forget(.iCloud)
            let center = await mail.center()
            #expect(center.unavailable == [.iCloud])
            #expect(mail.hasCache)
            try await center.forgetUnavailable(.iCloud)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
        }
    }

    @Test func aLockedKeychainStaysClosedAndRecovers() async throws {
        try await PrivateMail.run { mail in
            let first = try await mail.connect(await mail.center())
            await mail.secrets.lock(true)
            await first.chooseImages(.background)
            #expect(first.privacy.mode == .ask)
            #expect(first.privacy.problem != nil)
            await mail.secrets.lock(false)
            await first.chooseImages(.background)
            #expect(first.privacy.mode == .background)
            #expect(first.privacy.problem == nil)
            await mail.secrets.lock(true)
            let second = try #require(await mail.center().connected[.personal])
            try await mail.mailbox.deliver("new")
            await mail.refresh(second)
            #expect(try await mail.outcome("new", in: second) == .locked)
            #expect(try await mail.shown("new", in: second, remote: true).isEmpty)
            #expect(mail.relay.isIdle)
            await mail.secrets.lock(false)
            await mail.refresh(second)
            #expect(try await mail.outcome("new", in: second) == .complete)
        }
    }

    @Test func aFailedErasureIsReportedUntilItFinishes() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background, includingExisting: true)
            await workspace.privacy.settle()
            await mail.secrets.lock(true)
            await #expect(throws: ImagePrivacyError.removal) { try await center.disconnect(workspace) }
            #expect(center.connected[.personal] === workspace)
            await workspace.chooseImages(.never)
            #expect(workspace.privacy.mode == .never)
            #expect(workspace.privacy.problem != nil)
            #expect(try await mail.outcome("old", in: workspace) == .off)
            let next = try #require(await mail.center().connected[.personal])
            await next.privacy.settle()
            #expect(next.privacy.mode == .never)
            #expect(next.privacy.problem != nil)
            await mail.secrets.lock(false)
            await mail.refresh(next)
            #expect(next.privacy.problem == nil)
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
        }
    }

    @Test func nothingLeavesOnceDisconnectingBegins() async throws {
        try await PrivateMail.run { mail in
            try await mail.mailbox.deliver("second")
            let center = await mail.center(roundSize: 1)
            let workspace = try await mail.connect(center)
            let release = mail.relay.hold()
            await workspace.chooseImages(.background, includingExisting: true)
            try await mail.relay.waitForRequest()
            let (events, gate) = AsyncStream<Void>.makeStream()
            let held = Task { for await _ in events { continue } }
            workspace.connection?.refreshTask = Task { await held.value }
            let disconnected = Task { try await center.disconnect(workspace) }
            while workspace.connection?.disconnected != true { await Task.yield() }
            #expect(try await mail.shown("old", in: workspace, remote: true).isEmpty)
            release.finish()
            try await mail.relay.waitForAnswer()
            await workspace.privacy.settle()
            try await Task.sleep(for: .milliseconds(200))
            #expect(mail.relay.count == 1)
            gate.finish()
            try await disconnected.value
            #expect(mail.relay.count == 1)
            #expect(!mail.hasCache)
        }
    }

    enum Obstacle: CaseIterable, Sendable { case images, folder, owner, login }

    @Test(arguments: Obstacle.allCases) func aFailedDisconnectKeepsTheChoiceAndSkipsOldMail(_ obstacle: Obstacle)
        async throws
    {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            let parent = mail.folder.deletingLastPathComponent().path
            let owner = mail.folder.appending(path: SealedImages.storeName).appending(path: "owner")
            func block(_ blocked: Bool) async throws {
                switch obstacle {
                case .images: await mail.secrets.lock(blocked)
                case .folder:
                    try FileManager.default.setAttributes(
                        [.posixPermissions: blocked ? 0o500 : 0o700], ofItemAtPath: parent)
                case .owner: if blocked { try Data().write(to: owner) }
                case .login: await mail.logins.lock(blocked)
                }
            }
            try await block(true)
            await #expect(throws: (any Error).self) { try await center.disconnect(workspace) }
            await workspace.privacy.settle()
            #expect(center.connected[.personal] === workspace)
            #expect(workspace.privacy.mode == .background)
            #expect(try await mail.outcome("old", in: workspace) == (obstacle == .images ? .locked : .skipped))
            try await block(false)
            await mail.refresh(workspace)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(mail.relay.fetched == [PictureMailbox.source("new")])
            #expect(try await mail.outcome("old", in: workspace) == .skipped)
            try await center.disconnect(workspace)
            #expect(workspace.privacy.mode == .ask)
            #expect(!mail.hasCache)
        }
    }

    @Test(arguments: [false, true]) func returningMailIsNotRequestedAfterAFailedDisconnect(timedOut: Bool) async throws
    {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            if timedOut {
                mail.relay.fail(with: URLError(.timedOut))
                mail.relay.connect(false)
            }
            await workspace.chooseImages(.background, includingExisting: timedOut)
            await workspace.privacy.settle()
            let sent = mail.relay.fetched
            #expect(sent.count == (timedOut ? 1 : 0))
            let messages = await mail.mailbox.inbox(limit: 50)
            await mail.mailbox.replace([])
            await mail.refresh(workspace)
            await mail.logins.lock(true)
            await #expect(throws: AccountError.keychain) { try await center.disconnect(workspace) }
            await mail.logins.lock(false)
            mail.relay.connect(true)
            await mail.refresh(workspace)
            await mail.mailbox.replace(messages)
            await mail.refresh(workspace)
            let reopened = try #require(await mail.center().connected[.personal])
            await mail.refresh(reopened)
            #expect(mail.relay.fetched == sent)
        }
    }

    enum Restart: CaseIterable, Sendable { case off, reopened, reconnected, unavailable, failedDisconnect }

    @Test(arguments: Restart.allCases) func turningOnAgainNeverRepeatsARequest(_ restart: Restart) async throws {
        try await PrivateMail.run { mail in
            var center = await mail.center()
            var workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            mail.relay.fail(with: URLError(.timedOut))
            mail.relay.connect(false)
            try await mail.mailbox.deliver("away")
            await mail.refresh(workspace)
            let sent = [PictureMailbox.source("away")]
            #expect(mail.relay.fetched == sent)
            let messages = await mail.mailbox.inbox(limit: 50)
            await mail.mailbox.replace(Array(messages.dropFirst()))
            await mail.refresh(workspace)
            mail.relay.connect(true)
            switch restart {
            case .off: await workspace.chooseImages(.never)
            case .reopened:
                await workspace.chooseImages(.never)
                workspace = try #require(await mail.center().connected[.personal])
            case .reconnected:
                try await center.disconnect(workspace)
                workspace = try await mail.connect(center)
            case .unavailable:
                try await mail.logins.forget(.iCloud)
                center = await mail.center()
                try await center.forgetUnavailable(.iCloud)
                workspace = try await mail.connect(center)
            case .failedDisconnect:
                await mail.logins.lock(true)
                await #expect(throws: AccountError.keychain) { try await center.disconnect(workspace) }
                await mail.logins.lock(false)
                await workspace.chooseImages(.never)
            }
            await workspace.chooseImages(.background)
            await mail.mailbox.replace(messages)
            await mail.refresh(workspace)
            #expect(mail.relay.fetched == sent)
            #expect(try await mail.outcome("away", in: workspace) == .skipped)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(mail.relay.fetched == sent + [PictureMailbox.source("new")])
        }
    }

    @Test(arguments: [true, false]) func aClockSetBackNeverRepeatsARequest(isLost: Bool) async throws {
        try await PrivateMail.run { mail in
            var workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            let start = Date.now
            try await mail.mailbox.deliver("away")
            try await mail.mailbox.deliver("ahead", ahead: 50)
            await mail.refresh(workspace)
            let key = try #require(
                mail.defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("images.coveredUntil.") })
            let covered = try #require(mail.defaults.object(forKey: key) as? Date)
            #expect(covered > start && covered <= .now)
            mail.defaults.set(covered + 60, forKey: key)
            if isLost {
                try FileManager.default.removeItem(at: mail.folder)
                for account in await mail.secrets.saved.keys { try await mail.secrets.forget(account) }
                workspace = try #require(await mail.center().connected[.personal])
            } else {
                await workspace.chooseImages(.never)
                await workspace.chooseImages(.background)
            }
            try await mail.mailbox.deliver("earlier")
            await mail.refresh(workspace)
            #expect(mail.relay.fetched == [PictureMailbox.source("away")])
            #expect(try await mail.outcome("earlier", in: workspace) == .skipped)
        }
    }

    @Test(arguments: [ImageMode.ask, .never]) func aForgottenAccountStillLosesAKeyThatCouldNotBeRemoved(
        _ mode: ImageMode
    ) async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            await mail.secrets.lock(true)
            await workspace.chooseImages(mode)
            #expect(await mail.secrets.saved.count == 1)
            await mail.secrets.lock(false)
            try await mail.logins.forget(.iCloud)
            try await (await mail.center()).forgetUnavailable(.iCloud)
            #expect(await mail.secrets.saved.isEmpty)
            #expect(!mail.hasCache)
        }
    }

    @Test func nothingStartsWhileAnAccountIsLeaving() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            workspace.privacy.leave()
            workspace.privacy.start()
            try await workspace.privacy.discard()
            workspace.privacy.forget()
            await workspace.privacy.settle()
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
        }
    }

    @Test func theShieldFollowsTheMessageBody() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            let full = try mail.message("old", in: workspace)
            let summary = MailMessage(
                id: full.id, sender: full.sender, address: full.address, timestamp: full.timestamp,
                body: .plain("Summary"), remoteID: full.remoteID, order: full.order)
            #expect(await workspace.privacy.notice(for: full) != nil)
            #expect(await workspace.privacy.notice(for: summary) == nil)
            #expect(workspace.privacy.noticeKey(for: full) != workspace.privacy.noticeKey(for: summary))
            _ = NSApplication.shared
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 180), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ImageShield(workspace: workspace, message: full))
            window.contentView = host
            defer {
                window.contentView = nil
                window.close()
            }
            @MainActor func buttons(in view: NSView) -> [NSButton] {
                [view as? NSButton].compactMap(\.self) + view.subviews.flatMap { buttons(in: $0) }
            }
            for (message, isShown) in [(full, true), (summary, false), (full, true)] {
                host.rootView = ImageShield(workspace: workspace, message: message)
                let deadline = ContinuousClock.now + .seconds(20)
                while buttons(in: host).isEmpty == isShown {
                    try #require(ContinuousClock.now < deadline)
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
        }
    }

    enum Removal: CaseIterable, Sendable { case forgotten, disconnected, never, neverWhileOpening }

    @Test(arguments: Removal.allCases) func imagesSavedAfterAFailedDisconnectAreStillRemoved(_ removal: Removal)
        async throws
    {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            await mail.logins.lock(true)
            await #expect(throws: AccountError.keychain) { try await center.disconnect(workspace) }
            await mail.logins.lock(false)
            await workspace.privacy.settle()
            #expect(mail.hasCache)
            if removal == .forgotten { try await mail.logins.forget(.iCloud) }
            await mail.secrets.lock(removal != .neverWhileOpening)
            if removal == .neverWhileOpening { await mail.secrets.hold() }
            let next = await mail.center()
            let reopened = next.connected[.personal]
            if removal == .neverWhileOpening {
                await mail.secrets.waitUntilHeld()
            } else {
                await reopened?.privacy.settle()
            }
            await mail.secrets.lock(false)
            switch removal {
            case .forgotten: try await next.forgetUnavailable(.iCloud)
            case .disconnected: try await next.disconnect(try #require(reopened))
            case .never: await reopened?.chooseImages(.never)
            case .neverWhileOpening:
                let choice = Task { await reopened?.chooseImages(.never) }
                while reopened?.privacy.mode != .never { await Task.yield() }
                await mail.secrets.resume()
                await choice.value
            }
            #expect(!mail.hasCache)
            #expect(await mail.secrets.saved.isEmpty)
        }
    }

    @Test func aFailedDisconnectDoesNotWaitForTheKeychain() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            await mail.logins.lock(true)
            await mail.secrets.hold()
            await #expect(throws: AccountError.keychain) { try await center.disconnect(workspace) }
            #expect(workspace.connection?.disconnected == false)
            #expect(try await mail.outcome("old", in: workspace) == .opening)
            await mail.secrets.waitUntilHeld()
            await mail.secrets.resume()
            await workspace.privacy.settle()
            #expect(try await mail.outcome("old", in: workspace) == .skipped)
        }
    }

    @Test func newMailIsCoveredWhenDelightReopensAfterAFailedRemoval() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            await mail.secrets.lock(true)
            await #expect(throws: ImagePrivacyError.removal) { try await center.disconnect(workspace) }
            await workspace.privacy.settle()
            await mail.secrets.lock(false)
            let reopened = try #require(await mail.center().connected[.personal])
            await reopened.privacy.settle()
            try await mail.mailbox.deliver("new")
            await mail.refresh(reopened)
            #expect(mail.relay.fetched == [PictureMailbox.source("new")])
        }
    }

    @Test func anAliasAddedBeforeARoundLeavesStopsItsImages() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center(roundSize: 1)
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            let release = mail.relay.hold()
            for name in ["first", "shop@example.net"] {
                try await mail.mailbox.deliver(name)
                workspace.refreshMail()
                await workspace.connection?.refreshTask?.value
                await workspace.privacy.settleChanges()
                try await mail.relay.waitForRequest()
            }
            #expect(try await mail.outcome("shop@example.net", in: workspace) == .fetching)
            try center.setAlias("shop@example.net", for: workspace)
            release.finish()
            try await mail.relay.waitForAnswer()
            await workspace.privacy.settle()
            try await Task.sleep(for: .milliseconds(200))
            #expect(mail.relay.fetched == [PictureMailbox.source("first")])
            #expect(try await mail.outcome("shop@example.net", in: workspace) == .heldBack)
        }
    }

    @Test func aSavedImageStaysCountedAfterItsAddressBecomesAnAlias() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let workspace = try await mail.connect(center)
            await workspace.chooseImages(.background)
            try await mail.mailbox.deliver("shop@example.net")
            await mail.refresh(workspace)
            try center.setAlias("shop@example.net", for: workspace)
            #expect(try await mail.shown("shop@example.net", in: workspace) == [0])
            #expect(try await mail.outcome("shop@example.net", in: workspace) == .complete)
        }
    }

    @Test func directLoadsRepeatOnlyWhenAskedAndStopOnceLeaving() async throws {
        try await PrivateMail.run { mail in
            let picture = ReaderImage(data: try PrivateMail.picture(), mimeType: "image/png")
            let attempts = Mutex(0)
            let direct: PreviewImages.DirectLoad = { _, _ in
                let attempt = attempts.withLock { attempts in
                    attempts += 1
                    return attempts
                }
                return attempt == 1 ? [:] : [0: picture]
            }
            let workspace = try await mail.connect(await mail.center(direct: direct))
            let services = workspace.privacy.services(
                for: try mail.message("old", in: workspace), base: ReaderServices())
            @MainActor func load() async -> Int { await services.load([PictureMailbox.source("old")], [:], true).count }
            #expect(await load() == 0)
            await mail.refresh(workspace)
            #expect(attempts.withLock { $0 } == 1)
            #expect(await load() == 1)
            workspace.privacy.leave()
            #expect(await load() == 0)
            #expect(attempts.withLock { $0 } == 2)
        }
    }

    @Test func losingTheWholeCacheNeverReopensOldMail() async throws {
        try await PrivateMail.run { mail in
            await (try await mail.connect(await mail.center())).chooseImages(.background)
            try FileManager.default.removeItem(at: mail.folder)
            for account in await mail.secrets.saved.keys { try await mail.secrets.forget(account) }
            let reopened = try #require(await mail.center().connected[.personal])
            await mail.refresh(reopened)
            #expect(try await mail.outcome("old", in: reopened) == .skipped)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func mailThatArrivesWhileTurningOnIsCovered() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await mail.secrets.hold()
            let enabled = Task { await workspace.chooseImages(.background) }
            await mail.secrets.waitUntilHeld()
            try await mail.mailbox.deliver("during")
            workspace.refreshMail()
            await workspace.connection?.refreshTask?.value
            await mail.secrets.resume()
            await enabled.value
            await workspace.privacy.settle()
            #expect(mail.relay.fetched == [PictureMailbox.source("during")])
        }
    }

    @Test func anAliasAddedBeforeQueuedMailIsReadStillCounts() async throws {
        try await PrivateMail.run { mail in
            await (try await mail.connect(await mail.center())).chooseImages(.background)
            await mail.secrets.hold()
            let center = await mail.center()
            let workspace = try #require(center.connected[.personal])
            await mail.secrets.waitUntilHeld()
            try await mail.mailbox.deliver("shop@example.net")
            workspace.refreshMail()
            await workspace.connection?.refreshTask?.value
            let message = try mail.message("shop@example.net", in: workspace)
            let before = workspace.privacy.noticeKey(for: message)
            try center.setAlias("shop@example.net", for: workspace)
            #expect(workspace.privacy.noticeKey(for: message) != before)
            await mail.secrets.resume()
            await workspace.privacy.settle()
            #expect(try await mail.outcome("shop@example.net", in: workspace) == .heldBack)
            #expect(mail.relay.isIdle)
        }
    }

    @Test func aRelayFailureThatMayHaveLeftIsNeverRepeated() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center())
            await workspace.chooseImages(.background)
            mail.relay.fail(with: URLError(.cannotConnectToHost))
            mail.relay.connect(false)
            try await mail.mailbox.deliver("new")
            await mail.refresh(workspace)
            #expect(try await mail.outcome("new", in: workspace) == .missing)
            mail.relay.connect(true)
            try await Task.sleep(for: .milliseconds(5))
            await mail.refresh(workspace)
            let reopened = try #require(await mail.center().connected[.personal])
            await mail.refresh(reopened)
            #expect(mail.relay.fetched == [PictureMailbox.source("new")])
            #expect(try await mail.outcome("new", in: reopened) == .missing)
        }
    }

    @Test func aPreviewWithoutDirectLoadingNeverOffersIt() async throws {
        try await PrivateMail.run { mail in
            let workspace = try await mail.connect(await mail.center(direct: nil))
            let message = try mail.message("old", in: workspace)
            let services = workspace.privacy.services(for: message, base: ReaderServices())
            #expect(services.access == .never)
            #expect(await services.load([PictureMailbox.source("old")], [:], true).isEmpty)
            let notice = try #require(await workspace.privacy.notice(for: message))
            #expect(notice.outcome == .unavailable)
            #expect(notice.notes.allSatisfy { !$0.contains("IP address") })
        }
    }

    @Test func aDirectLoadIsRememberedWithoutContradictingTheShield() async throws {
        try await PrivateMail.run { mail in
            let picture = ReaderImage(data: try PrivateMail.picture(), mimeType: "image/png")
            let workspace = try await mail.connect(await mail.center(direct: { _, _ in [0: picture] }))
            let message = try mail.message("old", in: workspace)
            let services = workspace.privacy.services(for: message, base: ReaderServices())
            #expect(await services.load([PictureMailbox.source("old")], [:], true).count == 1)
            #expect(try await mail.outcome("old", in: workspace) == .direct)
            await workspace.chooseImages(.background)
            let notice = try #require(await workspace.privacy.notice(for: message))
            #expect(notice.outcome == .skipped)
            #expect(notice.notes.contains { $0.contains("directly earlier") })
            #expect(!notice.title.contains("requested") && !notice.detail.contains("didn’t ask"))
        }
    }

    @Test func accountsKeepSeparateChoices() async throws {
        try await PrivateMail.run { mail in
            let center = await mail.center()
            let personal = try await mail.connect(center)
            let gmail = GmailCredentials(
                address: "work@example.org", client: GmailDesktopClient(clientID: "id", clientSecret: "secret"),
                refreshToken: "token")
            try await center.install(.google(gmail), connect: true)
            let work = try #require(center.connected[.work])
            await personal.chooseImages(.background)
            personal.privacy.cleansLinks = false
            try await mail.mailbox.deliver("new")
            await mail.refresh(work)
            #expect(work.privacy.mode == .ask)
            #expect(work.privacy.cleansLinks)
            #expect(mail.relay.isIdle)
            await mail.refresh(personal)
            #expect(mail.relay.fetched == [PictureMailbox.source("new")])
            #expect(try await mail.outcome("new", in: work) == .blocked)
            let reopened = await mail.center()
            #expect(reopened.connected[.personal]?.privacy.cleansLinks == false)
            #expect(reopened.connected[.work]?.privacy.cleansLinks == true)
        }
    }

    @Test func linksLoseTrackingUnlessTheReaderKeepsIt() throws {
        let privacy = MailPrivacy()
        let message = MailMessage(
            id: 1, sender: "Notes", address: "notes@example.org", timestamp: "Today", body: .plain("Hi"))
        let tracked = try #require(URL(string: "https://example.org/story?id=3&utm_source=letter"))
        let signed = try #require(URL(string: "https://example.org/map?Signature=abc&utm_source=letter"))
        func opened(_ url: URL) -> [String] {
            var opened: [String] = []
            privacy.services(for: message, base: ReaderServices(open: { opened.append($0.absoluteString) })).open(url)
            return opened
        }
        #expect(opened(tracked) == ["https://example.org/story?id=3"])
        #expect(opened(signed) == [signed.absoluteString])
        privacy.cleansLinks = false
        #expect(opened(tracked) == [tracked.absoluteString])
    }
}
