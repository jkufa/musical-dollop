import MailCore
import SwiftUI

struct RuleEditor: View {
    let workspace: Workspace
    @State private var draft: RuleDraft
    @State private var approved: RulePreview?
    @State private var confirmingDelete = false
    @State private var problem: String?
    private let onClose: () -> Void

    init(workspace: Workspace, draft: RuleDraft, onClose: @escaping () -> Void) {
        self.workspace = workspace
        _draft = State(initialValue: draft)
        self.onClose = onClose
    }

    var body: some View {
        let rule = approved?.rule ?? draft.rule
        let preview = approved ?? rule.map { workspace.session.mail.preview($0, among: workspace.session.rules) }
        let editing = Binding(
            get: { draft },
            set: { value in
                approved = nil
                problem = nil
                draft = value
            })
        let applies = Binding(
            get: { approved != nil },
            set: { applies in approved = applies ? preview : nil })
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                RuleConditions(draft: editing)
                RuleEffects(draft: editing, workspace: workspace)
                RuleMatches(
                    draft: draft, preview: preview, mail: workspace.session.mail,
                    composing: workspace.editor != nil, appliesToExisting: applies)
            }
            .formStyle(.grouped)
            Divider()
            footer(rule, preview: preview)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: "Only for \(workspace.space.rawValue), \(workspace.sender)")
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsSection.inset)
        .padding(.vertical, 14)
    }

    private var title: String {
        guard let original = draft.original else { return "New Rule" }
        return original.isPreference ? "Edit Focus Choice" : "Edit Rule"
    }

    private func scope(_ preview: RulePreview?) -> String {
        guard let count = preview?.affectedConversations, count > 0 else {
            return "Applies to new arrivals. Mail stays in All Mail."
        }
        let matches = count == 1 ? "1 earlier conversation" : "\(count) earlier conversations"
        if approved != nil { return "Applies to new arrivals and \(matches). You can undo this." }
        return "New mail only. You can also apply this rule to \(matches)."
    }

    private func footer(_ rule: MailRule?, preview: RulePreview?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if let problem {
                    ProblemLabel(problem).announced()
                } else {
                    Text(verbatim: draft.missing ?? scope(preview)).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if draft.original != nil {
                    Button("Delete Rule…", role: .destructive) { confirmingDelete = true }
                }
                Spacer()
                Button("Cancel", role: .cancel, action: onClose).keyboardShortcut(.cancelAction)
                Button(draft.original == nil ? "Create Rule" : "Save") {
                    guard let rule else { return }
                    perform {
                        try workspace.saveRule(
                            rule, replacing: draft.original, applying: approved)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(rule == nil)
            }
        }
        .padding(.horizontal, SettingsSection.inset)
        .padding(.vertical, 14)
        .confirmationDialog("Delete this rule?", isPresented: $confirmingDelete) {
            Button("Delete Rule", role: .destructive) {
                if let original = draft.original { perform { try workspace.deleteRule(original) } }
            }
        } message: {
            Text("New mail won’t be sorted by it. Mail it already sorted stays as it is.")
        }
    }

    private func perform(_ change: () throws -> Void) {
        do {
            try change()
            onClose()
        } catch {
            problem = Workspace.describeRule(error)
        }
    }
}

private struct RuleConditions: View {
    @Binding var draft: RuleDraft

    var body: some View {
        Section("When mail arrives") {
            Picker("Match", selection: $draft.scope) {
                Text("Sender and subject").tag(RuleDraft.Scope.subject)
                Text("Sender and exact subject").tag(RuleDraft.Scope.exactSubject)
                Text("All mail from a sender").tag(RuleDraft.Scope.sender)
                Divider()
                ForEach(MailKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(RuleDraft.Scope.kind(kind))
                }
            }
            if case .kind(let kind) = draft.scope {
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.explanation)
                    let examples = kind.examples.map { "“\($0)”" }.formatted(.list(type: .or))
                    Text(verbatim: "Matches subjects like " + examples + ".")
                }
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("From", text: $draft.address, prompt: Text("name@example.com"))
                if draft.scope == .subject { phrases }
                if draft.scope == .exactSubject {
                    TextField("Subject is", text: phrase(at: 0), prompt: Text("Your weekly digest"))
                }
            }
        }
    }

    @ViewBuilder private var phrases: some View {
        ForEach(draft.subjects.indices, id: \.self) { index in
            HStack {
                TextField(
                    index == 0 ? "Subject contains" : "or", text: phrase(at: index), prompt: Text("weekly digest")
                )
                .accessibilityLabel(index == 0 ? "Subject contains" : "Or subject contains, phrase \(index + 1)")
                if draft.subjects.count > 1 {
                    let title = "Remove phrase \(index + 1)"
                    Button(title, systemImage: "minus.circle") { draft.subjects.remove(at: index) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help(title)
                }
            }
        }
        HStack {
            Text("Matches whole words. Keep the part that repeats.").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Add Phrase") { draft.subjects.append("") }
                .buttonStyle(.link)
                .disabled(draft.subjects.count >= 5)
        }
    }

    private func phrase(at index: Int) -> Binding<String> {
        Binding(
            get: { draft.subjects.indices.contains(index) ? draft.subjects[index] : "" },
            set: { if draft.subjects.indices.contains(index) { draft.subjects[index] = $0 } })
    }
}

private struct RuleEffects: View {
    @Binding var draft: RuleDraft
    let workspace: Workspace

    var body: some View {
        Section("Then") {
            Picker("Focus", selection: $draft.include) {
                Text("No change").tag(Bool?.none)
                Text("Keep out of Focus").tag(Bool?.some(false))
                Text("Show in Focus").tag(Bool?.some(true))
            }
            Picker("Category", selection: $draft.category) {
                Text("No change").tag(String?.none)
                ForEach(workspace.categoryNames, id: \.self) { name in
                    Text(verbatim: "\(workspace.appearance(for: name).emoji) \(name)").tag(String?.some(name))
                }
            }
            if let preset, preset.include != draft.include || preset.category != draft.category {
                Button("Use " + preset.effect) {
                    draft.include = preset.include
                    draft.category = preset.category
                }
                .buttonStyle(.link)
            }
        }
    }

    private var preset: MailRule? {
        guard case .kind(let kind) = draft.scope else { return nil }
        return .preset(kind)
    }
}
