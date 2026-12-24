import Foundation
import MailCore
import Observation

enum FocusLabFolder: Hashable {
    case focus, all, review
    case category(String)

    var title: String {
        switch self {
        case .focus: "Focus"
        case .all: "All Mail"
        case .review: "Review"
        case .category(let name): name
        }
    }

    var symbol: String {
        switch self {
        case .focus: "scope"
        case .all: "tray.full"
        case .review: "checklist"
        case .category: "tag"
        }
    }

    func matches(_ item: FocusItem, reviewing: Set<String>) -> Bool {
        switch self {
        case .focus: item.inFocus
        case .all: true
        case .review: item.inFocus && reviewing.contains(item.message.threadID)
        case .category(let name): item.category == name
        }
    }
}

struct FocusConversation: Identifiable {
    let match: FocusItem
    let items: [FocusItem]
    var id: String { match.message.threadID }
    var inFocus: Bool { items.contains(where: \.inFocus) }
    var settle: FocusAction {
        .settle(id, revisions: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.revision) }))
    }
}

enum FocusLabStep {
    case open, reset, outage, recover
    case deliver(FocusSample)
    case reply(FocusMessage)
    case change(FocusAction)
}

@Observable
final class FocusLabAccount {
    let space: MailSpace
    private let url: URL?
    private var runner: FocusRunner?
    private var priorSelection: (folder: FocusLabFolder, id: String?)?
    private(set) var inbox: FocusInbox
    private(set) var folder = FocusLabFolder.focus
    private(set) var selection: String?
    private(set) var busy = false
    private var simulatedOutage = false
    private(set) var paused = false
    private(set) var problem: String?
    private(set) var notice: String?
    private(set) var arrived: FocusItem?

    init(space: MailSpace, url: URL? = nil) {
        self.space = space
        self.url = url
        inbox = FocusInbox(categories: [
            "Jobs", space == .work ? "Projects" : "Family", "Travel", "Receipts", "Reading",
        ])
    }

    var rows: [FocusConversation] {
        let threads = Dictionary(grouping: inbox.items, by: \.message.threadID)
        let reviewing = folder == .review ? Set(inbox.offer?.threadIDs ?? []) : []
        var seen: Set<String> = []
        return inbox.items.compactMap { item in
            let id = item.message.threadID
            guard folder.matches(item, reviewing: reviewing), seen.insert(id).inserted else { return nil }
            return FocusConversation(match: item, items: threads[id] ?? [item])
        }
    }

    var selected: FocusConversation? { rows.first { $0.id == selection } }

    func count(_ folder: FocusLabFolder) -> Int {
        let reviewing = folder == .review ? Set(inbox.offer?.threadIDs ?? []) : []
        return Set(inbox.items.filter { folder.matches($0, reviewing: reviewing) }.map(\.message.threadID)).count
    }

    func show(_ folder: FocusLabFolder, thread: String? = nil) {
        self.folder = folder
        selection = thread ?? selection
        restoreSelection()
    }

    func select(_ id: String?) {
        guard let id, rows.contains(where: { $0.id == id }) else { return }
        selection = id
    }

    private func restoreSelection(near index: Int = 0) {
        if folder == .review && inbox.offer == nil { folder = .focus }
        if case .category(let name) = folder, !inbox.categories.contains(name) { folder = .all }
        let conversations = rows
        if conversations.contains(where: { $0.id == selection }) { return }
        selection = conversations.indices.contains(index) ? conversations[index].id : conversations.last?.id
    }

    func run(_ step: FocusLabStep) {
        Task { await perform(step) }
    }

