import MailApp
import MailCore
import SwiftUI

struct PreviewApp: App {
    @NSApplicationDelegateAdaptor(DraftTermination.self) private var termination
    private let model: PreviewModel

    init() {
        do {
            let info = Bundle.main.infoDictionary ?? [:]
            let root =
                (info["DelightPreviewRoot"] as? String).map { URL(filePath: $0) }
                ?? URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../../../../.local/private-reading/preview").standardizedFileURL
            let configuration = try RelayConfiguration.selected(
                arguments: CommandLine.arguments, bundled: info["DelightPreviewRelay"])
            model = try PreviewModel(
                root: root, services: PreviewServices(executable: Demo.executable, configuration: configuration))
        } catch {
            LabCommand.write("Couldn’t open the preview. \(error.localizedDescription)\n", to: .standardError)
            if Bundle.main.bundleURL.pathExtension == "app" {
                let alert = NSAlert()
                alert.messageText = "Couldn’t open the privacy preview"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            exit(EXIT_FAILURE)
        }
        termination.beforeQuit = { [model] in await model.shutdown() }
        model.toggleRelay()
    }

    var body: some Scene {
        MailScene(model.session)
            .environment(termination)
            .defaultLaunchBehavior(.presented)
        Window("What Each Party Sees", id: "parties") {
            PreviewControls(model: model)
        }
        .defaultSize(width: 510, height: 680)
        .defaultLaunchBehavior(.presented)
    }
}

@Observable
final class PreviewModel {
    static let suite = "com.jkufa.Delight.privacy-preview"
    static let schedule = FetchSchedule(
        delay: LabModel.visibleSchedule.delay, spacing: LabModel.visibleSchedule.spacing,
        retries: [.seconds(10), .seconds(30)])
    let session: MailSession
    let services: PreviewServices
    private let mail: PreviewMail
    private(set) var ledger = RunningLedger()
    private(set) var problem: String?
    private(set) var busy = false
    private var action: Task<Void, Never>?
    private var polling: Task<Void, Never>?

    init(root: URL, services: PreviewServices) throws {
        self.services = services
        mail = try PreviewMail(root: root)
        session = MailSession(
            preview: MailPreview(
                accounts: mail.accounts, root: root, defaultsSuite: Self.suite,
                images: services.images(schedule: Self.schedule)))
    }

    func deliver(_ provider: MailProvider) {
        perform {
            try await self.mail.mailbox(provider).deliver()
            self.session.refresh()
        }
    }

    func toggleRelay() {
        perform {
            if self.services.running {
                try await self.refresh()
                await self.services.stopRelay()
            } else {
                try await self.services.start()
            }
        }
    }

    func clear() {
        perform {
            _ = try await self.services.drain()
            self.ledger = RunningLedger()
            self.services.clearLink()
        }
    }

    private func perform(_ change: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        polling?.cancel()
        action = Task {
            await polling?.value
            do {
                problem = nil
                try await change()
            } catch {
                problem = error.localizedDescription
            }
            busy = false
            polling = Task { await poll() }
        }
    }

    private func refresh() async throws {
        let new = try await services.drain()
        if new.counts != Ledger().counts { ledger.add(new) }
        if let failure = await services.relay.problem { problem = failure }
    }

    private func poll() async {
        while !Task.isCancelled {
            do {
                try await refresh()
                try await Task.sleep(for: .milliseconds(300))
            } catch is CancellationError {
                return
            } catch {
                problem = "A local service stopped. Start the relay again."
                await services.shutdown()
                return
            }
        }
    }

    func shutdown() async {
        await action?.value
        polling?.cancel()
        await polling?.value
        await services.shutdown()
    }
}

private struct PreviewControls: View {
    let model: PreviewModel
    @State private var provider = MailProvider.gmail

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Deliver to", selection: $provider) {
                        Text("Work · Gmail").tag(MailProvider.gmail)
                        Text("Personal · iCloud").tag(MailProvider.iCloud)
                    }
                    Button("Deliver Mail", systemImage: "plus") { model.deliver(provider) }
                }
                HStack {
                    Button(model.services.running ? "Stop Relay" : "Start Relay", action: model.toggleRelay)
                    Spacer()
                    Button("Clear", action: model.clear)
                }
                Text(model.services.note).font(.callout).foregroundStyle(.secondary)
                if let link = model.services.clickedLink {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Link clicked. Delight would open this address in your browser.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text(verbatim: link.absoluteString)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                }
                if let problem = model.problem {
                    Text(problem).foregroundStyle(.red)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(model.busy)
            .padding()
            Divider()
            if model.services.configuration == nil {
                LedgerView(ledger: model.ledger)
            } else {
                ContentUnavailableView(
                    "Configured relay", systemImage: "network",
                    description: Text("This Mac can’t inspect the configured services’ logs."))
            }
        }
        .frame(minWidth: 400, minHeight: 440)
    }
}
