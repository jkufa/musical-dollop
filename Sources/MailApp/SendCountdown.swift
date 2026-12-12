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

    var undoableSends: [Delivery] {
        outbox.filter { $0.immediate == true && $0.state == .queued && $0.id != submitting }
    }
}

struct SendCountdown: View {
    let workspace: Workspace

    var body: some View {
        let pending = workspace.session.undoableSends
        if let item = pending.first {
            HStack(spacing: 10) {
                Image(systemName: "clock").accessibilityHidden(true)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(ceil(item.due.timeIntervalSince(context.date))))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(!workspace.sendingAllowed ? "Paused" : seconds > 0 ? "Sending in \(seconds)s" : "Sending")
                            .monospacedDigit()
                        Text(workspace.connection?.identity.provider.rawValue ?? "Simulation").font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if workspace.session.showingCountdown && workspace.session.notice?.undoFiling == true {
                    Button("Undo settle") { workspace.run(.undo) }
                    Divider().frame(height: 14)
                }
                if pending.count == 1 {
                    Button(MailCommand.undoSend.label) { workspace.run(.recall(item.id)) }
                        .fontWeight(.medium)
                        .foregroundStyle(.tint)
                        .help("Undo Send (\(MailCommand.undoSend.shortcut))")
                } else {
                    Menu("Undo Send (\(pending.count))") {
                        ForEach(pending) { delivery in
                            Button(delivery.recallLabel) { workspace.run(.recall(delivery.id)) }
                        }
                    }.fixedSize()
                }
            }
            .toastSurface()
        }
    }
}
