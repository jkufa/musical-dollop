import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct MailboxStatus: View {
    let workspace: Workspace
    let mailbox: ConnectedMailbox
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: workspace.sender).lineLimit(1).truncationMode(.middle).help(workspace.sender)
                    if mailbox.problem == nil, let last = mailbox.lastChecked {
                        Text("Updated \(last, style: .time)")
                    }
                }
                Spacer(minLength: 0)
                if mailbox.refreshing {
                    ProgressView().controlSize(.small).frame(width: theme.toolTarget, height: theme.toolTarget)
                        .accessibilityLabel("Refreshing mail")
                } else {
                    Button("Refresh Mail", systemImage: "arrow.clockwise") { workspace.refreshMail() }
                        .buttonStyle(ToolbarIconStyle()).help("Refresh Mail (⌥⌘R)")
                }
            }
            if let problem = mailbox.problem {
                Text(problem).fixedSize(horizontal: false, vertical: true).padding(.trailing, 9)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.leading, 18).padding(.trailing, 9).padding(.bottom, 8)
    }
}

struct AccountsView: View {
    @Bindable var accounts: AccountCenter
    @State private var address = ""
    @State private var password = ""
    @State private var choosingClient = false
    @State private var editingAlias = false
    @State private var editingJev: MailProvider?
    @State private var task: Task<Void, Never>?
    @State private var removal: Workspace?
    @State private var forgotten: MailProvider?
    @State private var ruleDraft: RuleDraft?
    @State private var ruleSpace: MailSpace?
    @State private var attempted: MailProvider?
    @FocusState private var focused: SendingControl?

    private struct SendingControl: Hashable { let provider: MailProvider }

    private var editing: Bool { editingAlias || editingJev != nil }

    private var needsAttention: MailProvider? {
        attempted ?? accounts.providers.first(where: accounts.unavailable.contains)
    }

    var body: some View {
        Group {
            if let setup = accounts.focusSetup {
                FocusSetupView(setup: setup, onClose: accounts.closeFocusSetup)
            } else {
                settings
            }
        }
        .frame(width: 530, height: 520)
        .interactiveDismissDisabled(
            task != nil || editing || ruleDraft != nil || accounts.focusSetup != nil)
    }

