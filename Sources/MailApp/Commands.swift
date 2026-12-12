import MailCore

extension Mailbox {
    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .unread: "envelope.badge"
        case .conversations: "bubble.left.and.bubble.right"
        case .newsletters: "newspaper"
        case .archive: "archivebox"
        case .projects, .receipts: "folder"
        }
    }
}

extension MailSpace {
    var symbol: String { self == .work ? "briefcase" : "person.crop.circle" }
}

enum MailCommand: Identifiable, Hashable {
    case open, next, previous, density, sidebar, samples
    case compose, reply, replyAll, archive, undo, move, fold, schedule
    case space(MailSpace)
    case file(Mailbox)
    case resume(DraftEditor.ID)
    case later, tomorrow, failure

    var id: Self { self }

    var label: String {
        switch self {
        case .next: "Next thread"
        case .previous: "Previous thread"
        case .compose: "New message"
        case .replyAll: "Reply all"
        case .archive: "Archive"
        case .undo: "Undo filing"
        case .move: "Move to folder…"
        case .file(let folder): folder.rawValue
        case .fold: "Fold draft"
        case .schedule: "Send later…"
        case .later: "In one hour"
        case .failure: "Simulate scheduling failure"
        default: ""
        }
    }

    var shortcut: String {
        switch self {
        case .open: "↩"
        case .next: "J"
        case .previous: "K"
        case .density: "⌘⇧D"
        case .sidebar: "⌘⌥S"
        case .samples: "⌘⇧L"
        case .compose: "⌘N"
        case .reply: "⌘R"
        case .replyAll: "⌘⇧R"
        case .archive: "E"
        case .undo: "⌘Z"
        case .move: "V"
        case .space(let space): space == .work ? "⌘1" : "⌘2"
        case .fold: "Esc"
        case .schedule: "⌘⇧S"
        default: ""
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
        case .compose: "square.and.pencil"
        case .reply: "arrowshape.turn.up.left"
        case .replyAll: "arrowshape.turn.up.left.2"
        case .archive: "archivebox"
        case .undo: "arrow.uturn.backward"
        case .move: "folder"
        case .space(let space): space.symbol
        case .file(let folder): folder.symbol
        case .fold: "chevron.down"
        case .resume: "pencil"
        case .schedule, .later, .tomorrow: "clock"
        case .failure: "exclamationmark.triangle"
        }
    }
}
