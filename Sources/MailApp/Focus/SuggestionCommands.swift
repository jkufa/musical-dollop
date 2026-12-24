import Foundation
import MailCore

enum SuggestionAction: Hashable {
    case ask(again: Bool)
    case categorize(String)
    case dismissCategory
    case removeFromFocus, dismissFocus

    var label: String {
        switch self {
        case .ask(let again): again ? "Ask Delight Again" : "Ask Delight"
        case .categorize(let name): "Categorize as " + name
        case .dismissCategory: "Dismiss category suggestion"
        case .removeFromFocus: "Remove this message from Focus"
        case .dismissFocus: "Dismiss Focus suggestion"
        }
    }

    var symbol: String {
        switch self {
        case .ask: "sparkles"
        case .categorize: "tag"
        case .removeFromFocus: "scope"
        case .dismissCategory, .dismissFocus: "xmark"
        }
    }
}

struct SuggestionPreview: Equatable {
    private struct Context: Equatable {
        let consent: Date
        let selection: MailTarget?
        let mailbox: Mailbox
        let category: String?
        let search: String
    }

    let target: MailTarget
    let state: JevState
    let request: UUID?
    let sender: String
    let subject: String
    let timestamp: String
    let otherSuggestion: Bool
    private let context: Context

    init?(_ workspace: Workspace, target pinned: MailTarget? = nil) {
        guard let consent = workspace.jevSettings?.enabledSince, workspace.accounts?.current === workspace,
            workspace.editor == nil, !workspace.sheetPresented, !workspace.mailbox.isCollection
        else { return nil }
        let mail = workspace.session.mail
        let selection = workspace.inbox.selected.map { thread in
            MailTarget(thread: thread.id, message: mail.focusRow(for: thread).message.id)
        }
        context = Context(
            consent: consent, selection: selection, mailbox: workspace.mailbox, category: mail.selectedCategory,
            search: mail.search)
        guard let target = pinned ?? selection, let thread = mail.thread(target.thread),
            let message = thread.messages.first(where: { $0.id == target.message }),
            let state = workspace.jevState(for: target)
        else { return nil }
        self.target = target
        self.state = state
        request = workspace.jevRequest(for: target)
        sender = message.sender
        subject = message.subject ?? thread.subject
        timestamp = message.timestamp
        otherSuggestion = state == .ready && thread.messages.count > 1 && workspace.hasJevSuggestion(in: thread)
    }

    var asksOnReturn: Bool { state == .ready && !otherSuggestion }

    var requiresSelection: Bool { !actions.isEmpty && !asksOnReturn }

    var notice: String? {
        if otherSuggestion { return "Review the suggestion for another email in the conversation." }
        switch state {
        case .failed(let reason): return reason
        case .unchanged: return "Delight has no suggestions for this email."
        default: return nil
        }
    }

    var announcement: String? {
        switch state {
        case .ready, .failed, .unchanged: return notice
        case .requesting: return "Asking Delight…"
        case .suggested(_, let change):
            let category = change.category.map(SuggestionAction.categorize)
            let focus = change.removeFromFocus ? SuggestionAction.removeFromFocus : nil
            return "Delight suggests " + [category, focus].compactMap { $0?.label }.joined(separator: ". ")
        }
    }

    var actions: [SuggestionAction] {
        switch state {
        case .ready: return [.ask(again: false)]
        case .failed, .unchanged: return [.ask(again: true)]
        case .requesting: return []
        case .suggested(_, let change):
            let category: [SuggestionAction] = change.category.map { [.categorize($0), .dismissCategory] } ?? []
            return category + (change.removeFromFocus ? [.removeFromFocus, .dismissFocus] : [])
        }
    }

    func updated(after id: UUID, for resolved: MailTarget, in workspace: Workspace) -> SuggestionPreview? {
        guard resolved.thread == target.thread,
            let next = SuggestionPreview(workspace, target: target), next.context == context
        else { return nil }
        if request == id { return next }
        guard resolved != target, asksOnReturn, next.otherSuggestion else { return nil }
        return next
    }

    func remaining(in workspace: Workspace) -> SuggestionPreview? {
        guard case .suggested(let id, let change) = state, change.category != nil, change.removeFromFocus,
            let next = SuggestionPreview(workspace, target: target), next.context.consent == context.consent,
            case .suggested(id, let remaining) = next.state, remaining != change
        else { return nil }
        return next
    }
}
