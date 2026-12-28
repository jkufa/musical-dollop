import Foundation
import MailCore

extension Mailbox {
    var displayName: String {
        switch self {
        case .inbox: "Focus"
        case .receipts: "Shopping"
        default: rawValue
        }
    }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .allMail: "tray.full"
        case .category: "tag"
        case .unread: "envelope.badge"
        case .conversations: "bubble.left.and.bubble.right"
        case .newsletters: "newspaper"
        case .drafts: "pencil"
        case .outbox: "tray.and.arrow.up"
        case .reminders: "bell"
        case .settled: "checkmark.circle"
        case .projects, .receipts: "folder"
        }
    }
}

extension MailSpace {
    var symbol: String { self == .work ? "briefcase" : "person.crop.circle" }
}

enum MailCommand: Identifiable, Hashable {
    case zen, next, previous, density, sidebar, samples
    case compose, reply, replyAll, settle, undo, undoSend, move, toggleFocus, fold, schedule
    case search, jump, guide, nextSection, previousSection
    case suggestions, rule
    case suggestion(SuggestionAction, session: UUID)
    case section(Mailbox)
    case category(String)
    case categorize(String?)
    case space(MailSpace)
    case file(Mailbox)
    case resume(DraftEditor.ID)
    case recall(DraftEditor.ID)
    case later, tomorrow, failure, snooze, followUp

    var id: Self { self }

    var label: String {
        switch self {
        case .next: "Next thread"
        case .previous: "Previous thread"
        case .compose: "New message"
        case .search: "Search mail"
        case .jump: "Jump to section…"
        case .guide: "Command guide"
        case .section(let folder), .file(let folder): folder.displayName
        case .category(let name): name
        case .categorize(let name): name ?? "Uncategorized"
        case .nextSection: "Next section"
        case .previousSection: "Previous section"
        case .replyAll: "Reply all"
        case .settle: "Settle"
        case .undo: "Undo filing"
        case .undoSend: "Undo Send"
        case .move: "Change category…"
        case .toggleFocus: "Toggle Focus"
        case .suggestions: "Delight suggestions…"
        case .rule: "Create Rule…"
        case .suggestion(let action, _): action.label
        case .fold: "Fold draft"
        case .schedule: "Send later…"
        case .snooze: "Snooze…"
        case .followUp: "Remind me to follow up…"
        case .later: "In one hour"
        case .failure: "Simulate scheduling failure"
        default: ""
        }
    }

    var shortcut: String {
        switch self {
        case .zen: "⌥⌘Z"
        case .search: "⌘F"
        case .jump: "⌘J"
        case .guide: "⌘/"
        case .nextSection: "⌃⇥"
        case .previousSection: "⌃⇧⇥"
        case .next: "J"
        case .previous: "K"
        case .density: "⇧⌘D"
        case .sidebar: "⌥⌘S"
        case .samples: "⇧⌘L"
        case .compose: "⌘N"
        case .reply: "⌘R"
        case .replyAll: "⇧⌘R"
        case .settle: "E"
        case .undo: "⌘Z"
        case .undoSend: "⌥⌘U"
        case .move: "V"
        case .toggleFocus: "⇧⌘F"
        case .suggestions: "⇧⌘A"
        case .space(let space): space == .work ? "⌘1" : "⌘2"
        case .fold: "Esc"
        case .schedule: "⇧⌘S"
        default: ""
        }
    }

    static func letterCommand(for key: String) -> MailCommand? {
        guard key.count == 1 else { return nil }
        return [MailCommand.move, .settle, .next, .previous].first { $0.shortcut == key.uppercased() }
    }

    var paletteHint: String {
        switch self {
        case .move, .settle, .next, .previous: shortcut + " ↩"
        case .undo, .fold: ""
        default: shortcut
        }
    }

    var symbol: String {
        switch self {
        case .zen: "viewfinder"
        case .section(let folder): folder.symbol
        case .guide: "keyboard"
        case .search: "magnifyingglass"
        case .jump: "arrow.turn.down.right"
        case .nextSection: "arrow.down"
        case .previousSection: "arrow.up"
        case .next: "chevron.down"
        case .previous: "chevron.up"
        case .density: "line.3.horizontal.decrease"
        case .sidebar: "sidebar.left"
        case .samples: "tray.2"
        case .compose: "square.and.pencil"
        case .reply: "arrowshape.turn.up.left"
        case .replyAll: "arrowshape.turn.up.left.2"
        case .settle: "checkmark.circle"
        case .undo: "arrow.uturn.backward"
        case .undoSend, .recall: "arrow.uturn.backward.circle"
        case .move, .category, .categorize: "tag"
        case .toggleFocus: "scope"
        case .suggestions: "sparkles"
        case .rule: "slider.horizontal.3"
        case .suggestion(let action, _): action.symbol
        case .space(let space): space.symbol
        case .file(let folder): folder.symbol
        case .fold: "chevron.down"
        case .resume: "pencil"
        case .snooze: "moon"
        case .followUp: "bell"
        case .schedule, .later, .tomorrow: "clock"
        case .failure: "exclamationmark.triangle"
        }
    }
}
