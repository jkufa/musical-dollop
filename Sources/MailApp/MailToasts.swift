import MailCore
import SwiftUI

struct MailNotice {
    let text: String
    let isError: Bool
    let undoFiling: Bool
    let delivery: Delivery.ID?
    let rule: RuleOffer?
    let expiresAt: Date?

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
}

extension SpaceSession {
    func expireNotice(at now: Date) {
        guard let deadline = notice?.expiresAt, now >= deadline, !showingCountdown else { return }
        notice = nil
    }

    var visibleNotice: MailNotice? { showingCountdown ? nil : notice }
}

struct MailToasts: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme
    @State private var dismissedWarning: String?

    var body: some View {
        let session = workspace.session
        let warning = workspace.library.warning ?? workspace.storageWarning
        VStack(spacing: 8) {
            if let warning, warning != dismissedWarning {
                toast(MailNotice(warning, isError: true)) { dismissedWarning = warning }
            }
            if let notice = session.visibleNotice {
                toast(notice) { workspace.clearNotice() }
            }
            if !session.undoableSends.isEmpty {
                SendCountdown(workspace: workspace)
            }
        }
        .frame(maxWidth: theme.toastWidth)
        .padding(.bottom, theme.toastBottomInset)
        .onChange(of: warning) { _, _ in dismissedWarning = nil }
    }

    private func toast(_ notice: MailNotice, dismiss: @escaping () -> Void) -> some View {
        NoticeToast(notice: notice, dismiss: dismiss) {
            if let id = notice.delivery, let item = workspace.session.outbox.first(where: { $0.id == id }),
                item.state == .queued
            {
                Button("Undo Send") { workspace.recall(item) }
                    .foregroundStyle(.tint)
            }
            if notice.undoFiling {
                let mail = workspace.session.mail
                Button(!mail.canUndoFocus && mail.lastDestination == .settled ? "Undo settle" : "Undo") {
                    workspace.run(.undo)
                }
                .foregroundStyle(.tint)
            }
            if let offer = notice.rule {
                Button(workspace.ruleTitle(for: offer)) { workspace.openRule(offer) }
                    .foregroundStyle(.tint)
                    .disabled(!workspace.canOpenRule)
            }
        }
    }
}

struct NoticeToast<Actions: View>: View {
    let notice: MailNotice
    let dismiss: () -> Void
    @ViewBuilder let actions: Actions
    @Environment(\.mailTheme) private var theme

    var body: some View {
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
            actions
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .foregroundStyle(theme.colors.secondaryText)
                .help("Dismiss")
        }
        .toastSurface()
    }
}

extension View {
    func toastSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return
            self
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                shape.fill(.regularMaterial).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            }
            .separatorOutline(in: shape)
            .accessibilityElement(children: .contain)
            .modifier(FloatingArrival(surface: .toast))
    }
}
