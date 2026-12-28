import MailCore
import SwiftUI
import WebKit

struct HTMLMessage: View {
    let message: MailMessage
    let markup: String
    @State private var document = ReaderDocument()
    @Environment(\.mailTheme) private var theme
    @Environment(\.readerServices) private var services

    var body: some View {
        let input = ReaderInput(
            message: message, markup: markup, fontSize: theme.messagePointSize, access: services.access)
        VStack(alignment: .leading, spacing: 12) {
            if let failure = document.failure, failure.input == input {
                PlainMessage(text: failure.text)
                    .background { ReadingMark(message: message.id, text: failure.text) }
            } else {
                imageControls
                ReaderCanvas(input: input, document: document)
                    .frame(maxWidth: .infinity)
                    .frame(height: document.height)
                    .background { ReadingMark(message: message.id, landmarks: document.landmarks) }
            }
        }
    }

    @ViewBuilder private var imageControls: some View {
        switch document.remote {
        case .unavailable:
            EmptyView()
        case .loading:
            ProgressView("Loading images…").controlSize(.small)
        case .failed, .blocked:
            let failed = document.remote == .failed
            HStack(spacing: 12) {
                Text(
                    failed
                        ? "Remote images couldn’t load."
                        : "Loading images can reveal your IP address and when you opened this message."
                )
                .font(theme.metadataFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(failed ? "Try Again" : "Load Remote Images", action: document.loadRemoteImages)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }
}

private struct ReaderCanvas: NSViewRepresentable {
    let input: ReaderInput
    let document: ReaderDocument
    @Environment(\.readerServices) private var services
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> ReaderDocument { document }

    func makeNSView(context _: Context) -> WKWebView {
        document.makeView()
    }

    func updateNSView(_: WKWebView, context _: Context) {
        document.show(input, services: services, dark: colorScheme == .dark)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: ReaderDocument) {
        coordinator.detach(view)
    }
}

final class MessageWebView: WKWebView {
    private var scrollsConversation: Bool?
    private var hasVisibleLink = false

    override var canBecomeKeyView: Bool {
        hasVisibleLink && NSApp.isFullKeyboardAccessEnabled && super.canBecomeKeyView
    }

    override func becomeFirstResponder() -> Bool {
        configuration.preferences.tabFocusesLinks = NSApp.isFullKeyboardAccessEnabled
        return super.becomeFirstResponder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        findVisibleLink()
    }

    func findVisibleLink() {
        let script = """
            const links = [...document.links];
            const visible = links.map(link => link.checkVisibility({visibilityProperty: true, opacityProperty: true})
              && [...link.getClientRects()].some(box => box.width > 0 && box.height > 0));
            links.forEach((link, i) => {
              const index = visible[i] ? 0 : -1;
              if (link.tabIndex !== index) link.tabIndex = index;
            });
            return visible.includes(true);
            """
        callAsyncJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            self?.hasVisibleLink = (try? result.get()) as? Bool == true
        }
    }

    override func keyDown(with event: NSEvent) {
        if enclosingScrollView?.scrollsReader(with: event) != true { super.keyDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        let hasPhase = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        if !hasPhase || event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            scrollsConversation = nil
        }
        let vertical = scrollsConversation ?? (abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX))
        if hasPhase && (event.scrollingDeltaY != 0 || event.scrollingDeltaX != 0) { scrollsConversation = vertical }
        if vertical, let enclosingScrollView {
            enclosingScrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        let allowed = ["WKMenuItemIdentifierCopy", "WKMenuItemIdentifierCopyLink"]
        menu.items = menu.items.filter { allowed.contains($0.identifier?.rawValue ?? "") }
    }
}
