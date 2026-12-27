import Foundation
@_spi(Pacing) import MailCore
import Observation
import PrivacyParties
import PrivateReading

struct LabMessage: Identifiable {
    let id: String
    let subject: String
    let message: MailMessage
    let markup: String
    let html: ReaderHTML
}

private actor RelaySwitch {
    private var client: RelayClient?

    func connect(_ port: Int?) {
        client = port.flatMap { URL(string: "http://[::1]:\($0)/relay") }.map(RelayClient.init)
    }

    func send(_ body: Data) async throws -> Data {
        guard let client else { throw ImageRelayError.unsent }
        return try await client.send(body)
    }
}

@Observable
final class LabModel {
    enum Phase: Equatable {
        case starting
        case ready
        case failed(String)
    }

    struct FollowedLink: Equatable {
        let original: URL
        let cleaned: URL
    }

    static let account = "reader@example.org"
    static let visibleSchedule = FetchSchedule(
        delay: .seconds(2)...(.seconds(5)), spacing: .milliseconds(300)...(.milliseconds(900)))

    private(set) var phase = Phase.starting
    private(set) var messages: [LabMessage] = []
    private(set) var ledger = RunningLedger()
    private(set) var summary = ImageSummary()
    private(set) var opens = 0
    private(set) var link: FollowedLink?
    private(set) var protection: Protection
    private(set) var relayRunning = false
    private(set) var selection: String?
    private(set) var busy = false

    private let relaySwitch = RelaySwitch()
    private var running: Task<Void, Never>?
    private var comparison: Task<Void, Never>?
    private var sender: Service?
    private var gateway: Service?
    private var relay: Service?
    private var images: PrivateImages?
    private var deliveries = 0
    private let executable: URL?
    private let schedule: FetchSchedule

    static let messageLimit = 20

    init(
        executable: URL? = Bundle.main.executableURL, schedule: FetchSchedule = visibleSchedule,
        protection: Protection = .background
    ) {
        self.protection = protection
        self.executable = executable
        self.schedule = schedule
    }

    var selected: LabMessage? { messages.first { $0.id == selection } }

    func start() async {
        do {
            guard let executable else { throw Demo.Failure(reason: "No executable") }
            let sender = try await Service.launch(.sender, executable: executable)
            self.sender = sender
            let gateway = try await Service.launch(
                .gateway(origins: Demo.origins(port: sender.ports[0])), executable: executable)
            self.gateway = gateway
            guard let configuration = await gateway.process.keyConfiguration else {
                throw Demo.Failure(reason: "The gateway has no key.")
            }
            images = PrivateImages(
                recipient: Self.account, key: try GatewayKey(configuration: configuration), protection: protection,
                schedule: schedule, transport: { [relaySwitch] in try await relaySwitch.send($0) })
            try await startRelay()
            phase = .ready
            deliver()
            while !Task.isCancelled {
                try await refresh()
                try await Task.sleep(for: .milliseconds(400))
            }
        } catch is CancellationError {
            await stop()
        } catch {
            phase = .failed("\(error)")
            await stop()
        }
    }

    func stop() async {
        await running?.value
        await images?.erase()
        await relaySwitch.connect(nil)
        for service in [relay, gateway, sender] { await service?.stop() }
        (relay, gateway, sender, images) = (nil, nil, nil, nil)
        (messages, selection, link, opens) = ([], nil, nil, 0)
        (ledger, summary, relayRunning) = (RunningLedger(), ImageSummary(), false)
        if phase == .ready { phase = .starting }
    }

    func deliver() {
        deliveries += 1
        let token = "copy\(deliveries)x7k2m"
        let arrivals = [
            SyntheticMail.newsletter(for: Self.account, token: token),
            SyntheticMail.receipt(for: Self.account, token: token),
        ].compactMap(Self.prepare)
        messages = Array((arrivals + messages).prefix(Self.messageLimit))
        guard protection == .background else { return }
        Task { [images] in
            for item in arrivals { await images?.receive(item.html) }
        }
    }

    func open(_ id: String?) {
        guard selection != id else { return }
        selection = id
        link = nil
        summary = ImageSummary()
        if id != nil { opens += 1 }
    }

    func protect(_ protection: Protection) {
        self.protection = protection
        if protection == .strict { comparison?.cancel() }
        Task { [images] in await images?.protect(protection) }
    }

    func toggleRelay() {
        perform { model in
            if let relay = model.relay {
                model.relay = nil
                model.relayRunning = false
                await model.relaySwitch.connect(nil)
                model.ledger.add(Ledger(relay: try await relay.drain()))
                await relay.stop()
            } else {
                try await model.startRelay()
            }
        }
    }

    func loadDirectly() {
        guard !busy, protection == .background, let html = selected?.html, let port = sender?.ports.last else { return }
        perform { _ in
            _ = await ReaderImages.load(html.images, inline: [:]) { url, _ in
                await DirectLoad.fetch(url, port: port)
            }
        }
        comparison = running
    }

    func follow(_ url: URL) {
        link = FollowedLink(original: url, cleaned: LinkCleaner.clean(url))
    }

    func load(_ sources: [String], inline: [String: Data]) async -> [Int: ReaderImage] {
        await images?.open(sources, inline: inline) ?? [:]
    }

    private func perform(_ work: @escaping (LabModel) async throws -> Void) {
        guard !busy else { return }
        busy = true
        running = Task {
            do { try await work(self) } catch { phase = .failed("\(error)") }
            busy = false
        }
    }

    private func startRelay() async throws {
        guard let gateway, let executable else { return }
        let relay = try await Service.launch(.relay(gatewayPort: gateway.ports[0]), executable: executable)
        self.relay = relay
        await relaySwitch.connect(relay.ports[0])
        relayRunning = true
    }

    private func refresh() async throws {
        guard let gateway, let sender else { return }
        let new = Ledger(
            relay: try await relay?.drain() ?? [], gateway: try await gateway.drain(), sender: try await sender.drain())
        if new.counts != Ledger().counts { ledger.add(new) }
        guard let selected, let images else { return }
        let summary = await images.summary(for: selected.html)
        if selection == selected.id, summary != self.summary { self.summary = summary }
    }

    private static func prepare(_ mail: SyntheticMail) -> LabMessage? {
        guard
            let thread = WireMail.threads([RemoteMessage(id: mail.id, raw: mail.raw, unread: true)], account: account)
                .first,
            let message = thread.messages.last, let markup = SyntheticMail.markup(of: message),
            let html = ReaderHTML.prepare(markup)
        else { return nil }
        return LabMessage(id: mail.id, subject: thread.subject, message: message, markup: markup, html: html)
    }
}
