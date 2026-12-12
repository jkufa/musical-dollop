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
        guard let recent else { return false }
        return undoableSends.contains { $0.id == recent }
    }

    var undoableSends: [Delivery] { outbox.filter { $0.immediate == true && $0.state == .queued } }
}

struct SendCountdown: View {
    let workspace: Workspace

    var body: some View {
        let pending = workspace.session.undoableSends
        if let item = pending.first {
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(ceil(item.due.timeIntervalSince(context.date))))
                    Text(seconds > 0 ? "Sending in \(seconds)s · Simulation" : "Sending · Simulation")
                        .monospacedDigit().lineLimit(2)
                }
                Spacer()
                if workspace.session.showingCountdown && workspace.session.showUndo {
                    Button("Undo settle") { workspace.run(.undo) }
                }
                if pending.count == 1 {
                    Button(MailCommand.undoSend.label) { workspace.run(.recall(item.id)) }
                        .help("Undo Send (\(MailCommand.undoSend.shortcut))")
                } else {
                    Menu("Undo Send (\(pending.count))") {
                        ForEach(pending) { delivery in
                            Button(delivery.recallLabel) { workspace.run(.recall(delivery.id)) }
                        }
                    }.fixedSize()
                }
            }
            .padding(12)
            .background(.quaternary)
        }
    }
}
