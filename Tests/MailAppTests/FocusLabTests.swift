import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct FocusLabTests {
    @Test func labLaunchIsIsolatedIfTheMarkerIsMissing() {
        #expect(!Launch.isFocusLab(arguments: ["Delight"], identifier: nil, bundleName: "Delight.app", marked: false))
        #expect(Launch.isFocusLab(arguments: ["--focus-lab"], identifier: nil, bundleName: "", marked: false))
        #expect(Launch.isFocusLab(arguments: [], identifier: nil, bundleName: "Focus Lab.app", marked: false))
        #expect(Launch.isFocusLab(arguments: [], identifier: nil, bundleName: "", marked: true))
        #expect(
            Launch.isFocusLab(
                arguments: [], identifier: "com.jkufa.FocusLab.development", bundleName: "Other.app", marked: false))
    }

    @Test func removalExplainsRemainingMessagesAndRuleUndoKeepsNavigation() async throws {
        let account = FocusLabAccount(space: .work)
        await account.perform(.open)
        let original = try #require(account.selected?.match)
        await account.perform(.reply(original.message))
        let reply = try #require(account.arrived)
        await account.perform(.change(.setFocus(reply.id, false)))
        #expect(account.selected?.match.id == original.id)
        #expect(account.notice?.contains("Another message") == true)
        let rule = FocusRule(address: original.message.address, include: true)
        await account.perform(.change(.addRule(rule)))
        account.show(.category("Travel"))
        let flight = account.selection
        await account.perform(.change(.undo))
        #expect(account.inbox.rules.isEmpty)
        #expect(account.folder == .category("Travel"))
        #expect(account.selection == flight)
    }

    @Test func recategorizingDuringOutageClearsTheErrorAndKeepsTheMessage() async throws {
        let account = FocusLabAccount(space: .work)
        await account.perform(.open)
        await account.perform(.outage)
        let first = try #require(account.rows.first?.match)
        await account.perform(.change(.setCategory(first.id, "Reading")))
        #expect(account.notice?.contains("stays in Focus") == true)
        await account.perform(.recover)
        let updated = try #require(account.inbox.items.first { $0.id == first.id })
        #expect(updated.failure == nil)
        #expect(updated.inFocus)
        #expect(updated.category == "Reading")
        #expect(account.inbox.offer?.threadIDs.contains(first.message.threadID) == false)
    }

    @Test func unreadableSamplesNeedAnExplicitResetOfOnlyThatSpace() async throws {
        let directory = URL.currentDirectory().appending(path: ".build/\(UUID().uuidString)")
        let url = directory.appending(path: "sample.sqlite")
        let database = try MailDatabase(url: url)
        try database.put("incompatible", in: .work, category: "focus-sample", key: "inbox")
        let personal = FocusLabAccount(space: .personal, url: url)
        await personal.perform(.open)
        let work = FocusLabAccount(space: .work, url: url)
        await work.perform(.open)
        #expect(work.problem != nil)
        #expect(work.inbox.items.isEmpty)
        let original = try database.records(String.self, in: .work, category: "focus-sample", key: "inbox")
        #expect(original == ["incompatible"])
        await work.perform(.reset)
        #expect(work.problem == nil)
        #expect(!work.rows.isEmpty)
        let restored = FocusLabAccount(space: .personal, url: url)
        await restored.perform(.open)
        #expect(restored.inbox == personal.inbox)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func categoryOpensItsOwnMessageAndKeepsTheOtherReplyInContext() async throws {
        let account = FocusLabAccount(space: .work)
        await account.perform(.open)
        #expect(account.problem == nil)
        #expect(account.selected?.match.message.kind == FocusSample.interview.rawValue)
        #expect(account.count(.all) == account.inbox.items.count - 1)
        account.show(.category("Receipts"))
        let ticket = try #require(account.selected)
        #expect(ticket.items.count == 2)
        #expect(ticket.inFocus)
        #expect(!ticket.match.inFocus)
        #expect(ticket.match.message.kind == FocusSample.ticket.rawValue)
        account.show(.focus)
        #expect(account.selection == ticket.id)
        #expect(account.selected?.match.message.kind == FocusSample.change.rawValue)
        await account.perform(.change(.settle(ticket.id)))
        #expect(account.selection != ticket.id)
        #expect(account.count(.category("Receipts")) == 1)
        await account.perform(.change(.undo))
        #expect(account.selection == ticket.id)
        #expect(account.selected?.match.inFocus == true)
    }

    @Test func correctionsAndExplicitRulesAffectFutureSamplesOnlyInThisSpace() async throws {
        let work = FocusLabAccount(space: .work)
        let personal = FocusLabAccount(space: .personal)
        await work.perform(.open)
        await personal.perform(.open)
        let interview = try #require(work.selected?.match)
        work.show(.category("Jobs"))
        let digest = try #require(work.rows.last?.match)
        #expect(interview.message.address == digest.message.address)
        #expect(!digest.inFocus)
        work.select(digest.message.threadID)
        await work.perform(.change(.addCategory("Opportunities")))
        await work.perform(.change(.setCategory(digest.id, "Opportunities")))
        #expect(!work.inbox.items.contains { $0.id == digest.id && $0.inFocus })
        await work.perform(.change(.setFocus(digest.id, true)))
        await work.perform(.deliver(.digest))
        #expect(work.arrived?.category == "Opportunities")
        #expect(work.arrived?.inFocus == true)
        #expect(work.arrived?.learnedCategory == "Opportunities")
        #expect(work.arrived?.learnedFocus == true)
        let rule = FocusRule(address: digest.message.address, kind: digest.message.kind, include: false)
        await work.perform(.change(.addRule(rule)))
        await work.perform(.deliver(.digest))
        #expect(work.arrived?.reason == .rule)
        #expect(work.arrived?.inFocus == false)
        #expect(work.arrived?.learnedFocus == nil)
        #expect(work.inbox.items.contains { $0.id == digest.id && $0.inFocus })
        await work.perform(.deliver(.interview))
        #expect(work.arrived?.inFocus == true)
        #expect(work.arrived?.category == "Jobs")
        await personal.perform(.deliver(.digest))
        #expect(personal.arrived?.category == "Jobs")
        #expect(personal.arrived?.reason == .model)
        let original = personal.inbox
        await work.perform(.reset)
        #expect(work.inbox.rules.isEmpty)
        #expect(!work.inbox.categories.contains("Opportunities"))
        #expect(personal.inbox == original)
    }

    @Test func outageReviewProtectsNewRepliesAndAllowsUndoOrDismissal() async throws {
        let account = FocusLabAccount(space: .work)
        await account.perform(.open)
        let initial = account.selection
        let count = account.rows.count
        await account.perform(.outage)
        #expect(account.paused)
        #expect(account.rows.count == count + 4)
        #expect(account.selection == initial)
        await account.perform(.recover)
        #expect(!account.paused)
        #expect(account.rows.count == count + 4)
        let offer = try #require(account.inbox.offer)
        account.show(.review)
        #expect(account.rows.count == 3)
        let reviewed = try #require(account.selected)
        await account.perform(.reply(reviewed.match.message))
        #expect(account.rows.count == 2)
        #expect(account.selection != reviewed.id)
        await account.perform(.change(.cleanup(offer)))
        #expect(account.folder == .focus)
        #expect(account.rows.count == count + 2)
        #expect(account.rows.contains { $0.id == reviewed.id && $0.match.message.kind == FocusSample.reply.rawValue })
        #expect(account.notice == "2 removed from Focus. 1 changed and stayed.")
        await account.perform(.change(.undo))
        #expect(account.folder == .review)
        #expect(account.rows.count == 2)
        let updated = try #require(account.inbox.offer)
        await account.perform(.change(.dismiss(updated)))
        #expect(account.inbox.offer == nil)
        #expect(account.rows.count == count + 4)
    }

    @Test func reopeningAfterAnInterruptionPreservesCorrectionsAndOffers() async throws {
        let directory = URL.currentDirectory().appending(path: ".build/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "sample.sqlite")
        do {
            let original = FocusLabAccount(space: .work, url: url)
            await original.perform(.open)
            original.show(.category("Jobs"))
            let selection = original.selection
            await original.perform(.outage)
            #expect(original.selection == selection)
            #expect(original.folder == .category("Jobs"))
            #expect(original.rows.allSatisfy { $0.match.failure == nil })
            original.show(.focus)
            let keep = try #require(original.rows.first?.match)
            #expect(keep.failure == .offline)
            await original.perform(.change(.setFocus(keep.id, true)))
        }
        do {
            let restored = FocusLabAccount(space: .work, url: url)
            await restored.perform(.open)
            #expect(restored.paused)
            await restored.perform(.recover)
            #expect(restored.inbox.offer?.threadIDs.count == 2)
            #expect(restored.rows.first?.match.reason == .manual)
        }
        do {
            let restored = FocusLabAccount(space: .work, url: url)
            await restored.perform(.open)
            #expect(!restored.paused)
            restored.show(.review)
            #expect(restored.rows.count == 2)
        }
        try FileManager.default.removeItem(at: directory)
    }

    @Test func opensDirectlyIntoSampleFocus() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 1220, height: 780)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        let host = NSHostingView(rootView: FocusLab())
        window.contentView = host
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            if let table = conversations(in: host), table.numberOfRows == 5, table.selectedRow == 0 {
                #expect(!window.isVisible)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        Issue.record("The sample Focus inbox didn’t appear with its first conversation selected.")
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func offscreenMailbox(_ scheme: ColorScheme) async throws {
        _ = NSApplication.shared
        let account = FocusLabAccount(space: .work)
        await account.perform(.open)
        if scheme == .dark {
            await account.perform(.outage)
            await account.perform(.recover)
            account.show(.review)
        }
        let frame =
            scheme == .light
            ? NSRect(x: 0, y: 0, width: 1220, height: 780) : NSRect(x: 0, y: 0, width: 1000, height: 640)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        let host = NSHostingView(rootView: FocusLabContent(account: account, space: .constant(.work)))
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(!window.isVisible)
        let table = try #require(conversations(in: host))
        #expect(table.numberOfRows == account.rows.count)
        #expect(table.selectedRow == 0)
        #expect(host.bounds.size == frame.size)
        func checkList() async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                host.needsLayout = true
                host.layoutSubtreeIfNeeded()
                if table.numberOfRows == account.rows.count && table.selectedRow == 1 { return }
                try await Task.sleep(for: .milliseconds(10))
            } while ContinuousClock.now < deadline
            #expect(table.numberOfRows == account.rows.count)
            #expect(table.selectedRow == 1)
        }
        let next = account.rows[1]
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        await Task.yield()
        #expect(account.selected?.id == next.id)
        await account.perform(.change(next.settle))
        try await checkList()
        let undo = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                isARepeat: false, keyCode: 6))
        try #require(window.performKeyEquivalent(with: undo))
        let deadline = ContinuousClock.now + .seconds(2)
        while account.inbox.canUndo && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!account.inbox.canUndo)
        try await checkList()
        #expect(account.selected?.id == next.id)
    }

    private func conversations(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.conversations(in: $0) }.first
    }
}
