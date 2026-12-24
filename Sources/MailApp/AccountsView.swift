import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct MailboxStatus: View {
    let workspace: Workspace
    let mailbox: ConnectedMailbox

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: workspace.sender).lineLimit(1).truncationMode(.middle).help(workspace.sender)
                Spacer(minLength: 2)
                if mailbox.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Refresh Mail", systemImage: "arrow.clockwise") { workspace.refreshMail() }
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("Refresh Mail (⌥⌘R)")
                }
            }
            if let problem = mailbox.problem {
                Text(problem).fixedSize(horizontal: false, vertical: true)
            } else if let last = mailbox.lastChecked {
                Text("Updated \(last, style: .time)")
            }
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 10)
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

    private var editing: Bool { editingAlias || editingJev != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Accounts").font(.title2.bold())
            Text(
                "Load up to 50 Gmail threads or 50 iCloud messages. Filing and drafts stay on this Mac."
            )
            ForEach(MailProvider.allCases, id: \.self) { provider in
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(provider.rawValue + " · " + provider.space.rawValue).font(.headline)
                        if let workspace = accounts.connected[provider.space], let mailbox = workspace.connection {
                            connected(workspace, mailbox: mailbox)
                        } else if accounts.unavailable.contains(provider) {
                            Button("Remove unavailable login from Keychain…") { forgotten = provider }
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
            Text(
                "Sending starts paused at launch. Keep Delight open to send. Logins stay in Keychain."
            )
            .font(.callout).foregroundStyle(.secondary)
            if let problem = accounts.problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("Use Sample Mail") {
                    accounts.showSamples()
                    accounts.presented = false
                }
                Spacer()
                Button("Done") { accounts.presented = false }.keyboardShortcut(.cancelAction)
            }.disabled(task != nil || editing)
        }
        .padding(24).frame(width: 530).fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(task != nil || editing)
        .fileImporter(isPresented: $choosingClient, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            perform(.gmail) {
                let credentials = try await GoogleSignIn.connect(clientFile: url)
                try await accounts.install(.google(credentials), connect: true)
            }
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
            Text("This removes the login and any Jev key from Keychain. Drafts, queued mail and cached mail remain.")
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
            Text(
                removal?.jevSettings?.mayHoldKey == true
                    ? "This turns off suggestions and removes the login and Jev key from Keychain."
                        + " Cached mail and drafts stay on this Mac."
                    : "This removes the Keychain login. Cached mail and drafts stay on this Mac.")
        }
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
                    perform(.iCloud) { try await accounts.install(login, connect: true) }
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
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: workspace.sender).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Open") {
                    accounts.select(workspace)
                    accounts.presented = false
                }
                Button("Disconnect…") { removal = workspace }
                    .disabled(queued > 0 || mailbox.sending != nil)
            }.disabled(editing)
            if mailbox.identity.provider == .iCloud {
                AliasField(accounts: accounts, workspace: workspace, mailbox: mailbox, editing: $editingAlias)
                    .disabled(queued > 0 || mailbox.sending != nil || editingJev != nil)
            }
            Toggle("Enable real sending for this session", isOn: $mailbox.sendingEnabled)
                .disabled(mailbox.sending != nil || editing)
            if queued > 0 {
                Text(
                    "\(queued) queued. Undo queued sends to change aliases or disconnect."
                        + " Enabling sending resumes delivery."
                ).font(.caption)
            }
            if let settings = workspace.jevSettings {
                let provider = mailbox.identity.provider
                Divider()
                JevConsent(
                    settings: settings, problem: workspace.jevProblem,
                    editing: Binding(
                        get: { editingJev == provider },
                        set: { editingJev = $0 ? provider : nil })
                )
                .disabled(editingAlias || (editingJev != nil && editingJev != provider))
            }
        }.disabled(task != nil)
    }

    private func perform(_ provider: MailProvider, operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        accounts.problem = nil
        accounts.busy = provider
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
            Text(invalid ? "Enter a single email address." : "Use an address set up in iCloud Mail. Clear to reset.")
                .font(.caption).foregroundStyle(.secondary)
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
                Text(failure).font(.caption).foregroundStyle(.red)
            } else if !enabled && settings.mayHoldKey && !saving {
                Text("Suggestions are off. The Jev key may still be in Keychain.").font(.caption).foregroundStyle(.red)
            } else if enabled, let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
        }.disabled(saving)
    }

    @ViewBuilder private var controls: some View {
        if !enabled && settings.mayHoldKey {
            Button("Remove Key") { turnOff() }
        }
        Button(enabled ? "Replace Key…" : "Set Up…") {
            failure = nil
            editing = true
        }
        if enabled {
            Button("Turn Off") { turnOff() }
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
