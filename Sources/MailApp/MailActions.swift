import MailCore
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    @Entry var suppliedAttachment: Result<URL, any Error>?
}

struct AttachButton: View {
    @Bindable var editor: DraftEditor
    @Environment(\.suppliedAttachment) private var supplied
    @State private var choosing = false

    var body: some View {
        Button {
            if let supplied { editor.attach(supplied) } else { choosing = true }
        } label: {
            if editor.importTask == nil {
                Label("Attach file", systemImage: "paperclip")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Adding attachment")
            }
        }
        .disabled(editor.importTask != nil)
        .buttonStyle(ToolbarIconStyle())
        .help("Attach file (5 MB total)")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], onCompletion: editor.attach)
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
                        Button {
                            editor.draft.attachments?.removeAll { $0.id == file.id }
                        } label: {
                            Label(file.name, systemImage: "xmark.circle")
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: 220)
                        }
                        .accessibilityLabel("Remove " + file.name)
                        .help("Remove " + file.name)
                    }
                }
                .padding(.horizontal, 1)
                .padding(.vertical, 2)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SenderRules: View {
    let workspace: Workspace

    var body: some View {
        if !workspace.session.mail.rules.isEmpty {
            NavigationMenu(title: "Hidden senders", symbol: "person.crop.circle.badge.minus") {
                ForEach(workspace.session.mail.rules) { rule in
                    Button((rule.kind == .block ? "Unblock " : "Resubscribe to ") + rule.address) {
                        workspace.updateRule(rule, enabled: false)
                    }
                }
            }
        }
    }
}

struct SenderMenu: View {
    let workspace: Workspace
    @State private var proposed: SenderRule?

    var body: some View {
        Menu("More Actions", systemImage: "ellipsis") {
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
        .menuStyle(.button).buttonStyle(ToolbarIconStyle()).menuIndicator(.hidden).fixedSize()
        .disabled(!workspace.enabled(.move))
        .help("More Actions")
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