    private var settings: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $accounts.section) {
                ForEach(SettingsSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(task != nil || editing || ruleDraft != nil)
            .padding(.vertical, 14)
            Divider()
            switch accounts.section {
            case .accounts:
                ScrollViewReader { list in
                    ScrollView { accountList.padding(SettingsSection.inset) }
                        .onChange(of: accounts.problem, initial: true) {
                            if let provider = accounts.requestedSending {
                                list.scrollTo(SendingControl(provider: provider), anchor: .center)
                            } else if accounts.problem != nil, let needsAttention {
                                list.scrollTo(needsAttention)
                            }
                        }
                        .onceSheetTakesKeyboard {
                            guard let provider = accounts.requestedSending else { return }
                            focused = SendingControl(provider: provider)
                            accounts.finishShowingSending()
                        }
                }
                if let problem = accounts.problem { SettingsProblem(message: problem) }
            case .rules: RulesPane(accounts: accounts, draft: $ruleDraft, chosen: $ruleSpace)
            }
            if ruleDraft == nil {
                Divider()
                footer
            }
        }
        .fileImporter(isPresented: $choosingClient, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            connect(.gmail) { try await accounts.connectGoogle(clientFile: url) }
        }
        .alert(
            "Remove unavailable login?",
            isPresented: Binding(get: { forgotten != nil }, set: { if !$0 { forgotten = nil } })
        ) {
            Button("Remove", role: .destructive) {
                if let forgotten { perform(forgotten) { try await accounts.forgetUnavailable(forgotten) } }
            }
            Button("Cancel", role: .cancel) { forgotten = nil }
        } message: {
            Text(
                "This removes the login, any Jev key and any privately loaded images."
                    + " Drafts, queued mail and cached mail remain.")
        }
        .alert("Disconnect account?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }))
        {
            Button("Disconnect", role: .destructive) {
                if let removal, let provider = removal.connection?.identity.provider {
                    perform(provider) { try await accounts.disconnect(removal) }
                }
            }
            Button("Cancel", role: .cancel) { removal = nil }
        } message: {
            if accounts.isPreview {
                Text("Synthetic mail and drafts stay on this Mac. You can reconnect at any time.")
            } else {
                Text(
                    removal?.jevSettings?.mayHoldKey == true
                        ? "This turns off suggestions and removes the login and Jev key from Keychain."
                            + " Cached mail and drafts stay on this Mac."
                        : "This removes the Keychain login. Cached mail and drafts stay on this Mac.")
            }
            if removal?.privacy.mode == .background { Text("Privately loaded images are removed.") }
        }
    }

    private var accountList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if accounts.isPreview {
                Text("This preview uses synthetic mail only. Sending and Delight suggestions are off.")
            } else {
                Text("Load up to 50 Gmail threads or 50 iCloud messages. Filing and drafts stay on this Mac.")
            }
            if !accounts.connected.isEmpty {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("What matters to you?").font(.headline)
                            Text("Choose which kinds of mail stay in Focus.").foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 12)
                        Button("Choose…") { accounts.openFocusSetup(fromAccounts: true) }
                            .accessibilityLabel("Choose what matters to you")
                            .disabled(task != nil || editing)
                    }
                    .padding(8)
                }
            }
            ForEach(accounts.providers, id: \.self) { provider in
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(provider.rawValue + " · " + provider.space.rawValue).font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if let workspace = accounts.connected[provider.space], let mailbox = workspace.connection {
                            connected(workspace, mailbox: mailbox)
                        } else if accounts.isPreview {
                            Button("Connect Synthetic Account") {
                                connect(provider) { try await accounts.connectSynthetic(provider) }
                            }
                            .accessibilityLabel("Connect Synthetic Account for \(provider.rawValue)")
                            .disabled(task != nil)
                        } else if accounts.unavailable.contains(provider) {
                            Button("Remove unavailable login from Keychain…") { forgotten = provider }
                                .accessibilityLabel(
                                    "Remove unavailable login from Keychain for \(provider.rawValue)"
                                )
                                .disabled(task != nil)
                        } else if provider == .gmail {
                            Button("Choose Google Desktop client JSON…") { choosingClient = true }
                                .disabled(task != nil || editing)
                        } else {
                            appleLogin
                        }
                        if accounts.busy == provider {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("Updating account…")
                                if accounts.connected[provider.space] == nil && !accounts.unavailable.contains(provider)
                                {
                                    Button("Cancel") { task?.cancel() }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
            }
            if !accounts.isPreview {
                Text("Sending starts paused at launch. Keep Delight open to send. Logins stay in Keychain.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Use Sample Mail") {
                accounts.showSamples()
                accounts.presented = false
            }
            Spacer()
            Button("Done") { accounts.presented = false }.keyboardShortcut(.cancelAction)
        }.disabled(task != nil || editing)
            .padding(.horizontal, SettingsSection.inset).padding(.vertical, 14)
    }

    private var appleLogin: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Primary iCloud Mail address", text: $address)
            SecureField("App-specific password", text: $password)
            HStack {
                Button("Connect iCloud") {
                    let login = AccountLogin.apple(
                        address: address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                        password: password)
                    password = ""
                    connect(.iCloud) { try await accounts.install(login, connect: true) }
                }.disabled(address.isEmpty || password.isEmpty)
                if let url = URL(string: "https://account.apple.com") {
                    Link("Create an app-specific password", destination: url)
                }
            }
        }.disabled(task != nil)
    }

    private func connected(_ workspace: Workspace, mailbox: ConnectedMailbox) -> some View {
        @Bindable var mailbox = mailbox
        let queued = workspace.session.outbox.count { $0.state == .queued }
        let provider = mailbox.identity.provider
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: workspace.sender).lineLimit(1).truncationMode(.middle)
                    .help(workspace.sender)
                Spacer()
                Button("Open") {
                    accounts.select(workspace)
                    accounts.presented = false
                }
                .accessibilityLabel("Open \(provider.rawValue)")
                Button("Disconnect…") { removal = workspace }
                    .accessibilityLabel("Disconnect \(provider.rawValue)")
                    .disabled(queued > 0 || mailbox.sending != nil)
            }.disabled(editing)
            if !accounts.isPreview {
                if provider == .iCloud {
                    AliasField(accounts: accounts, workspace: workspace, mailbox: mailbox, editing: $editingAlias)
                        .disabled(queued > 0 || mailbox.sending != nil || editingJev != nil)
                }
                Toggle("Enable real sending for this session", isOn: $mailbox.sendingEnabled)
                    .accessibilityLabel("Enable real sending for this session from \(provider.rawValue)")
                    .focused($focused, equals: SendingControl(provider: provider))
                    .id(SendingControl(provider: provider))
                    .disabled(mailbox.sending != nil || editing)
                if queued > 0 {
                    Text(
                        "\(queued) queued. Undo queued sends to change aliases or disconnect."
                            + " Enabling sending resumes delivery."
                    ).font(.caption)
                }
            }
            ImagePreferences(workspace: workspace)
            if let settings = workspace.jevSettings {
                Divider()
                JevConsent(
                    settings: settings, provider: provider, problem: workspace.jevProblem,
                    editing: Binding(
                        get: { editingJev == provider },
                        set: { editingJev = $0 ? provider : nil })
                )
                .disabled(editingAlias || (editingJev != nil && editingJev != provider))
            }
        }.disabled(task != nil)
    }

    private func connect(_ provider: MailProvider, operation: @escaping @MainActor () async throws -> Void) {
        perform(provider) {
            try await operation()
            accounts.offerFocusSetup(for: provider)
        }
    }

    private func perform(_ provider: MailProvider, operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        accounts.problem = nil
        accounts.busy = provider
        attempted = provider
        task = Task {
            defer {
                accounts.busy = nil
                task = nil
            }
            do { try await operation() } catch { accounts.problem = AccountCenter.describe(error) }
        }
    }
}

