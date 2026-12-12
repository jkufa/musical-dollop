import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct AttachButton: View {
    let editor: DraftEditor
    @State private var choosing = false
    @State private var failed = false

    var body: some View {
        Button("Attach file", systemImage: "paperclip") { choosing = true }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .help("Attach sample file (5 MB total)")
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { file.closeFile() }
                    let data = try file.read(upToCount: 5_000_001) ?? Data()
                    try editor.draft.attach(name: url.lastPathComponent, data: data)
                } catch {
                    failed = true
                }
            }
            .alert("Can’t add file", isPresented: $failed) {
                Button("OK", role: .cancel) { failed = false }
            } message: {
                Text("Choose a readable sample file. Attachments can total up to 5 MB.")
            }
    }
}

struct AttachmentStrip: View {
    let editor: DraftEditor

    var body: some View {
        if let attachments = editor.draft.attachments, !attachments.isEmpty {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(attachments) { file in
                        Button(file.name, systemImage: "xmark.circle") {
                            editor.draft.attachments?.removeAll { $0.id == file.id }
                        }.help("Remove " + file.name)
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct OutboxMenu: View {
    let workspace: Workspace

    var body: some View {
        let pending = workspace.session.outbox
        Menu {
            if pending.isEmpty { Text("No pending messages") }
            ForEach(pending) { item in
                Menu(item.subject.isEmpty ? "No subject" : item.subject) {
                    switch item.state {
                    case .queued:
                        Text(item.due.formatted(.dateTime.month().day().hour().minute().second().timeZone()))
                        Button("Send in one hour") { workspace.reschedule(item, to: workspace.deliveryTime(.later)) }
                        Button("Send tomorrow morning") {
                            workspace.reschedule(item, to: workspace.deliveryTime(.tomorrow))
                        }
                        Button("Undo Send") { workspace.recall(item) }
                    case .failed:
                        Button("Retry send") { workspace.retry(item) }
                        Button("Return to drafts") { workspace.recall(item) }
                    case .uncertain:
                        Button("Check delivery") { workspace.retry(item) }
                    }
                }
            }
            if !workspace.session.mail.rules.isEmpty {
                Divider()
                ForEach(workspace.session.mail.rules) { rule in
                    Button((rule.kind == .block ? "Unblock " : "Resubscribe to ") + rule.address) {
                        workspace.updateRule(rule, enabled: false)
                    }
                }
            }
        } label: {
            Label("Outbox (\(pending.count))", systemImage: "tray.and.arrow.up")
        }.menuStyle(.borderlessButton).padding(.horizontal, 18).padding(.vertical, 6)
    }
}

struct SenderMenu: View {
    let workspace: Workspace
    @State private var proposed: SenderRule?

    var body: some View {
        Menu("Sender actions", systemImage: "ellipsis.circle") {
            Button("Snooze…") { workspace.run(.snooze) }.disabled(!workspace.enabled(.snooze))
            Button("Remind me to follow up…") { workspace.run(.followUp) }
            Divider()
            if let message = workspace.inbox.selected?.latest {
                Button("Block sender…") { proposed = SenderRule(address: message.address, kind: .block) }
                if case .html = message.body {
                    Button("Unsubscribe…") { proposed = SenderRule(address: message.address, kind: .unsubscribe) }
                }
            }
        }
        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
        .disabled(!workspace.enabled(.move))
        .confirmationDialog(
            "Hide this sender?",
            isPresented: Binding(
                get: { proposed != nil }, set: { if !$0 { proposed = nil } }), presenting: proposed
        ) { rule in
            Button(rule.kind == .block ? "Block" : "Unsubscribe", role: .destructive) {
                workspace.updateRule(rule, enabled: true)
            }
        } message: { rule in
            Text(
                "Hide mail from \(rule.address) in the \(workspace.space.rawValue) inbox."
                    + " This simulation won’t contact the sender. Reverse it in Outbox."
            )
        }
    }
}
