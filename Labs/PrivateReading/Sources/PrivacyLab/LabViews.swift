import MailCore
import PrivateReading
import SwiftUI
import WebKit

struct PrivacyLabApp: App {
    @State private var model = LabModel()

    var body: some Scene {
        Window("Privacy Lab", id: "privacy-lab") {
            PrivacyLab(model: model)
                .frame(minWidth: 1080, minHeight: 640)
                .task { await model.start() }
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
        }
        .defaultSize(width: 1280, height: 820)
    }
}

struct PrivacyLab: View {
    let model: LabModel
    @Environment(\.mailTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            switch model.phase {
            case .starting:
                ProgressView("Starting local services…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                ContentUnavailableView(
                    "The lab stopped", systemImage: "exclamationmark.triangle",
                    description: Text("\(reason) Close the lab and open it again."))
            case .ready:
                HSplitView {
                    messages.frame(minWidth: 230, idealWidth: 260, maxWidth: 320)
                    reader.frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
                    LedgerView(ledger: model.ledger).frame(minWidth: 330, idealWidth: 390, maxWidth: 520)
                }
                Divider()
                footer
            }
        }
        .background(.background)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Label("Synthetic mail", systemImage: "tray.full").font(.headline)
            Divider().frame(height: 20)
            Picker("Remote images", selection: Binding(get: { model.protection }, set: { model.protect($0) })) {
                Text("In Background").tag(Protection.background)
                Text("Never").tag(Protection.strict)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("In Background fetches images after delivery, whether or not you open the message.")
            Spacer()
            Button("Deliver Mail", systemImage: "plus", action: model.deliver)
            Button(
                model.relayRunning ? "Stop Relay" : "Start Relay",
                systemImage: model.relayRunning ? "wifi.slash" : "wifi", action: model.toggleRelay
            )
            .disabled(model.busy)
            .help("See what happens to newly delivered mail when the relay is unavailable.")
            Button("Compare Direct Load", systemImage: "arrow.right.to.line", action: model.loadDirectly)
                .disabled(model.busy || model.selected == nil || model.protection == .strict)
                .help("Send this message’s image requests straight to the synthetic sender, as a direct load would.")
        }
        .disabled(model.phase != .ready)
        .padding(.horizontal, theme.rowInset)
        .frame(height: theme.toolbarHeight)
        .background(.bar)
    }

    private var messages: some View {
        List(selection: Binding(get: { model.selection }, set: { model.open($0) })) {
            ForEach(model.messages) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.message.sender).font(theme.senderFont)
                    Text(item.subject).font(theme.previewFont).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(.vertical, 4)
                .tag(item.id)
            }
        }
    }

    @ViewBuilder private var reader: some View {
        if let item = model.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.subject).font(theme.subjectFont).accessibilityAddTraits(.isHeader)
                    ImageStatus(summary: model.summary, strict: model.protection == .strict)
                    Divider()
                    PrivateMessage(item: item, model: model)
                        .id("\(item.id) \(model.summary.ready) \(model.protection.rawValue)")
                }
                .frame(maxWidth: theme.readerWidth, alignment: .leading)
                .padding(theme.readerInset)
                .frame(maxWidth: .infinity)
            }
            .id(item.id)
        } else {
            ContentUnavailableView(
                "Choose a message", systemImage: "envelope",
                description: Text("Watch the ledger. Opening mail shouldn’t add a line to it."))
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("Messages opened: \(model.opens)").monospacedDigit()
            if let link = model.link {
                Divider().frame(height: 14)
                Text(link.original == link.cleaned ? "Link kept as sent:" : "Link cleaned to:")
                Text(link.cleaned.absoluteString).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            Text("Loopback only. HTTP stands in for HTTPS.")
        }
        .font(theme.metadataFont)
        .foregroundStyle(.secondary)
        .padding(.horizontal, theme.rowInset)
        .frame(height: 34)
    }
}

private struct ImageStatus: View {
    let summary: ImageSummary
    let strict: Bool
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            if strict {
                Label("Remote images are off", systemImage: "hand.raised")
            } else {
                item(summary.ready, "ready", symbol: "checkmark.circle")
                item(summary.waiting, "waiting for the next round", symbol: "clock")
                item(summary.unavailable, "not loaded", symbol: "photo.badge.exclamationmark")
                item(summary.trackers, "trackers blocked", symbol: "eye.slash")
                item(summary.personal, "held because they name you", symbol: "person.crop.circle.badge.xmark")
            }
        }
        .font(theme.metadataFont)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func item(_ count: Int, _ text: String, symbol: String) -> some View {
        if count > 0 { Label("\(count) \(text)", systemImage: symbol) }
    }
}

struct PrivateMessage: View {
    let item: LabMessage
    let model: LabModel
    @State private var document = ReaderDocument()
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let input = ReaderInput(message: item.message, markup: item.markup, fontSize: theme.messagePointSize)
        if let failure = document.failure, failure.input == input {
            PlainMessage(text: failure.text)
        } else {
            PrivateCanvas(
                input: input, document: document,
                services: ReaderServices(
                    open: { model.follow($0) },
                    load: { sources, inline, _ in await model.load(sources, inline: inline) })
            )
            .frame(maxWidth: .infinity)
            .frame(height: document.height)
        }
    }
}

private struct PrivateCanvas: NSViewRepresentable {
    let input: ReaderInput
    let document: ReaderDocument
    let services: ReaderServices
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> ReaderDocument { document }

    func makeNSView(context _: Context) -> WKWebView { document.makeView() }

    func updateNSView(_: WKWebView, context _: Context) {
        document.show(input, services: services, dark: colorScheme == .dark)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: ReaderDocument) { coordinator.detach(view) }
}

struct LedgerView: View {
    let ledger: RunningLedger
    @Environment(\.mailTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section(
                    .relay, title: "Relay", symbol: "arrow.left.arrow.right",
                    knows: "Knows your network address and when it receives equal-sized sealed requests.")
                section(
                    .gateway, title: "Image gateway", symbol: "photo.on.rectangle",
                    knows: "Knows which images to fetch. Sees the relay’s address, not yours.")
                section(
                    .sender, title: "Sender", symbol: "envelope",
                    knows: "Knows an image was fetched after delivery. Can’t tell from this whether you opened it.")
            }
            .padding(theme.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ party: Party, title: String, symbol: String, knows: String) -> some View {
        let items = Array(ledger.recent[party].enumerated().suffix(12).reversed())
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Text("Requests: \(ledger.counts[Party.allCases.firstIndex(of: party) ?? 0])").foregroundStyle(
                    .secondary
                ).monospacedDigit()
            }
            Text(knows).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if party == .sender, ledger.recent.sender.contains(where: { $0.exposes("::1") }) {
                Label("Marked requests came straight from your address.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ForEach(items, id: \.offset) { item in
                let direct = party == .sender && item.element.exposes("::1")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if direct {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .accessibilityLabel("Reveals your network address")
                    }
                    Text(Report.describe(item.element))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(theme.metadataFont)
    }
}
