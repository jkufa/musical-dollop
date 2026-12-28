import MailCore
import SwiftUI

struct FocusReview: View {
    let setup: FocusSetup
    let onClose: () -> Void

    var body: some View {
        let count = setup.removalCount
        let retry = setup.canRetryExceptions
        SetupPage(
            title: "Review earlier mail",
            detail: "Your choices are saved. Checked emails will leave Focus. Uncheck any you want to keep.",
            status: setup.problem ?? "Everything stays in All Mail.", isError: setup.problem != nil
        ) {
            ForEach(setup.reviewing) { AccountReview(account: $0, showsName: setup.accounts.count > 1) }
        } actions: {
            Button(setup.closeTitle, role: .cancel, action: onClose).keyboardShortcut(.cancelAction)
            Button(retry ? "Retry Saving Exceptions" : "Remove \(count) from Focus") {
                if setup.removeSelected() { onClose() }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .help(retry ? "Save the emails you chose to keep (⌘↩)" : "Remove checked mail from Focus (⌘↩)")
            .disabled(count == 0 && !retry)
        }
    }
}

private struct AccountReview: View {
    @Bindable var account: FocusSetup.Account
    let showsName: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsName {
                Label {
                    Text(verbatim: account.name).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: account.id.symbol).accessibilityHidden(true)
                }
                .font(.headline).accessibilityAddTraits(.isHeader)
            }
            if account.composing {
                Text("Finish or fold your draft to change mail already here.").foregroundStyle(.secondary)
            }
            ForEach(account.groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: group.preference.title).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(group.items.count == 1 ? "1 email" : "\(group.items.count) emails")
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    SetupRows(items: group.items) { item in
                        ReviewRow(
                            item: item, space: account.id, removes: removes(item),
                            preview: { account.workspace.session.mail.previewText(of: item.id) })
                    }
                }
            }
            .disabled(account.composing)
        }
    }

    private func removes(_ item: FocusCleanup.Item) -> Binding<Bool> {
        Binding(
            get: { !account.composing && !account.kept.contains(item.id) },
            set: { remove in
                if remove { account.kept.remove(item.id) } else { account.kept.insert(item.id) }
            })
    }
}

private struct ReviewRow: View {
    let item: FocusCleanup.Item
    let space: MailSpace
    @Binding var removes: Bool
    let preview: () -> String
    @State private var expanded = false
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(isOn: $removes) {
                    SetupRowLabel(
                        sender: item.sender, subject: item.subject,
                        trailing: removes ? item.timestamp : "Stays in Focus")
                }
                .toggleStyle(.checkbox)
                .accessibilityLabel(in: space)
                .accessibilityHint("Checked mail leaves Focus")
                Button {
                    withAnimation(theme.motion(reduceMotion: reduceMotion).disclosure) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                        .accessibilityHidden(true)
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Hide preview" : "Show preview")
                .accessibilityLabel(
                    (expanded ? "Hide preview of " : "Show preview of ")
                        + (item.subject.isEmpty ? "email with no subject" : item.subject) + " in \(space.rawValue)")
            }
            if expanded {
                let text = preview()
                Text(verbatim: text.isEmpty ? "No preview available." : text)
                    .foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
        }
    }
}
