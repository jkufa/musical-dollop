import MailCore
import SwiftUI

struct MailNotice {
    let text: String
    let isError: Bool
    let undoFiling: Bool
    let delivery: Delivery.ID?
    let expiresAt: Date?

    init(
        _ text: String, isError: Bool = false, undoFiling: Bool = false, delivery: Delivery.ID? = nil, now: Date = .now
    ) {
        self.text = text
        self.isError = isError
        self.undoFiling = undoFiling
        self.delivery = delivery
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
    var inToolbar = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mailTheme) private var theme
    @State private var dismissedWarning: String?

    var body: some View {
        let session = workspace.session
        let warning = workspace.library.warning ?? workspace.storageWarning
        let animation: Animation? = reduceMotion ? nil : .easeOut(duration: 0.16)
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
        .padding(.horizontal, 12)
        .padding(.vertical, inToolbar ? 4 : 16)
        .animation(animation, value: session.visibleNotice?.text)
        .animation(animation, value: session.undoableSends.isEmpty)
        .onChange(of: warning) { _, _ in dismissedWarning = nil }
    }

    private func toast(_ notice: MailNotice, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.isError ? .primary : .secondary)
                .accessibilityHidden(true)
            Text(notice.text)
                .fixedSize(horizontal: false, vertical: true)
            if let id = notice.delivery, let item = workspace.session.outbox.first(where: { $0.id == id }),
                item.state == .queued
            {
                Button("Undo Send") { workspace.recall(item) }
                    .foregroundStyle(.tint)
            }
            if notice.undoFiling {
                Button(workspace.session.mail.lastDestination == .settled ? "Undo settle" : "Undo") {
                    workspace.run(.undo)
                }
                .foregroundStyle(.tint)
            }
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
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
            .overlay(shape.strokeBorder(.separator).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .transition(.opacity)
    }
}