    func perform(_ step: FocusLabStep) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        notice = nil
        arrived = nil
        let index = rows.firstIndex { $0.id == selection } ?? 0
        do {
            if case .reset = step, runner == nil, let url {
                try FocusRunner.replaceUnreadableSamples(url: url, space: space, categories: inbox.categories)
            }
            let runner = try self.runner ?? FocusRunner(url: url, space: space, categories: inbox.categories)
            self.runner = runner
            try await execute(step, on: runner)
        } catch is DecodingError {
            problem = "This version can’t read the saved samples. Reset \(space.rawValue) to start over."
        } catch {
            if let runner { inbox = await runner.snapshot() }
            problem = "Couldn’t update \(space.rawValue) sample mail. Check your storage and try again."
        }
        paused = simulatedOutage || inbox.items.contains { $0.failure != nil && inbox.request(for: $0.id) != nil }
        if case .recover = step, !paused, inbox.offer == nil, problem == nil {
            notice = "Sorting is back. Everything in Focus stayed in place."
        }
        restoreSelection(near: index)
    }

    private func execute(_ step: FocusLabStep, on runner: FocusRunner) async throws {
        switch step {
        case .open:
            inbox = await runner.snapshot()
            if inbox.items.isEmpty { try await seed(runner) }
        case .reset:
            _ = try await runner.reset()
            priorSelection = nil
            selection = nil
            folder = .focus
            simulatedOutage = false
            try await seed(runner)
        case .outage:
            inbox = try await runner.ingest(
                FocusSample.outage.map { $0.message() }, using: FocusSample.Sorter(paused: true))
            simulatedOutage = true
        case .recover:
            inbox = try await runner.recover(using: FocusSample.Sorter())
            simulatedOutage = false
        case .deliver(let sample):
            try await deliver(sample.message(), on: runner)
        case .reply(let message):
            let reply = FocusSample.reply.message(thread: message.threadID, subject: "Re: \(message.subject)")
            try await deliver(reply, on: runner)
        case .change(let action):
            let updated = try await runner.apply(action)
            record(action, updated: updated)
            inbox = updated
        }
    }

    private func seed(_ runner: FocusRunner) async throws {
        inbox = try await runner.ingest(FocusSample.seed(for: space), using: FocusSample.Sorter())
    }

    private func deliver(_ message: FocusMessage, on runner: FocusRunner) async throws {
        inbox = try await runner.ingest([message], using: FocusSample.Sorter(paused: paused))
        arrived = inbox.items.first { $0.id == message.id }
    }

    private func record(_ action: FocusAction, updated: FocusInbox) {
        if action == .undo {
            if let priorSelection {
                folder = priorSelection.folder
                selection = priorSelection.id
            }
            priorSelection = nil
            notice = "Undone"
            return
        }
        if case .remind = action {
            notice = "Reminder due. The conversation is in Focus."
            return
        }
        if updated.canUndo, updated != inbox {
            switch action {
            case .addCategory, .addRule, .deleteRule: priorSelection = nil
            default: priorSelection = (folder, selection)
            }
        }
        if case .cleanup(let offer) = action {
            let original = Set(inbox.items.filter(\.inFocus).map(\.message.threadID)).intersection(offer.threadIDs)
            let remaining = Set(updated.items.filter(\.inFocus).map(\.message.threadID))
            let kept = original.intersection(remaining).count
            let removed = original.count - kept
            notice = "\(removed) removed from Focus." + (kept > 0 ? " \(kept) changed and stayed." : "")
        } else {
            describe(action, updated: updated)
        }
    }

    private func describe(_ action: FocusAction, updated: FocusInbox) {
        switch action {
        case .dismiss: notice = "Kept the conversations in Focus."
        case .settle: notice = "Conversation settled. This doesn’t change how similar mail is sorted."
        case .setFocus(let id, let include):
            if !include, let item = updated.items.first(where: { $0.id == id }),
                updated.items.contains(where: { $0.message.threadID == item.message.threadID && $0.inFocus })
            {
                notice = "Removed this message. Another message keeps the conversation in Focus. Settle to finish it."
                return
            }
            let result = include ? "Kept in Focus." : "Removed from Focus."
            notice = "\(result) The sample sorter will use this example for similar mail."
        case .setCategory(let id, _):
            notice =
                inbox.items.first { $0.id == id }?.reason == .fallback
                ? "Category updated. This message stays in Focus."
                : "Category updated. Focus hasn’t changed."
        case .addCategory(let name): notice = "Added \(name) to \(space.rawValue)."
        case .addRule: notice = "Rule saved for future mail in \(space.rawValue)."
        case .deleteRule: notice = "Rule removed. Earlier decisions haven’t changed."
        case .undo, .cleanup, .remind: break
        }
    }
}
