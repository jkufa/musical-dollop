import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct AttachButton: View {
    @Bindable var editor: DraftEditor
    @State private var choosing = false

    var body: some View {
        Button {
            choosing = true
        } label: {
            if editor.importTask == nil {
                Label("Attach file", systemImage: "paperclip")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Adding attachment")
            }
        }
        .disabled(editor.importTask != nil)
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .help("Attach file (5 MB total)")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): editor.importFile(at: url)
            case .failure: editor.importFailed = true
            }
        }
        .alert("Can’t add file", isPresented: $editor.importFailed) {
            Button("OK", role: .cancel) { editor.importFailed = false }
        } message: {
            Text("Choose a readable file. Attachments can total up to 5 MB.")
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

struct SenderRules: View {
    let workspace: Workspace

    var body: some View {
        if !workspace.session.mail.rules.isEmpty {
            Menu("Hidden senders", systemImage: "person.crop.circle.badge.minus") {
                ForEach(workspace.session.mail.rules) { rule in
                    Button((rule.kind == .block ? "Unblock " : "Resubscribe to ") + rule.address) {
                        workspace.updateRule(rule, enabled: false)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
    }
}

struct SenderMenu: View {
    let workspace: Workspace
    @State private var proposed: SenderRule?

    var body: some View {
        Menu("Sender actions", systemImage: "ellipsis.circle") {
            Group {
                Button("Snooze…", systemImage: MailCommand.snooze.symbol) { workspace.run(.snooze) }
                    .disabled(!workspace.enabled(.snooze))
                Button("Remind me to follow up…", systemImage: MailCommand.followUp.symbol) {
                    workspace.run(.followUp)
                }
                Divider()
                RuleMenuItems(workspace: workspace)
                senderActions
            }
            .labelStyle(.titleAndIcon)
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
                "Hide mail from \(rule.address) in Focus for \(workspace.space.rawValue)."
                    + " Only hidden in Delight. Reverse it in Hidden senders."
            )
        }
    }

    @ViewBuilder private var senderActions: some View {
        if let thread = workspace.inbox.selected {
            let message = workspace.session.mail.focusRow(for: thread).message
            Button("Block sender…", systemImage: "person.crop.circle.badge.minus") {
                proposed = SenderRule(address: message.address, kind: .block)
            }
            if case .html = message.body {
                Button("Unsubscribe…", systemImage: "envelope.badge") {
                    proposed = SenderRule(address: message.address, kind: .unsubscribe)
                }
            }
        }
    }
}
