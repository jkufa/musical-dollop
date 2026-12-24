import Foundation
import MailCore

extension Workspace {
    var jevSettings: JevSettings? { jev?.settings }
    var jevProblem: String? { jev?.problem }

    private var activeReview: JevReview? {
        guard let jev, jev.settings.enabledSince != nil, let connection, !connection.disconnected,
            connection.identity.space == space
        else { return nil }
        return jev
    }

    func jevState(for target: MailTarget) -> JevState? {
        activeReview?.state(target, in: self)
    }

    func jevRequest(for target: MailTarget) -> UUID? {
        activeReview?.request(for: target)
    }

    func hasJevSuggestion(in thread: MailThread, includingLatest: Bool = true) -> Bool {
        guard let review = activeReview else { return false }
        return thread.messages.dropLast(includingLatest ? 0 : 1).contains { message in
            review.suggestion(MailTarget(thread: thread.id, message: message.id), in: self) != nil
        }
    }

    private func canReview(_ target: MailTarget) -> Bool {
        editor == nil && !palette && !sheetPresented && !mailbox.isCollection
            && inbox.selected?.id == target.thread && accounts?.current === self
    }

    func askJev(_ target: MailTarget) {
        guard canReview(target), let review = activeReview else { return }
        switch review.state(target, in: self) {
        case .ready, .unchanged, .failed: review.ask(target, in: self)
        default: return
        }
    }

    func reviewJev(_ target: MailTarget, id: UUID, field: JevField, approve: Bool) {
        guard canReview(target) else { return }
        applyJev(target, id: id, field: field, approve: approve)
    }

    func reviewSuggestion(_ action: SuggestionAction) -> SuggestionPreview? {
        guard let preview = suggestionPreview, preview.actions.contains(action) else { return nil }
        if case .ask = action {
            activeReview?.ask(preview.target, in: self)
            return SuggestionPreview(self, target: preview.target)
        }
        guard case .suggested(let id, _) = preview.state else { return nil }
        switch action {
        case .categorize, .dismissCategory:
            applyJev(preview.target, id: id, field: .category, approve: action != .dismissCategory)
        case .removeFromFocus, .dismissFocus:
            applyJev(preview.target, id: id, field: .focus, approve: action == .removeFromFocus)
        case .ask: return nil
        }
        return preview.remaining(in: self)
    }

    private func applyJev(_ target: MailTarget, id: UUID, field: JevField, approve: Bool) {
        guard let review = activeReview,
            case .suggested(id, let change) = review.suggestion(target, in: self)
        else { return }
        switch field {
        case .category:
            guard let name = change.category else { return }
            if approve {
                categorize(thread: target.thread, as: name)
                guard let thread = session.mail.thread(target.thread),
                    session.mail.focusRow(for: thread).category == name
                else { return }
            }
        case .focus:
            guard change.removeFromFocus, session.mail.isInFocus(thread: target.thread, message: target.message)
            else { return }
            if approve {
                correctFocus(thread: target.thread, message: target.message)
                guard !session.mail.isInFocus(thread: target.thread, message: target.message) else { return }
            }
        }
        review.consume(field, for: target)
    }
}