private struct AliasField: View {
    let accounts: AccountCenter
    let workspace: Workspace
    let mailbox: ConnectedMailbox
    @State private var input = ""
    @Binding var editing: Bool
    @State private var invalid = false

    var body: some View {
        if editing {
            HStack {
                TextField("iCloud alias or custom domain address", text: $input)
                    .accessibilityLabel("Default From address")
                    .onSubmit(save)
                Button("Save", action: save)
                Button("Cancel") { editing = false }
            }
            Group {
                if invalid {
                    ProblemLabel("Enter a single email address.")
                } else {
                    Text("Use an address set up in iCloud Mail. Clear to reset.").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        } else {
            HStack {
                Text("From").foregroundStyle(.secondary)
                Text(verbatim: workspace.defaultSender).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(mailbox.alias == nil ? "Add alias…" : "Change…") {
                    mailbox.sendingEnabled = false
                    input = mailbox.alias ?? ""
                    invalid = false
                    editing = true
                }
            }
        }
    }

    private func save() {
        do {
            try accounts.setAlias(input, for: workspace)
            editing = false
        } catch {
            invalid = true
        }
    }
}

private struct JevConsent: View {
    let settings: JevSettings
    let provider: MailProvider
    let problem: String?
    @Binding var editing: Bool
    @State private var key = ""
    @State private var failure: String?
    @State private var saving = false

    private var enabled: Bool { settings.enabledSince != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Delight suggestions").foregroundStyle(.secondary)
                Text(enabled ? "On" : "Off")
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                if !editing { controls }
            }
            if editing { form }
            if let failure {
                ProblemLabel(failure).font(.caption)
            } else if !enabled && settings.mayHoldKey && !saving {
                ProblemLabel("Suggestions are off. The Jev key may still be in Keychain.").font(.caption)
            } else if enabled, let problem {
                ProblemLabel(problem).font(.caption)
            }
        }.disabled(saving)
    }

    @ViewBuilder private var controls: some View {
        if !enabled && settings.mayHoldKey {
            Button("Remove Key") { turnOff() }
                .accessibilityLabel("Remove Key for \(provider.rawValue) suggestions")
        }
        Button(enabled ? "Replace Key…" : "Set Up…") {
            failure = nil
            editing = true
        }
        .accessibilityLabel(
            enabled ? "Replace Key for \(provider.rawValue) suggestions" : "Set Up \(provider.rawValue) suggestions")
        if enabled {
            Button("Turn Off") { turnOff() }
                .accessibilityLabel("Turn Off \(provider.rawValue) suggestions")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                "Until you turn this off, even after a restart, Delight sends Jev (typesafe.ai)"
                    + " the subject and text of new incoming email for this account,"
                    + " including any quoted replies, along with your category names. It sends an older email"
                    + " only when you choose Ask Delight. Attachments are never sent."
                    + " You approve each category and Focus change separately."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                SecureField("Jev API key", text: $key).onSubmit(save)
                Button(enabled ? "Replace" : "Turn On", action: save).disabled(key.isEmpty)
                Button("Cancel") {
                    key = ""
                    failure = nil
                    editing = false
                }
            }
            Text("The key stays in Keychain on this Mac.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func save() {
        guard !key.isEmpty else { return }
        let entered = key
        key = ""
        perform("Couldn’t save the key in Keychain. Enter it again to retry.") {
            try await settings.enable(key: entered)
            editing = false
        }
    }

    private func turnOff() {
        perform("Suggestions are off. Couldn’t remove the Jev key from Keychain. Try again.") {
            try await settings.disable()
        }
    }

    private func perform(_ message: String, operation: @escaping () async throws -> Void) {
        guard !saving else { return }
        failure = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                try await operation()
            } catch is CancellationError {
                editing = false
            } catch JevSettingsError.invalidKey {
                failure = "That key contains spaces or characters Jev doesn’t accept."
            } catch {
                failure = message
            }
        }
    }
}
