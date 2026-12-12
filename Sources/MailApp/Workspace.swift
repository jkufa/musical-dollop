import Foundation
import MailCore

enum Mailbox: String, CaseIterable, Identifiable {
    case inbox = "Inbox"
    case unread = "Unread"
    case conversations = "Conversations"
    case newsletters = "Newsletters"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .unread: "envelope.badge"
        case .conversations: "bubble.left.and.bubble.right"
        case .newsletters: "newspaper"
        }
    }

    func includes(_ thread: MailThread) -> Bool {
        switch self {
        case .inbox: true
        case .unread: thread.unread
        case .conversations: thread.messages.count > 1
        case .newsletters:
            if case .html = thread.latest.body { true } else { false }
        }
    }
}

enum MailCommand: String, CaseIterable, Identifiable {
    case open, next, previous, density, sidebar, samples

    var id: Self { self }

    var shortcut: String {
        switch self {
        case .open: "↩"
        case .next: "J"
        case .previous: "K"
        case .density: "⌘⇧D"
        case .sidebar: "⌘⌥S"
        case .samples: "⌘⇧L"
        }
    }

    var symbol: String {
        switch self {
        case .open: "rectangle.expand.vertical"
        case .next: "chevron.down"
        case .previous: "chevron.up"
        case .density: "line.3.horizontal.decrease"
        case .sidebar: "sidebar.left"
        case .samples: "tray.2"
        }
    }
}

@Observable
final class Workspace {
    private(set) var inbox: Inbox
    private(set) var mailbox = Mailbox.inbox
    private(set) var largeSample = false
    private(set) var reading = false
    private(set) var sidebar = true
    private(set) var density = Density.comfortable
    private(set) var palette = false
    var query = "" {
        didSet { highlight = 0 }
    }
    var highlight = 0
    private var threads: [MailThread]

    init(threads: [MailThread] = SampleMail.inbox(count: 12)) {
        self.threads = threads
        inbox = Inbox(threads: threads)
    }

    func choose(_ folder: Mailbox) {
        guard mailbox != folder else { return }
        mailbox = folder
        inbox = Inbox(threads: threads.filter { folder.includes($0) })
    }

    func select(_ identifier: Int) {
        inbox.select(id: identifier)
    }

    func title(for command: MailCommand) -> String {
        switch command {
        case .open: reading ? "Back to list" : "Open thread"
        case .next: "Next thread"
        case .previous: "Previous thread"
        case .density: density == .comfortable ? "Use compact rows" : "Use comfortable rows"
        case .sidebar: sidebar ? "Hide sidebar" : "Show sidebar"
        case .samples: largeSample ? "Restore sample inbox" : "Load 10,000 threads"
        }
    }

    func enabled(_ command: MailCommand) -> Bool {
        switch command {
        case .open: inbox.selected != nil
        case .previous: (inbox.selectedIndex ?? 0) > 0
        case .next: (inbox.selectedIndex ?? 0) < inbox.threads.count - 1
        case .sidebar, .density, .samples: !reading
        }
    }

    func run(_ command: MailCommand) {
        guard enabled(command) else { return }
        if palette { togglePalette() }
        switch command {
        case .open: reading.toggle()
        case .next: inbox.move(by: 1)
        case .previous: inbox.move(by: -1)
        case .density: density = density == .compact ? .comfortable : .compact
        case .sidebar: sidebar.toggle()
        case .samples:
            let selected = inbox.selected?.id
            largeSample.toggle()
            threads = SampleMail.inbox(count: largeSample ? 10_000 : 12)
            inbox = Inbox(threads: threads.filter { mailbox.includes($0) })
            if let selected { inbox.select(id: selected) }
        }
    }

    var results: [MailCommand] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return MailCommand.allCases.filter { command in
            enabled(command) && (term.isEmpty || title(for: command).localizedCaseInsensitiveContains(term))
        }
    }

    func togglePalette() {
        palette.toggle()
        query = ""
    }

    func moveHighlight(by delta: Int) {
        highlight = max(0, min(highlight + delta, results.count - 1))
    }

    func confirm() {
        if !palette {
            run(.open)
        } else if results.indices.contains(highlight) {
            run(results[highlight])
        }
    }
}
