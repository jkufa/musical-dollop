import MailCore
import SwiftUI

struct FocusSetupOffer: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What matters to you?").font(.headline)
                Text("Choose which kinds of mail stay in Focus.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Choose…") { workspace.accounts?.openFocusSetup() }
                    .buttonStyle(.compact)
                    .accessibilityLabel("Choose what matters to you")
                Button("Not Now") { workspace.answerFocusSetup() }
                    .buttonStyle(.compactBorderless)
                    .help("You can choose later in Accounts")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, theme.rowInset + 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.quaternary.opacity(0.5))
        .accessibilityElement(children: .contain)
    }
}

struct FocusSetupView: View {
    let setup: FocusSetup
    let onClose: () -> Void

    var body: some View {
        switch setup.step {
        case .choosing: choices
        case .reviewing: FocusReview(setup: setup, onClose: onClose)
        }
    }

    private var choices: some View {
        SetupPage(
            title: "What matters to you?",
            detail: "Checked mail stays in Focus. Uncheck an example to skip similar new mail.",
            status: setup.problem ?? "Choices stay on this Mac. Earlier mail stays put.",
            isError: setup.problem != nil, accounts: setup.accounts
        ) {
            if setup.isEmpty {
                ContentUnavailableView(
                    "No recent mail to choose from", systemImage: "tray",
                    description: Text("Come back when new mail arrives. Until then, everything stays in Focus.")
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                ForEach(setup.accounts.filter(\.included)) { AccountChoices(account: $0) }
                if !setup.accounts.contains(where: \.included) {
                    Text("No accounts selected. Your mail and existing choices will stay as they are.")
                        .foregroundStyle(.secondary)
                }
            }
        } actions: {
            if setup.isEmpty {
                Button("Done", action: onClose).keyboardShortcut(.cancelAction)
            } else {
                Button(setup.closeTitle, role: .cancel) {
                    setup.skip()
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard !NSApplication.isRepeated() else { return }
                    if setup.save() { onClose() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct SetupPage<Content: View, Actions: View>: View {
    let title: String
    let detail: String
    let status: String
    let isError: Bool
    var accounts: [FocusSetup.Account] = []
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(detail).fixedSize(horizontal: false, vertical: true)
                if accounts.count > 1 || accounts.first?.workspace.session.includedInFocusSetup == false {
                    HStack(spacing: 20) {
                        ForEach(accounts) { account in
                            AccountToggle(account: account)
                        }
                    }
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsSection.inset)
            .padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(SettingsSection.inset)
            }
            Divider()
            HStack {
                Group {
                    if isError {
                        ProblemLabel(status).announced()
                    } else {
                        Text(status).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                actions.fixedSize()
            }
            .padding(.horizontal, SettingsSection.inset)
            .padding(.vertical, 14)
        }
    }
}

struct SetupRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id { Divider().padding(.leading, 36) }
                row(item).padding(.horizontal, 12).padding(.vertical, 9)
            }
        }
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator).allowsHitTesting(false) }
    }
}

struct SetupRowLabel: View {
    let sender: String
    let subject: String
    let trailing: String
    var scope: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: sender).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: trailing).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            Text(verbatim: subject.isEmpty ? "No subject" : subject).lineLimit(2)
            if let scope {
                Text(verbatim: scope).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(scope)
            }
        }
        .padding(.leading, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

extension View {
    func accessibilityLabel(in space: MailSpace) -> some View {
        accessibilityLabel { label in
            label
            Text(space.rawValue)
        }
    }
}

private struct AccountToggle: View {
    @Bindable var account: FocusSetup.Account

    var body: some View {
        Toggle(isOn: $account.included) {
            Label(account.id.rawValue, systemImage: account.id.symbol)
        }
        .toggleStyle(.switch).controlSize(.small)
        .fixedSize()
        .disabled(account.samples.isEmpty)
        .accessibilityLabel("Include \(account.name)")
        .help(
            account.samples.isEmpty ? "No recent mail to choose from yet." : "Turn off to leave this account as it is.")
    }
}

private struct AccountChoices: View {
    let account: FocusSetup.Account

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            name
            if account.samples.isEmpty {
                Text("No recent mail to choose from yet.").foregroundStyle(.secondary)
            } else {
                SetupRows(items: account.samples) { sample in
                    Toggle(isOn: keeps(sample)) {
                        SetupRowLabel(
                            sender: sample.source, subject: sample.example,
                            trailing: account.skipped.contains(sample.id) ? "Skips Focus" : sample.timestamp,
                            scope: sample.scope)
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel(in: account.id)
                }
            }
        }
    }

    private var name: some View {
        Label {
            Text(verbatim: account.name).lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: account.id.symbol).accessibilityHidden(true)
        }
        .font(.headline)
    }

    private func keeps(_ sample: MailSample) -> Binding<Bool> {
        Binding(
            get: { !account.skipped.contains(sample.id) },
            set: { keep in
                if keep { account.skipped.remove(sample.id) } else { account.skipped.insert(sample.id) }
            })
    }
}

extension MailSample {
    fileprivate var source: String { sender.isEmpty ? "Saved choice" : sender }

    fileprivate var example: String {
        guard target == nil, case .kind(let kind) = match else { return subject }
        return kind.title
    }

    fileprivate var scope: String {
        switch match {
        case .kind(.linkedInJobs): "LinkedIn job alerts and recommendations"
        case .kind(.linkedInApplications): "Routine LinkedIn application updates"
        case .kind(.linkedInMessages): "LinkedIn message notifications"
        case .exactSubject(_, let address): "Only this exact subject from " + address
        case .sender(let address), .subject(_, let address): "From " + address
        }
    }
}
