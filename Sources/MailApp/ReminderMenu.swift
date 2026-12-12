import MailCore
import SwiftUI

struct ReminderMenu: View {
    let workspace: Workspace

    var body: some View {
        let items = workspace.session.reminders
        let due = items.count(where: \.ready)
        if !items.isEmpty {
            Menu {
                ForEach(items) { item in
                    let label = item.kind == .snooze ? "Snooze" : "Follow up"
                    Menu(label + " · " + item.subject) {
                        Text(item.due.mailTime)
                        if item.ready {
                            Button("Open conversation") { workspace.openReminder(item) }
                        }
                        Button("Remind in one hour") {
                            workspace.updateReminder(item.rescheduled(to: workspace.deliveryTime(.later)))
                        }
                        Button("Tomorrow morning") {
                            workspace.updateReminder(item.rescheduled(to: workspace.deliveryTime(.tomorrow)))
                        }
                        Button(item.ready ? "Dismiss" : "Cancel") {
                            workspace.updateReminder(item, cancel: true)
                        }
                    }
                }
            } label: {
                Label(
                    due == 0 ? "Reminders (\(items.count))" : "\(due) due", systemImage: due == 0 ? "bell" : "bell.fill"
                )
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
    }
}
