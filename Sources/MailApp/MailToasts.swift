import MailCore
import SwiftUI

struct MailNotice {
    let id = UUID()
    let text: String
    let isError: Bool
    let undoFiling: Bool
    let delivery: Delivery.ID?
    let rule: RuleOffer?
    let expiresAt: Date?
    private(set) var confirmsSend = false

    init(
        _ text: String, isError: Bool = false, undoFiling: Bool = false, delivery: Delivery.ID? = nil,
        rule: RuleOffer? = nil, now: Date = .now
    ) {
        self.text = text
        self.isError = isError
        self.undoFiling = undoFiling
        self.delivery = delivery
        self.rule = rule
        expiresAt = isError ? nil : now.addingTimeInterval(5)
    }

    static func sent(simulated: Bool = false, undoFiling: Bool = false, now: Date = .now) -> Self {
        var notice = Self(simulated ? "Sent · Simulation" : "Sent", undoFiling: undoFiling, now: now)
        notice.confirmsSend = true
        return notice
    }
}

extension SpaceSession {
    func expireNotice(at now: Date) {
        guard let deadline = notice?.expiresAt, now >= deadline, !showingDelivery else { return }
        notice = nil
        noticeExpired = true
    }

    var visibleNotice: MailNotice? { showingDelivery ? nil : notice }

    func recallableDelivery(for notice: MailNotice) -> Delivery? {
        outbox.first { $0.id == notice.delivery && $0.state == .queued && $0.id != submitting }
    }
}

extension Workspace {
    func act(on notice: MailNotice, _ action: () -> Void) {
        guard session.notice?.id == notice.id else { return }
        action()
    }
}

struct MailToasts: View {
    let workspace: Workspace
    @State private var dismissedWarning: String?

    var body: some View {
        let session = workspace.session
        let warning = workspace.library.warning ?? workspace.storageWarning
        ToastStack(
            session: session,
            warning: warning.flatMap { $0 == dismissedWarning ? nil : MailNotice($0, isError: true) },
            dismissWarning: { dismissedWarning = warning },
            content: { toast in
                switch toast {
                case .notice(let notice): notified(notice)
                case .sending: SendProgress(workspace: workspace)
                case .countdown(let pending): SendCountdown(workspace: workspace, pending: pending)
                }
            }
        )
        .id(ObjectIdentifier(session))
        .onChange(of: warning) { _, _ in dismissedWarning = nil }
    }

    private func notified(_ notice: MailNotice) -> some View {
        let dismiss = { workspace.act(on: notice, workspace.clearNotice) }
        return NoticeContent(notice: notice, dismiss: dismiss) {
            if let item = workspace.session.recallableDelivery(for: notice) {
                Button("Undo Send") { workspace.act(on: notice) { workspace.recall(item) } }
                    .foregroundStyle(.tint)
            }
            if notice.undoFiling {
                let mail = workspace.session.mail
                Button(!mail.canUndoFocus && mail.lastDestination == .settled ? "Undo settle" : "Undo") {
                    workspace.act(on: notice) { workspace.run(.undo) }
                }
                .foregroundStyle(.tint)
            }
            if let offer = notice.rule {
                Button(workspace.ruleTitle(for: offer)) { workspace.act(on: notice) { workspace.openRule(offer) } }
                    .foregroundStyle(.tint)
                    .disabled(!workspace.canOpenRule)
            }
        }
        .buttonStyle(ExpiringButtonStyle())
    }
}

struct NoticeToast<Actions: View>: View {
    let notice: MailNotice
    let dismiss: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        NoticeContent(notice: notice, dismiss: dismiss) { actions }
            .toastSurface()
    }
}

struct NoticeContent<Actions: View>: View {
    let notice: MailNotice
    let dismiss: () -> Void
    @ViewBuilder let actions: Actions
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let leadsWithUndo = notice.confirmsSend && notice.undoFiling
        HStack(spacing: 10) {
            if leadsWithUndo { actions.id(notice.id) }
            HStack(spacing: 10) {
                Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(
                        notice.isError
                            ? AnyShapeStyle(theme.colors.problemSymbol) : AnyShapeStyle(theme.colors.secondaryText)
                    )
                    .accessibilityHidden(true)
                Text(notice.text)
                    .accessibilityLabel(notice.isError ? "Error: \(notice.text)" : notice.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toastLabel(for: .notice(notice.text))
            if !leadsWithUndo { actions.id(notice.id) }
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .foregroundStyle(theme.colors.secondaryText)
                .help("Dismiss")
                .id(notice.id)
        }
    }
}
