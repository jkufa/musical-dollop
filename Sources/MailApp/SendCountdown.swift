import MailCore
import SwiftUI

extension Delivery {
    var recallLabel: String {
        let title = subject.isEmpty ? "No subject" : subject
        guard let recipient, !recipient.isEmpty else { return title }
        return recipient + " · " + title
    }
}

extension SpaceSession {
    var showingCountdown: Bool {
        guard let recent = notice?.delivery else { return false }
        return undoableSends.contains { $0.id == recent }
    }

    var showingDelivery: Bool {
        guard let recent = notice?.delivery else { return false }
        return showingCountdown || recent == submittingSend?.id
    }

    var undoableSends: [Delivery] {
        outbox.filter { $0.immediate == true && $0.state == .queued && $0.id != submitting }
    }

    var submittingSend: Delivery? {
        submitting.flatMap { id in outbox.first { $0.id == id } }
    }
}

struct SendCountdown: View {
    let workspace: Workspace
    let pending: [Delivery]

    var body: some View {
        if let item = pending.first {
            HStack(spacing: 10) {
                if workspace.session.showingCountdown { UndoFiling(workspace: workspace) }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(ceil(item.due.timeIntervalSince(context.date))))
                    DeliveryLabel(
                        title: !workspace.sendingAllowed
                            ? "Paused" : seconds > 0 ? "Sending in \(seconds)s" : "Sending",
                        symbol: "clock", workspace: workspace, reserving: "Sending in 00s"
                    )
                    .accessibilityAddTraits(.updatesFrequently)
                }
                .toastLabel(for: .countdown)
                if pending.count == 1 && workspace.session.submittingSend == nil {
                    ToastAction(title: MailCommand.undoSend.label) { workspace.run(.recall(item.id)) }
                        .fontWeight(.semibold)
                        .help("\(MailCommand.undoSend.label) (\(MailCommand.undoSend.shortcut))")
                        .id(item.id)
                } else {
                    Menu("\(MailCommand.undoSend.label) (\(pending.count))") {
                        ForEach(pending) { delivery in
                            Button(delivery.recallLabel) { workspace.run(.recall(delivery.id)) }
                        }
                    }.fixedSize()
                }
            }
        }
    }
}

struct SendProgress: View {
    let workspace: Workspace

    var body: some View {
        let session = workspace.session
        HStack(spacing: 10) {
            if session.showingDelivery && !session.showingCountdown { UndoFiling(workspace: workspace) }
            DeliveryLabel(title: "Sending…", symbol: "paperplane", workspace: workspace)
                .toastLabel(for: .sending)
        }
    }
}

private struct UndoFiling: View {
    let workspace: Workspace

    var body: some View {
        if let notice = workspace.session.notice, notice.undoFiling {
            ToastAction(title: workspace.title(for: .undo)) { workspace.act(on: notice) { workspace.run(.undo) } }
                .id(notice.id)
        }
    }
}

private struct DeliveryLabel: View {
    let title: String
    let symbol: String
    let workspace: Workspace
    var reserving: String?
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                ZStack(alignment: .leading) {
                    if let reserving { Text(reserving).hidden().accessibilityHidden(true) }
                    Text(title)
                }
                .monospacedDigit()
                Text(workspace.connection?.identity.provider.rawValue ?? "Simulation").font(.caption)
                    .foregroundStyle(theme.colors.floating.detail)
            }
        }
    }
}
