import MailCore
import SwiftUI

struct Composer: View {
    static let replyBodyHeight: CGFloat = 170

    let workspace: Workspace
    @Bindable var editor: DraftEditor
    @Environment(\.mailTheme) private var theme
    @State private var confirming = false
    @FocusState private var activeHeader: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            identity
            Divider()
            field("To", text: $editor.draft.recipient)
            if editor.extraFields {
                field("Cc", text: $editor.draft.copies)
                field("Bcc", text: $editor.draft.blindCopies)
            }
            if editor.draft.threadID == nil {
                field("Subject", text: $editor.draft.subject)
            } else if !workspace.showsConversation {
                Text(verbatim: editor.draft.subject).font(.headline).lineLimit(2)
            }
            Divider()
            DraftText(editor: editor, covered: workspace.palette)
                .frame(
                    minHeight: 68, idealHeight: 128,
                    maxHeight: editor.draft.threadID == nil ? .infinity : Self.replyBodyHeight)
            AttachmentStrip(editor: editor)
            actions
        }
        .padding(16)
        .frame(maxWidth: editor.draft.threadID == nil ? theme.composerWidth : .infinity)
        .onChange(of: workspace.session.searchRequest) { editor.bodyView.focusOnOpen = false }
        .onChange(of: activeHeader) { _, field in editor.editingHeader = field != nil }
        .onDisappear { editor.editingHeader = false }
    }

    private var openingHeader: String? {
        editor.draft.threadID == nil && editor.draft.recipient.isEmpty ? "To" : nil
    }

    private var identity: some View {
        HStack {
            Text("From").foregroundStyle(.secondary)
            let sender = editor.draft.from ?? workspace.defaultSender
            if workspace.connection?.alias != nil || !workspace.senderChoices.contains(sender) {
                Menu {
                    ForEach(workspace.senderChoices, id: \.self) { choice in
                        Button(choice) { editor.draft.from = choice }
                    }
                } label: {
                    workspace.senderLabel(sender)
                }.menuStyle(.borderlessButton).fixedSize().font(theme.senderFont)
            } else {
                Text(verbatim: sender).font(theme.senderFont)
            }
            Spacer(minLength: 4)
            if editor.draft.copies.isEmpty && editor.draft.blindCopies.isEmpty {
                Button("Cc, Bcc") { editor.extraFields.toggle() }.buttonStyle(.borderless)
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
                .focused($activeHeader, equals: label)
                .modifier(
                    FieldFocus(
                        workspace: workspace, value: label, opens: label == openingHeader, trigger: .draft(editor.id),
                        resting: nil, focus: $activeHeader))
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                workspace.send()
            } label: {
                Label(workspace.settlesOnSend ? "Send & Settle" : "Send", systemImage: "paperplane")
            }
            .buttonStyle(.borderedProminent)
            .help(workspace.connection == nil ? "Simulate send (⌘↩)" : "Send (⌘↩)")
            .disabled(!editor.ready || !workspace.canSendDraft)
            ToolButton(.schedule, workspace: workspace)
            AttachButton(editor: editor)
            Spacer(minLength: 0)
            if let connection = workspace.connection {
                Button(connection.sendingEnabled ? connection.identity.provider.rawValue : "Enable sending…") {
                    workspace.accounts?.presented = true
                }.buttonStyle(.borderless).font(theme.metadataFont)
            } else {
                Text("Simulation").font(theme.metadataFont).foregroundStyle(.secondary)
                    .help("No mail leaves this Mac.")
            }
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

extension Workspace {
    fileprivate func senderLabel(_ address: String) -> Text {
        senderChoices.contains(address) ? Text(verbatim: address) : Text("Choose a sender")
    }
}

struct WrittenReply: View {
    let workspace: Workspace
    let editor: DraftEditor
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let draft = editor.draft
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("From").foregroundStyle(.secondary)
                workspace.senderLabel(draft.from ?? workspace.defaultSender).font(theme.senderFont).lineLimit(1)
            }
            .frame(minHeight: 24)
            Divider()
            field("To", draft.recipient)
            if editor.extraFields {
                field("Cc", draft.copies)
                field("Bcc", draft.blindCopies)
            }
            if !workspace.showsConversation {
                Text(verbatim: draft.subject).font(.headline).lineLimit(2)
            }
            Divider()
            Text(verbatim: draft.body).font(Font(theme.editorFont))
                .frame(maxHeight: Composer.replyBodyHeight, alignment: .topLeading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, theme.rowInset)
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).font(.body)
            Text(verbatim: value).lineLimit(1)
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
            DraftStrip(editor: editor).contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct DraftStrip: View {
    let editor: DraftEditor

    var body: some View {
        HStack {
            Label("Draft", systemImage: "pencil")
            Text(verbatim: editor.draft.preview)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Image(systemName: "chevron.up").accessibilityHidden(true)
        }
        .padding(14)
    }
}
