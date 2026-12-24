import MailCore
import SwiftUI

struct FocusRuleEditor: View {
    let account: FocusLabAccount
    let message: FocusMessage
    @Environment(\.dismiss) private var dismiss
    @State private var specific = true
    @State private var include: Bool?
    @State private var category: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New \(account.space.rawValue) Rule").font(.title2.bold())
            Form {
                LabeledContent("From", value: message.address)
                if let kind = message.kind {
                    Picker("Apply to", selection: $specific) {
                        Text(kind).tag(true)
                        Text("All mail from this sender").tag(false)
                    }
                }
                Picker("Focus", selection: $include) {
                    Text("No change").tag(Bool?.none)
                    Text("Always include").tag(Optional(true))
                    Text("Always exclude").tag(Optional(false))
                }
                Picker("Category", selection: $category) {
                    Text("No change").tag(String?.none)
                    ForEach(account.inbox.categories, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
            }
            Text("Only future messages will change. A rule for a specific type takes priority over a sender rule.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save Rule") {
                    let rule = FocusRule(
                        address: message.address, kind: specific ? message.kind : nil,
                        category: category, include: include)
                    account.run(.change(.addRule(rule)))
                    dismiss()
                }
                .disabled(include == nil && category == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

struct FocusRules: View {
    let account: FocusLabAccount
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(account.space.rawValue) Rules").font(.title2.bold())
            if account.inbox.rules.isEmpty {
                ContentUnavailableView(
                    "No rules yet", systemImage: "slider.horizontal.3",
                    description: Text("Open a message and choose Always… to make a rule for future mail."))
            } else {
                Text("Newest first. The most recent rule wins for the same sender and message type.")
                    .foregroundStyle(.secondary)
                List(account.inbox.rules.reversed()) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.address).font(.headline)
                            Text(rule.kind ?? "All mail from this sender")
                            Text(effect(rule)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Delete Rule", systemImage: "trash") {
                            account.run(.change(.deleteRule(rule.id)))
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(account.busy)
                        .help("Delete rule")
                    }
                    .padding(.vertical, 6)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460, height: 375)
    }

    private func effect(_ rule: FocusRule) -> String {
        let focus = rule.include.map { $0 ? "Always in Focus" : "Always outside Focus" }
        return [focus, rule.category].compactMap(\.self).joined(separator: " · ")
    }
}

struct FocusCategoryEditor: View {
    let account: FocusLabAccount
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = account.inbox.categories + ["Uncategorized", "Focus", "All Mail", "Review"]
        let duplicate = existing.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        VStack(alignment: .leading, spacing: 14) {
            Text("New \(account.space.rawValue) Category").font(.headline)
            TextField("Category name", text: $name)
            if duplicate {
                Text("That name is already in use.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Add") {
                    account.run(.change(.addCategory(trimmed)))
                    dismiss()
                }
                .disabled(trimmed.isEmpty || duplicate)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
