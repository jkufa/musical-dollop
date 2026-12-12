import MailCore
import SwiftUI

struct Composer: View {
    let workspace: Workspace
    @Bindable var editor: DraftEditor
    @Environment(\.mailTheme) private var theme
    @State private var extraFields = false
    @State private var confirming = false
    @FocusState private var enteringRecipient: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            identity
            Divider()
            field("To", text: $editor.draft.recipient)
                .focused($enteringRecipient)
            if extraFields || !editor.draft.copies.isEmpty || !editor.draft.blindCopies.isEmpty {
                field("Cc", text: $editor.draft.copies)
                field("Bcc", text: $editor.draft.blindCopies)
            }
            if editor.draft.threadID == nil {
                field("Subject", text: $editor.draft.subject)
            }
            Divider()
            DraftText(editor: editor)
                .frame(minHeight: 68, idealHeight: 128, maxHeight: editor.draft.threadID == nil ? .infinity : 170)
            actions
        }
        .padding(16)
        .frame(maxWidth: theme.composerWidth)
        .background(.background)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .padding(.horizontal, theme.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .onAppear { enteringRecipient = editor.draft.threadID == nil && editor.draft.recipient.isEmpty }
    }

    private var identity: some View {
        HStack {
            Text("From").foregroundStyle(.secondary)
            Text(verbatim: editor.draft.space.address).font(theme.senderFont)
            Spacer(minLength: 4)
            if editor.draft.copies.isEmpty && editor.draft.blindCopies.isEmpty {
                Button("Cc, Bcc") { extraFields.toggle() }.buttonStyle(.borderless)
            }
            ToolButton(.fold, workspace: workspace)
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            TextField("", text: text).accessibilityLabel(label)
                .textFieldStyle(.plain)
                .labelsHidden()
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                workspace.send()
            } label: {
                Label("Send", systemImage: "paperplane")
            }
            .buttonStyle(.borderedProminent)
            .help("Simulate send (⌘↩)")
            .disabled(!editor.draft.ready)
            ToolButton(.schedule, workspace: workspace)
            Spacer(minLength: 0)
            Text("Simulation")
                .font(theme.metadataFont)
                .foregroundStyle(.secondary)
                .help("No mail leaves this Mac.")
            Button("Discard draft", systemImage: "trash") { confirming = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Discard draft")
                .confirmationDialog("Discard this draft?", isPresented: $confirming) {
                    Button("Discard draft", role: .destructive) { workspace.finishDraft(nil) }
                }
        }
    }
}

struct FoldedDraft: View {
    let workspace: Workspace
    let editor: DraftEditor

    var body: some View {
        Button {
            workspace.run(.resume(editor.id))
        } label: {
            HStack {
                Label("Draft", systemImage: "pencil")
                Text(verbatim: editor.draft.preview)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up").accessibilityHidden(true)
            }
            .padding(14)
            .background(.quaternary, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(12)
    }
}
