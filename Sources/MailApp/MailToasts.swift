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
    private var reportsAttempt = false
    private let hearing = Hearing()

    private final class Hearing {
        var heard = false
    }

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

    static func failedAttempt(_ text: String) -> Self {
        var notice = Self(text, isError: true)
        notice.reportsAttempt = true
        return notice
    }

    func claimAnnouncement() -> Bool {
        defer { hearing.heard = true }
        return !hearing.heard
    }

    fileprivate func continues(_ earlier: MailNotice) -> Bool {
        !reportsAttempt && text == earlier.text
            && (isError && earlier.isError || delivery != nil && delivery == earlier.delivery)
    }
}

struct Announcer {
    var post: (_ message: String, _ urgent: Bool) -> Void = { message, urgent in
        var speech = AttributedString(message)
        speech.accessibilitySpeechAnnouncementPriority = urgent ? .high : .default
        AccessibilityNotification.Announcement(speech).post()
    }

    func callAsFunction(_ message: String, urgent: Bool = false) { post(message, urgent) }
}

extension EnvironmentValues {
    @Entry var announcer = Announcer()
}

private struct NoticeMoment: Equatable {
    let session: ObjectIdentifier
    let notice: MailNotice?

    static func == (left: Self, right: Self) -> Bool {
        left.session == right.session && left.notice?.id == right.notice?.id
    }

    func isNews(after previous: Self) -> Bool {
        guard let notice, notice.claimAnnouncement() else { return false }
        guard previous != self, previous.session == session else { return notice.delivery == nil }
        return previous.notice.map { !notice.continues($0) } ?? true
    }
}

private let announcedWarnings = NSMapTable<Workspace, NSString>.weakToStrongObjects()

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

    func announcement(for notice: MailNotice, now: Date = .now) -> String {
        guard !notice.isError else { return "Error: " + notice.text }
        guard session.showingCountdown, let item = session.undoableSends.first(where: { $0.id == notice.delivery })
        else { return notice.text }
        guard sendingAllowed else { return notice.text + ". Sending is paused." }
        let seconds = max(1, Int(ceil(item.due.timeIntervalSince(now))))
        return notice.text + ". Sending in \(seconds) \(seconds == 1 ? "second" : "seconds")."
    }
}

struct MailToasts: View {
    let workspace: Workspace
    @State private var dismissedWarning: String?
    @Environment(\.announcer) private var announce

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
        .onChange(of: warning, initial: true) { _, warning in announceWarning(warning) }
        .onChange(
            of: NoticeMoment(session: ObjectIdentifier(session), notice: session.notice), initial: true
        ) { previous, current in
            guard current.isNews(after: previous), let notice = current.notice else { return }
            announce(workspace.announcement(for: notice), urgent: notice.isError)
        }
    }

    private func announceWarning(_ warning: String?) {
        let known = announcedWarnings.object(forKey: workspace) as String?
        guard let warning else { return announcedWarnings.removeObject(forKey: workspace) }
        announcedWarnings.setObject(warning as NSString, forKey: workspace)
        if warning != known { announce("Error: " + warning, urgent: true) }
    }

    private func notified(_ notice: MailNotice) -> some View {
        let dismiss = { workspace.act(on: notice, workspace.clearNotice) }
        return NoticeContent(notice: notice, dismiss: dismiss) {
            if let item = workspace.session.recallableDelivery(for: notice) {
                ToastAction(title: "Undo Send") { workspace.act(on: notice) { workspace.recall(item) } }
            }
            if notice.undoFiling {
                ToastAction(title: workspace.title(for: .undo)) { workspace.act(on: notice) { workspace.run(.undo) } }
            }
            if let offer = notice.rule {
                ToastAction(title: workspace.ruleTitle(for: offer)) {
                    workspace.act(on: notice) { workspace.openRule(offer) }
                }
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
            Button(action: dismiss) {
                Label("Dismiss", systemImage: "xmark")
                    .frame(width: theme.toolTarget, height: theme.toolTarget)
                    .contentShape(.rect)
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(theme.colors.secondaryText)
            .help("Dismiss")
            .id(notice.id)
        }
    }
}
