import SwiftUI

struct CommandGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(MailCommand.guide.label).font(.title2.bold())
            HStack(alignment: .top, spacing: 26) {
                navigation
                conversations
                writing
            }
            Divider()
            HStack {
                Text("⌃ Control     ⌥ Option     ⇧ Shift     ⌘ Command     ⇥ Tab     ↩ Return")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 852)
        .onExitCommand { dismiss() }
    }

    private var navigation: some View {
        VStack(spacing: 20) {
            group("Navigation", symbol: "arrow.turn.down.right") {
                row("Accounts", "⌘,")
                row("Refresh mail", "⌥⌘R")
                row(.search)
                row(.jump)
                row(.nextSection)
                row(.previousSection)
                row(.space(.work), "Switch to Work")
                row(.space(.personal), "Switch to Personal")
            }
            group("Command palette", symbol: "command") {
                row("Open or close palette", "⌘K")
                row("Select a command", "↑ ↓")
                row("Run command", "↩")
                row("Back or close palette", "Esc")
                row(.guide)
                note("Type a command or a single letter like V, then press Return.")
            }
        }
    }

    private var conversations: some View {
        VStack(spacing: 20) {
            group("Conversations", symbol: "bubble.left.and.bubble.right") {
                row(.next)
                row(.previous)
                row(.settle)
                row(.toggleFocus, "Add to or remove from Focus")
                row(.suggestions, "Delight suggestions")
                row(.move)
                row(.undo, "Undo filing or change")
                row("Create rule, block or unsubscribe", "•••")
            }
            group("View", symbol: "sidebar.left") {
                row(.zen, "Toggle Zen Mode")
                row(.sidebar, "Toggle sidebar")
                row(.density, "Change row density")
                row(.samples, "10,000 threads in Work")
                row("Navigate list or scroll in Zen", "↑ ↓")
                note("J, K, E and V work in the list and reader. In a draft they enter text.")
            }
        }
    }

    private var writing: some View {
        VStack(spacing: 20) {
            group("Writing", symbol: "square.and.pencil") {
                row(.compose)
                row(.reply, "Reply or resume")
                row(.replyAll)
                row(.fold)
                row("Send or Send & Settle", "⌘↩")
                row(.undoSend)
                row(.schedule)
            }
            group("Drafts and timing", symbol: "clock") {
                row(MailCommand.snooze.label, "⌘K or •••")
                row(MailCommand.followUp.label, "⌘K or •••")
                row("Resume writing", "↩ in Drafts")
                row("Manage sends", "Outbox")
                row("Change a reminder", "Reminders")
                note("Change the Undo Send delay in the Message menu.")
            }
        }
    }

    private func group<Content: View>(_ title: String, symbol: String, @ViewBuilder rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20).accessibilityHidden(true)
                Text(title).accessibilityAddTraits(.isHeader)
            }
            .font(.headline)
            .frame(height: 20)
            Divider()
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ command: MailCommand, _ title: String? = nil) -> some View {
        row(title ?? command.label, command.shortcut)
    }

    private func row(_ title: String, _ hint: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 4)
            Text(hint).fontWeight(.medium).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
