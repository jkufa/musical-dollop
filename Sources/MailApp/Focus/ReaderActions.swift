import MailCore
import SwiftUI

extension Workspace {
    func replyDraft(for message: MailMessage, in thread: MailThread) -> DraftEditor? {
        guard let first = library.firstDraft(in: space, thread: thread.id) else { return nil }
        if first.draft.replies(to: message, in: thread) { return first }
        return drafts.first { $0.threadID == thread.id && $0.draft.replies(to: message, in: thread) }
    }

    func reply(to message: MailMessage, threadID: Int, in source: MailSpace, all: Bool = false) {
        guard space == source, enabled(.reply), !sheetPresented, !palette,
            let thread = inbox.selected, thread.id == threadID, thread.messages.contains(message)
        else { return }
        if let saved = replyDraft(for: message, in: thread) {
            guard !all else { return }
            run(.resume(saved.id))
            return
        }
        guard !all || canReplyAll(to: message),
            let draft = newDraft(replyingTo: thread, message: message, all: all)
        else { return }
        clearNotice()
        session.editor = library.start(draft)
    }
}

struct ReaderActions: View {
    let workspace: Workspace
    let thread: MailThread
    let message: MailMessage
    let jev: JevMessageActions?
    let reveal: () -> Void

    var body: some View {
        let space = workspace.space
        let saved = workspace.replyDraft(for: message, in: thread)
        let address = saved?.draft.recipient ?? workspace.replyRecipient(for: message)
        let action = saved == nil ? "Reply" : "Resume Reply"
        Group {
            Button {
                workspace.reply(to: message, threadID: thread.id, in: space)
            } label: {
                Text(verbatim: address.isEmpty ? action : "\(action) to \(address)")
            }
            if saved == nil && workspace.canReplyAll(to: message) {
                Button("Reply All") {
                    workspace.reply(to: message, threadID: thread.id, in: space, all: true)
                }
            }
        }
        .disabled(!workspace.enabled(.reply))
        if workspace.session.mail.canChangeFocus(thread: thread.id, message: message) {
            Divider()
            MessageFocusAction(workspace: workspace, threadID: thread.id, messageID: message.id)
        }
        if let jev, let title = jev.requestTitle {
            Divider()
            Button(title, systemImage: "sparkles") {
                reveal()
                jev.ask()
            }
        }
    }
}

struct AskDelightButton: View {
    let workspace: Workspace
    let onAsk: () -> Void

    var body: some View {
        if workspace.jevSettings?.enabledSince != nil {
            let jev = JevMessageActions(previewIn: workspace)
            let title = jev?.requestTitle
            let name = title ?? "Ask Delight"
            Button {
                jev?.ask()
                onAsk()
            } label: {
                Label(name, systemImage: "sparkles")
                    .labelStyle(.iconOnly)
                    .frame(width: 23, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled(title == nil)
            .help(help(name))
        }
    }

    private func help(_ name: String) -> String {
        let menu = "\(MailCommand.suggestions.shortcut) opens the suggestions menu"
        guard let thread = workspace.inbox.selected else { return "\(name)\n\(menu)" }
        let message = workspace.session.mail.focusRow(for: thread).message
        return "\(name) about the email from \(message.sender), \(message.timestamp)\n\(menu)"
    }
}

struct JevMessageActions {
    let state: JevState
    let ask: () -> Void
    let review: (UUID, JevField, Bool) -> Void

    var requestTitle: String? {
        switch state {
        case .ready: "Ask Delight"
        case .unchanged, .failed: "Ask Delight Again"
        case .requesting, .suggested: nil
        }
    }

    static func isRepeatedClick(_ event: NSEvent? = NSApp?.currentEvent) -> Bool {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount > 1
    }

    func decide(_ field: JevField, approve: Bool, event: NSEvent? = NSApp?.currentEvent) {
        guard case .suggested(let id, let suggestion) = state, !Self.isRepeatedClick(event) else { return }
        guard field == .category ? suggestion.category != nil : suggestion.removeFromFocus else { return }
        review(id, field, approve)
    }
}

extension JevMessageActions {
    init?(previewIn workspace: Workspace) {
        guard let thread = workspace.inbox.selected else { return nil }
        let message = workspace.session.mail.focusRow(for: thread).message
        self.init(workspace: workspace, target: MailTarget(thread: thread.id, message: message.id))
    }

    init?(workspace: Workspace?, target: MailTarget) {
        guard let workspace, workspace.editor == nil, let state = workspace.jevState(for: target) else { return nil }
        self.init(
            state: state,
            ask: {
                guard workspace.jevState(for: target) == state else { return }
                workspace.askJev(target)
            },
            review: { id, field, approve in
                workspace.reviewJev(target, id: id, field: field, approve: approve)
            })
    }
}
