import MailCore
import SwiftUI

struct Composer: View {
    static let replyBodyHeight: CGFloat = 170
    private static let minimumBodyHeight: CGFloat = 68

    let workspace: Workspace
    @Bindable var editor: DraftEditor
    @Environment(\.mailTheme) private var theme
    @State private var confirming = false
    @FocusState private var activeHeader: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            header
            Divider()
            VStack(alignment: .leading, spacing: Self.spacing) {
                DraftText(editor: editor, opens: opensBody, covered: workspace.palette)
                    .frame(
                        minHeight: editorMinimum, idealHeight: 128 - statusHeight,
                        maxHeight: isReply ? Self.replyBodyHeight - statusHeight : .infinity)
                AttachmentStrip(editor: editor)
                if !workspace.sendingAllowed { sendingStatus }
            }
            actions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, isReply ? Self.replyInset : 16)
        .frame(maxWidth: isReply ? .infinity : theme.composerWidth)
        .onChange(of: workspace.session.searchRequest) { editor.bodyView.focusOnOpen = false }
        .onChange(of: activeHeader) { _, field in editor.editingHeader = field != nil }
        .onDisappear { editor.editingHeader = false }
    }

    private static let spacing: CGFloat = 10
    private static let iconInset: CGFloat = 6
    private static let letteringInset: CGFloat = 4
    fileprivate static let replyInset: CGFloat = 12

    private var isReply: Bool { editor.draft.threadID != nil }

    private var pausedStatusHeight: CGFloat { theme.toolTarget + Self.spacing }
    private var statusHeight: CGFloat { workspace.sendingAllowed ? 0 : pausedStatusHeight }

    private var editorMinimum: CGFloat {
        guard isReply, workspace.connection?.sendingEnabled == true else { return Self.minimumBodyHeight }
        return Self.minimumBodyHeight + pausedStatusHeight
    }

    private var returningPlace: DraftPlace? { workspace.session.returningPlace(in: editor) }

    private var openingHeader: String? {
        if let returningPlace { return returningPlace.header }
        return !isReply && editor.draft.recipient.isEmpty ? "To" : nil
    }

    private var opensBody: Bool { openingHeader == nil && workspace.session.takesFocus(.draft(editor.id)) }

    private var header: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 0) {
            ComposerRow(title: "From") {
                SenderPicker(workspace: workspace, editor: editor)
                Spacer(minLength: 0)
                if editor.draft.copies.isEmpty && editor.draft.blindCopies.isEmpty { copiesToggle }
                ToolButton(.fold, workspace: workspace).padding(.trailing, -Self.iconInset)
            }
            ComposerRow(title: "To") {
                field("To", text: $editor.draft.recipient)
            }
            if editor.extraFields {
                ComposerRow(title: "Cc") { field("Cc", text: $editor.draft.copies) }
                ComposerRow(title: "Bcc") { field("Bcc", text: $editor.draft.blindCopies) }
            }
            if !isReply {
                ComposerRow(title: "Subject") { field("Subject", text: $editor.draft.subject) }
            } else if !workspace.showsConversation {
                ComposerRow(title: "Subject") {
                    Text(verbatim: editor.draft.subject).fontWeight(.semibold).lineLimit(2)
                        .help(editor.draft.subject)
                }
            }
        }
    }

    private var copiesToggle: some View {
        let title = editor.extraFields ? "Hide Cc and Bcc" : "Show Cc and Bcc"
        return Button {
            editor.extraFields.toggle()
        } label: {
            ZStack(alignment: .trailing) {
                Text("Cc, Bcc").opacity(editor.extraFields ? 0 : 1)
                Text("Hide").opacity(editor.extraFields ? 1 : 0)
            }
            .padding(.horizontal, Self.letteringInset)
            .frame(minHeight: theme.toolTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .padding(.horizontal, -Self.letteringInset)
        .accessibilityLabel(title)
        .help(title)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        let returning = returningPlace.flatMap { $0.header == label ? $0.selection : nil }
        return TextField("", text: text).accessibilityLabel(label)
            .textFieldStyle(.plain)
            .labelsHidden()
            .focused($activeHeader, equals: label)
            .modifier(
                FieldFocus(
                    workspace: workspace, value: label, opens: label == openingHeader, trigger: .draft(editor.id),
                    header: DraftHeader(draft: editor.id, label: label), selection: returning, resting: nil,
                    focus: $activeHeader))
    }

    private var isPreview: Bool { workspace.accounts?.isPreview == true }

    private var blockedStatus: String { isPreview ? "Preview accounts can’t send mail" : "Sending is paused" }

    private var sendingStatus: some View {
        HStack(spacing: 8) {
            Label(blockedStatus, systemImage: isPreview ? "eye" : "pause.circle").foregroundStyle(.secondary)
            if !isPreview {
                Button {
                    workspace.accounts?.showSending(for: workspace)
                } label: {
                    Text("Enable Sending…")
                        .padding(.horizontal, Self.letteringInset)
                        .frame(minHeight: theme.toolTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .tint(Color(nsColor: .linkColor))
                .help("Open account settings to enable sending")
            }
        }
        .font(theme.metadataFont)
        .fixedSize()
        .frame(height: theme.toolTarget)
    }

    private var actions: some View {
        let requirement = sendingRequirement
        return HStack(spacing: 2) {
            Button {
                workspace.send()
            } label: {
                Label(workspace.settlesOnSend ? "Send & Settle" : "Send", systemImage: "paperplane")
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .help(requirement ?? (workspace.connection == nil ? "Simulate send (⌘↩)" : "Send (⌘↩)"))
            .disabled(requirement != nil)
            .padding(.trailing, 6)
            ToolButton(.schedule, workspace: workspace, help: requirement)
            AttachButton(editor: editor)
            Spacer(minLength: 4)
            Group {
                if let connection = workspace.connection {
                    Button {
                        workspace.accounts?.presented = true
                    } label: {
                        Text(connection.identity.provider.rawValue)
                            .padding(.horizontal, Self.letteringInset)
                            .frame(minHeight: theme.toolTarget)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Open account settings")
                } else {
                    Text("Simulation").foregroundStyle(.secondary).help("No mail leaves this Mac.")
                        .padding(.trailing, Self.letteringInset)
                }
            }
            .font(theme.metadataFont)
            .lineLimit(1)
            Button("Discard draft", systemImage: "trash") { confirming = true }
                .buttonStyle(ToolbarIconStyle())
                .padding(.trailing, -Self.iconInset)
                .help("Discard draft")
                .confirmationDialog("Discard this draft?", isPresented: $confirming) {
                    Button("Discard draft", role: .destructive) { workspace.finishDraft(nil) }
                }
        }
    }

    private var sendingRequirement: String? {
        guard workspace.sendingAllowed else { return blockedStatus }
        guard workspace.canSendDraft else { return "Choose a sender before sending" }
        guard editor.importTask == nil else { return "Wait for the attachment to finish loading" }
        switch editor.draft.missingField {
        case .recipient: return "Add a recipient in To"
        case .body: return "Write a message before sending"
        case nil: return nil
        }
    }
}

private struct ComposerRow<Value: View>: View {
    let title: String
    @ViewBuilder let value: Value
    @Environment(\.mailTheme) private var theme

    var body: some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) { value }
                .frame(maxWidth: .infinity, minHeight: theme.toolTarget, alignment: .leading)
        }
    }
}

private struct SenderPicker: View {
    let workspace: Workspace
    let editor: DraftEditor
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let sender = editor.draft.from ?? workspace.defaultSender
        let available = workspace.senderChoices.contains(sender)
        Group {
            if workspace.connection?.alias != nil || !available {
                Menu {
                    ForEach(workspace.senderChoices, id: \.self) { choice in
                        Toggle(
                            choice,
                            isOn: Binding(get: { choice == sender }, set: { _ in editor.draft.from = choice }))
                    }
                } label: {
                    HStack(spacing: 5) {
                        workspace.senderLabel(sender)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(available ? sender : sender + " isn’t available. Choose another sender.")
            } else {
                Text(verbatim: sender).help(sender)
            }
        }
        .font(theme.senderFont)
        .lineLimit(1)
        .truncationMode(.middle)
        .accessibilityLabel("From")
        .accessibilityValue(workspace.senderLabel(sender))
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
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 0) {
                ComposerRow(title: "From") {
                    workspace.senderLabel(draft.from ?? workspace.defaultSender)
                        .font(theme.senderFont).lineLimit(1).truncationMode(.middle)
                }
                field("To", draft.recipient)
                if editor.extraFields {
                    field("Cc", draft.copies)
                    field("Bcc", draft.blindCopies)
                }
                if !workspace.showsConversation {
                    ComposerRow(title: "Subject") {
                        Text(verbatim: draft.subject).fontWeight(.semibold).lineLimit(2)
                    }
                }
            }
            Divider()
            Text(verbatim: draft.body).font(Font(theme.editorFont))
                .frame(maxHeight: Composer.replyBodyHeight, alignment: .topLeading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, Composer.replyInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, theme.rowInset)
    }

    private func field(_ label: String, _ value: String) -> some View {
        ComposerRow(title: label) {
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
        .help("Resume draft")
        .accessibilityLabel("Resume draft")
        .accessibilityValue(editor.draft.foldedPreview)
    }
}

struct DraftStrip: View {
    let editor: DraftEditor

    var body: some View {
        HStack {
            Label("Draft", systemImage: "pencil").fixedSize()
            Text(verbatim: editor.draft.foldedPreview)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Image(systemName: "chevron.up").accessibilityHidden(true)
        }
        .padding(14)
    }
}

extension Draft {
    var foldedPreview: String {
        let words = body.drop(while: \.isWhitespace).prefix(240).split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? preview : words.joined(separator: " ")
    }
}
