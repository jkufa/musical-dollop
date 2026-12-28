import MailCore
import SwiftUI

enum SettingsSection: String, CaseIterable {
    case accounts = "Accounts"
    case rules = "Rules"

    static let inset: CGFloat = 20
}

struct SettingsProblem: View {
    let message: String

    var body: some View {
        Divider()
        ProblemLabel(message).announced()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsSection.inset).padding(.vertical, 10)
    }
}

extension ProblemLabel {
    func announced() -> some View {
        onChange(of: message, initial: true) {
            AccessibilityNotification.Announcement("Error: \(message)").post()
        }
    }
}

struct RulesPane: View {
    let accounts: AccountCenter
    @Binding var draft: RuleDraft?
    @Binding var chosen: MailSpace?
    @State private var problem: String?

    private static let borderlessPopUpTextInset: CGFloat = 11

    private var choices: [Workspace] {
        let connected = MailSpace.allCases.compactMap { accounts.connected[$0] }
        return connected.isEmpty ? [accounts.current].compactMap(\.self) : connected
    }

    private var workspace: Workspace? {
        choices.first { $0.space == chosen } ?? choices.first { $0 === accounts.current } ?? choices.first
    }

    var body: some View {
        if let workspace {
            if let draft {
                RuleEditor(workspace: workspace, draft: draft) { self.draft = nil }
                    .id(draft.id)
            } else {
                VStack(spacing: 0) {
                    list(workspace)
                    if let problem { SettingsProblem(message: problem) }
                }
            }
        }
    }

    private func list(_ workspace: Workspace) -> some View {
        let rules = workspace.session.rules.filter { !$0.isPreference }
        let preferences = workspace.session.rules.filter(\.isPreference)
        let suggested = MailKind.allCases.compactMap(MailRule.preset).filter { preset in
            !rules.contains { $0.covers(preset) }
        }
        return Form {
            Section {
                HStack {
                    account(workspace)
                    Spacer()
                    Button("New Rule", systemImage: "plus") { draft = RuleDraft() }.fixedSize()
                }
                if workspace.session.mail.canUndoRule {
                    HStack {
                        let cleaned = workspace.session.mail.canUndoCleanup
                        let kept = workspace.session.mail.keptAllInReview
                        let place = workspace.space.rawValue
                        let action = kept ? "Review" : cleaned ? "Removal" : "Rule Change"
                        if kept {
                            Text("Reviewed \(place) mail stayed in Focus.")
                        } else {
                            Text(cleaned ? "Mail removed from Focus in \(place)." : "Rule saved in \(place).")
                        }
                        Spacer()
                        Button("Undo \(action)") { undo(in: workspace) }
                            .keyboardShortcut("z", modifiers: .command)
                            .accessibilityLabel("Undo \(action.lowercased()) in \(place)")
                    }
                }
                if workspace.connection == nil {
                    Text("This is sample mail. Connect an account to sort your own mail as it arrives.")
                        .foregroundStyle(.secondary)
                }
            }
            if !rules.isEmpty || preferences.isEmpty {
                Section {
                    if rules.isEmpty {
                        Text("No rules yet. Create one here or from an email’s ••• menu.").foregroundStyle(.secondary)
                            .accessibilityLabel(
                                "No rules yet. Create one here or from an email’s More Actions menu.")
                    }
                    ForEach(rules) { rule in
                        RuleRow(rule: rule) {
                            Button("Edit…") { draft = RuleDraft(editing: rule) }
                                .accessibilityLabel("Edit rule for \(rule.title)")
                        }
                    }
                } footer: {
                    if rules.count > 1 {
                        Text("The most specific rule wins. If two are equally specific, the newest wins.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if !suggested.isEmpty {
                Section("Suggested rules") {
                    ForEach(suggested) { rule in
                        RuleRow(rule: rule) {
                            Button("Turn On") { turnOn(rule, in: workspace) }
                                .accessibilityLabel("Turn on \(rule.title)")
                        }
                    }
                }
            }
            if !preferences.isEmpty {
                Section {
                    ForEach(preferences) { rule in
                        RuleRow(rule: rule) {
                            Button("Edit…") { draft = RuleDraft(editing: rule) }
                                .accessibilityLabel("Edit choice for \(rule.title)")
                        }
                    }
                } header: {
                    Text("What matters to you")
                } footer: {
                    Text("Your rules take priority over these choices. Editing one turns it into a rule.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func account(_ workspace: Workspace) -> some View {
        if choices.count > 1 {
            Picker("Account", selection: Binding(get: { workspace.space }, set: { chosen = $0 })) {
                ForEach(choices, id: \.space) { choice in
                    Text(verbatim: "\(choice.space.rawValue) · \(choice.sender)").tag(choice.space)
                }
            }
            .labelsHidden().lineLimit(1).truncationMode(.middle)
            .padding(.leading, -Self.borderlessPopUpTextInset)
            .help(workspace.sender)
            .accessibilityLabel("Account")
            .onChange(of: chosen) { problem = nil }
        } else {
            Label {
                Text(verbatim: "\(workspace.space.rawValue) · \(workspace.sender)").lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: workspace.space.symbol)
            }
            .font(.headline)
        }
    }

    private func turnOn(_ rule: MailRule, in workspace: Workspace) {
        do {
            try workspace.saveRule(rule)
            problem = nil
        } catch {
            problem = Workspace.describeRule(error)
        }
    }

    private func undo(in workspace: Workspace) {
        do {
            try workspace.undoRule()
            problem = nil
        } catch {
            problem = "Couldn’t undo the rule change in \(workspace.space.rawValue). Try again."
        }
    }
}

private struct RuleRow<Action: View>: View {
    let rule: MailRule
    @ViewBuilder let action: Action

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: rule.title).font(.headline).lineLimit(2)
                if let source = rule.source {
                    Text(verbatim: "From " + source).lineLimit(1).truncationMode(.middle).help(source)
                }
                Text(verbatim: rule.effect).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            action.accessibilityHint(Text(verbatim: rule.effect))
        }
        .padding(.vertical, 2)
    }
}
