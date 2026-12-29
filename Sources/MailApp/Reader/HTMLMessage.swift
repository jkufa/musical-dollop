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
    let linkRing = LinkRing()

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

    func showRing(_ boxes: [CGRect], radius: CGFloat = 0) {
        if !boxes.isEmpty, subviews.last !== linkRing {
            clipsToBounds = false
            addSubview(linkRing)
        }
        linkRing.surround(boxes, radius: radius)
    }

    func findVisibleLink() {
        let script = """
            // A preheader may have a full-size link inside a zero-height container.
            // Keep links in scrollable tables reachable, even outside the current viewport.
            const clips = new Map([[document.body, {
              left: -Infinity, right: Infinity, top: -Infinity, bottom: Infinity, boxes: []
            }]]);
            const clipsAxis = overflow => overflow === 'hidden' || overflow === 'clip';
            function clipFor(parent) {
              if (clips.has(parent)) return clips.get(parent);
              let clip = clipFor(parent.parentElement);
              const style = getComputedStyle(parent);
              const x = clipsAxis(style.overflowX), y = clipsAxis(style.overflowY);
              if ((x || y) && style.display !== 'inline' && style.display !== 'contents') {
                const box = parent.getBoundingClientRect();
                const left = box.left + parent.clientLeft, top = box.top + parent.clientTop;
                clip = {
                  left: x ? Math.max(clip.left, left) : clip.left,
                  right: x ? Math.min(clip.right, left + parent.clientWidth) : clip.right,
                  top: y ? Math.max(clip.top, top) : clip.top,
                  bottom: y ? Math.min(clip.bottom, top + parent.clientHeight) : clip.bottom,
                  boxes: (style.overflowX === 'clip') !== (style.overflowY === 'clip')
                    ? [...clip.boxes, {parent, box, x, isEmpty: !box.width || !box.height}] : clip.boxes
                };
              }
              clips.set(parent, clip);
              return clip;
            }
            const isVisible = element => element.checkVisibility({visibilityProperty: true, opacityProperty: true});
            // WebKit skips a box that clips one axis when a repaint or click misses the box itself. Focusing a link
            // outside the box would erase its text. A transparent outline extends the area WebKit checks.
            const spills = new Map();
            // Both the message and wide tables scroll horizontally. A last link below its line
            // box can otherwise end up behind a scroll bar, or on a second vertical scroller.
            const bottoms = new Map();
            for (const region of document.querySelectorAll('delight-body, delight-table')) {
              if (region.style.minHeight || region.scrollHeight > region.clientHeight) bottoms.set(region, 0);
            }
            function extendBoxes(link, clip) {
              const region = bottoms.size && link.closest('delight-body, delight-table');
              if (!clip.boxes.length && !bottoms.has(region)) return;
              const range = new Range();
              range.selectNodeContents(link);
              const areas = [link, range].map(part => part.getBoundingClientRect()).filter(area => area.height);
              if (bottoms.has(region) && !clip.boxes.some(box => box.isEmpty)) {
                const top = region.getBoundingClientRect().top - region.scrollTop;
                for (const area of areas) {
                  const bottom = Math.ceil(Math.min(area.bottom, clip.bottom) - top);
                  // Keep gaps larger than the column is wide on the scroller. Tab reveals those links.
                  if (bottom <= region.clientHeight + innerWidth) {
                    bottoms.set(region, Math.max(bottoms.get(region), bottom));
                  }
                }
              }
              for (const {parent, box, x, isEmpty} of clip.boxes) {
                const reach = Math.max(...areas.map(area => x
                  ? Math.max(box.top - Math.max(area.top, clip.top), Math.min(area.bottom, clip.bottom) - box.bottom)
                  : Math.max(box.left - Math.max(area.left, clip.left), Math.min(area.right, clip.right) - box.right)));
                if (reach > 0 && !isEmpty) spills.set(parent, Math.max(reach, spills.get(parent) ?? 0));
              }
            }
            // An empty box can hide a preheader this way, so leave it alone and find out whether WebKit skips the link.
            // The scrolling is undone before anything is drawn. Past a limit, the remaining links stay reachable.
            let checksLeft = 500;
            function isSkipped(link) {
              if (checksLeft <= 0) return false;
              const scrolled = [];
              for (let parent = link.parentElement; parent; parent = parent.parentElement) {
                scrolled.push([parent, parent.scrollLeft, parent.scrollTop]);
              }
              link.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
              const points = [link, ...link.querySelectorAll('*')].filter(isVisible)
                .flatMap(part => [...part.getClientRects()]).filter(box => box.width && box.height)
                .flatMap(({left, right, top, bottom}) =>
                  [left + 1, (left + right) / 2, right - 1].map(x => [x, (top + bottom) / 2]))
                .filter(([x, y]) => x >= 0 && x < innerWidth && y >= 0 && y < innerHeight);
              const isHit = ([x, y]) => checksLeft-- <= 0 ||
                document.elementsFromPoint(x, y).some(element => link.contains(element) && isVisible(element));
              const result = points.length > 0 && !points.some(isHit);
              for (const [parent, left, top] of scrolled) {
                if (parent.scrollLeft !== left) parent.scrollLeft = left;
                if (parent.scrollTop !== top) parent.scrollTop = top;
              }
              return result;
            }
            const links = [...document.links];
            const unclipped = links.map(link => {
              if (!isVisible(link)) return false;
              const clip = clipFor(link.parentElement);
              const shown = [...link.getClientRects()].some(box =>
                Math.max(box.left, clip.left) < Math.min(box.right, clip.right) &&
                Math.max(box.top, clip.top) < Math.min(box.bottom, clip.bottom));
              if (shown) extendBoxes(link, clip);
              return shown;
            });
            for (const box of document.querySelectorAll('[data-spill]')) {
              if (spills.has(box)) continue;
              box.removeAttribute('data-spill');
              box.style.outlineOffset = '';
            }
            spills.forEach((reach, box) => {
              box.setAttribute('data-spill', '');
              box.style.outlineOffset = Math.ceil(reach) + 'px';
            });
            const heights = [...bottoms].map(([region, bottom]) => {
              const bar = region.offsetHeight - region.clientHeight;
              return [region, bottom ? Math.min(region.scrollHeight, bottom) + bar : 0];
            });
            for (const [region, height] of heights) {
              region.style.minHeight = height ? 'max(1lh, ' + height + 'px)' : '';
            }
            window.needsLinkLayout = bottoms.size > 0 || [...clips.values()].some(clip => clip.boxes.length);
            const visible = links.map((link, i) => unclipped[i] &&
              !(clipFor(link.parentElement).boxes.some(box => box.isEmpty) && isSkipped(link)));
            links.forEach((link, i) => {
              const index = visible[i] ? 0 : -1;
              if (link.tabIndex !== index) link.tabIndex = index;
            });
            window.updateRing();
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

final class LinkRing: NSView {
    private nonisolated static let gap: CGFloat = 1.5
    private nonisolated static let width: CGFloat = 3.5
    nonisolated static let reach = gap + width
    nonisolated static let margin: CGFloat = 8
    nonisolated static let mostShapes = 64
    private var ring: CGPath?

    override var isFlipped: Bool { true }

    override func hitTest(_: NSPoint) -> NSView? { nil }

    func surround(_ boxes: [CGRect], radius: CGFloat) {
        isHidden = boxes.isEmpty
        guard !boxes.isEmpty else { return }
        setAccessibilityElement(false)
        frame = boxes.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -Self.margin, dy: -Self.margin).integral
        let link = boxes.reduce(into: CGMutablePath()) { path, box in
            let edge = backingAlignedRect(
                box.offsetBy(dx: -frame.minX, dy: -frame.minY), options: .alignAllEdgesNearest
            ).insetBy(dx: -Self.gap, dy: -Self.gap)
            let corner = radius > 0 ? min(radius + Self.gap, edge.width / 2, edge.height / 2) : 0
            path.addRoundedRect(in: edge, cornerWidth: corner, cornerHeight: corner)
        }
        ring = link.copy(strokingWithWidth: 2 * Self.width, lineCap: .round, lineJoin: .round, miterLimit: 0)
            .subtracting(link)
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let ring, let message = superview, let reader = message.superview else { return }
        let page = CGPath(rect: convert(message.bounds, from: message), transform: nil)
        fill(ring.intersection(page), over: message)
        fill(ring.subtracting(page), over: reader)
    }

    private func fill(_ path: CGPath, over surface: NSView) {
        surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.keyboardFocusIndicatorColor.setFill()
            NSBezierPath(cgPath: path).fill()
        }
    }
}
