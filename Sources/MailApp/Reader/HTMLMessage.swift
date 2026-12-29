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
    private var linkScan: UUID?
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

    func showRing(_ shapes: [LinkRing.Shape], radius: CGFloat = 0) {
        if !shapes.isEmpty, subviews.last !== linkRing {
            clipsToBounds = false
            addSubview(linkRing)
        }
        linkRing.surround(shapes, radius: radius)
    }

    func clearLinks() {
        linkScan = nil
        hasVisibleLink = false
        showRing([])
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
            // Fixed edges always hide what is past them. A visible scroll view can bring the rest of its contents in.
            const reaches = new Map([[document.body, {x: [-Infinity, Infinity], y: [-Infinity, Infinity]}]]);
            function reachFor(parent) {
              if (reaches.has(parent)) return reaches.get(parent);
              let reach = reachFor(parent.parentElement);
              const {display, overflowX, overflowY, direction, flexDirection} = getComputedStyle(parent);
              if (display !== 'inline' && display !== 'contents' && overflowX + overflowY !== 'visiblevisible') {
                const box = parent.getBoundingClientRect();
                const along = (overflow, start, size, length, offset, reversed, [from, to]) => {
                  if (overflow === 'visible') return [from, to];
                  const shown = [Math.max(from, start), Math.min(to, start + size)];
                  if (clipsAxis(overflow) || length <= size || shown[0] >= shown[1]) return shown;
                  // An outer clip can hide part of the viewport even at the two ends of its scroll range.
                  const distance = length - size;
                  const position = reversed ? distance + offset : offset;
                  return [shown[0] - position, shown[1] + distance - position];
                };
                const reverse = value => display.endsWith('flex') && flexDirection === value;
                reach = {
                  x: along(overflowX, box.left + parent.clientLeft, parent.clientWidth, parent.scrollWidth,
                    parent.scrollLeft, (direction === 'rtl') !== reverse('row-reverse'), reach.x),
                  y: along(overflowY, box.top + parent.clientTop, parent.clientHeight, parent.scrollHeight,
                    parent.scrollTop, reverse('column-reverse'), reach.y)
                };
              }
              reaches.set(parent, reach);
              return reach;
            }
            // Find out whether any text, image or paint in a link can show, so Tab never stops at empty padding.
            // Return nothing for a link that has none of these.
            function showsLabel(link) {
              const parts = document.createTreeWalker(link, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
              const range = new Range();
              let part, shows, textParent, hasVisibleText;
              // Leave the link itself for last, because its first words usually settle this.
              do {
                part = parts.nextNode() ?? link;
                const isText = part.nodeType === Node.TEXT_NODE;
                if (isText) {
                  if (!part.data.trim()) continue;
                  shows = false;
                  if (part.parentElement !== textParent) {
                    textParent = part.parentElement;
                    hasVisibleText = isVisible(textParent);
                    // A display:contents wrapper has no box, but its text can still be painted.
                    if (!hasVisibleText && getComputedStyle(textParent).visibility === 'visible') {
                      let owner = textParent;
                      while (owner !== link && getComputedStyle(owner).display === 'contents') {
                        owner = owner.parentElement;
                      }
                      hasVisibleText = owner !== textParent && isVisible(owner);
                    }
                  }
                  if (!hasVisibleText) continue;
                  range.selectNodeContents(part);
                } else {
                  if (part.localName === 'img') shows = false;
                  if (part.localName === 'br' || !isVisible(part)) continue;
                }
                const {x, y} = reachFor(part.parentElement);
                for (const box of isText ? range.getClientRects() : window.paintedBoxes(part)) {
                  if (box.right <= box.left || box.bottom <= box.top) continue;
                  shows = Math.max(box.left, x[0]) < Math.min(box.right, x[1]) &&
                    Math.max(box.top, y[0]) < Math.min(box.bottom, y[1]);
                  if (shows) return true;
                }
              } while (part !== link);
              return shows;
            }
            // WebKit skips a box that clips one axis when a repaint or click misses the box itself. Focusing a link
            // outside the box would erase its text. A transparent outline extends the area WebKit checks.
            const spills = new Map();
            function extendBoxes(link, clip) {
              const range = new Range();
              range.selectNodeContents(link);
              const areas = [link, range].map(part => part.getBoundingClientRect()).filter(area => area.height);
              for (const {parent, box, x, isEmpty} of clip.boxes) {
                const reach = Math.max(...areas.map(area => x
                  ? Math.max(box.top - Math.max(area.top, clip.top), Math.min(area.bottom, clip.bottom) - box.bottom)
                  : Math.max(box.left - Math.max(area.left, clip.left), Math.min(area.right, clip.right) - box.right)));
                if (reach > 0 && !isEmpty) spills.set(parent, Math.max(reach, spills.get(parent) ?? 0));
              }
            }
            // An empty box can hide a preheader this way, so leave it alone and find out whether WebKit skips the link.
            // Restore each scroll position before the next paint.
            async function isSkipped(link) {
              const scrolled = [];
              function reveal() {
                for (let parent = link.parentElement; parent; parent = parent.parentElement) {
                  scrolled.push([parent, parent.scrollLeft, parent.scrollTop]);
                }
                link.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
              }
              function restore() {
                for (const [parent, left, top] of scrolled) {
                  if (parent.scrollLeft !== left) parent.scrollLeft = left;
                  if (parent.scrollTop !== top) parent.scrollTop = top;
                }
                scrolled.length = 0;
              }
              let sampled = false;
              try {
                for (const part of [link, ...link.querySelectorAll('*')]) {
                  if (performance.now() - resumed >= 8) {
                    restore();
                    await nextTurn();
                    if (window.linkScan !== scan) return null;
                    resumed = performance.now();
                  }
                  if (!scrolled.length) reveal();
                  if (!isVisible(part)) continue;
                  for (const box of part.getClientRects()) {
                    if (!box.width || !box.height) continue;
                    const y = (box.top + box.bottom) / 2;
                    if (y < 0 || y >= innerHeight) continue;
                    for (const x of [box.left + 1, (box.left + box.right) / 2, box.right - 1]) {
                      if (x < 0 || x >= innerWidth) continue;
                      sampled = true;
                      if (document.elementsFromPoint(x, y).some(e => link.contains(e) && isVisible(e))) return false;
                    }
                  }
                }
                return sampled;
              } finally {
                restore();
              }
            }
            const links = [...document.links];
            const visible = links.map(link => {
              if (!isVisible(link)) return false;
              const clip = clipFor(link.parentElement);
              const shown = showsLabel(link) ?? [...link.getClientRects()].some(box =>
                Math.max(box.left, clip.left) < Math.min(box.right, clip.right) &&
                Math.max(box.top, clip.top) < Math.min(box.bottom, clip.bottom));
              if (shown && clip.boxes.length) extendBoxes(link, clip);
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
            window.hasOneAxisClip = [...clips.values()].some(clip => clip.boxes.length);
            // Yield to WebKit between groups of hit tests. WebKit can throttle timers in offscreen messages.
            const nextTurn = () => new Promise(resolve => {
              const {port1, port2} = new MessageChannel();
              port1.onmessage = () => {
                port1.close();
                port2.close();
                resolve();
              };
              port2.postMessage(null);
            });
            const scan = window.linkScan = {};
            let resumed = performance.now();
            for (const [i, link] of links.entries()) {
              if (!visible[i] || !clipFor(link.parentElement).boxes.some(box => box.isEmpty)) continue;
              const skipped = await isSkipped(link);
              if (skipped === null) return null;
              visible[i] = !skipped;
            }
            links.forEach((link, i) => {
              const index = visible[i] ? 0 : -1;
              if (link.tabIndex !== index) link.tabIndex = index;
            });
            window.updateRing();
            return visible.includes(true);
            """
        let scan = UUID()
        linkScan = scan
        callAsyncJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, linkScan == scan else { return }
            hasVisibleLink = (try? result.get()) as? Bool == true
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
    struct Shape {
        let box: CGRect
        let topInset, bottomInset, corner: CGFloat

        var isInset: Bool { topInset > 0 || bottomInset > 0 }
        var ringed: CGRect {
            CGRect(
                x: box.minX, y: box.minY + topInset, width: box.width,
                height: max(0, box.height - topInset - bottomInset))
        }
    }

    nonisolated static let gap: CGFloat = 1.5
    private nonisolated static let width: CGFloat = 3.5
    private nonisolated static let smoothedEdge: CGFloat = 0.5
    nonisolated static let reach = gap + width
    nonisolated static let margin: CGFloat = 8
    nonisolated static let mostShapes = 64
    private var ring: CGPath?
    private var ringOverButtons: CGPath?

    override var isFlipped: Bool { true }

    override func hitTest(_: NSPoint) -> NSView? { nil }

    func surround(_ shapes: [Shape], radius: CGFloat) {
        isHidden = shapes.isEmpty
        guard !shapes.isEmpty else { return }
        setAccessibilityElement(false)
        frame = shapes.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -Self.margin, dy: -Self.margin).integral
        func path(outside gap: CGFloat, of boxes: [(edge: CGRect, corner: CGFloat)]) -> CGPath {
            boxes.reduce(into: CGMutablePath()) { path, box in
                let edge = backingAlignedRect(
                    box.edge.offsetBy(dx: -frame.minX, dy: -frame.minY), options: .alignAllEdgesNearest
                ).insetBy(dx: -gap, dy: -gap)
                let corner = min(box.corner, edge.width / 2, edge.height / 2)
                path.addRoundedRect(in: edge, cornerWidth: corner, cornerHeight: corner)
            }
        }
        let link = path(outside: Self.gap, of: shapes.map { ($0.ringed, $0.corner) })
        let ring = link.copy(strokingWithWidth: 2 * Self.width, lineCap: .round, lineJoin: .round, miterLimit: 0)
            .subtracting(link)
        let buttons = shapes.filter(\.isInset).map { (edge: $0.box, corner: radius) }
        ringOverButtons = buttons.isEmpty ? nil : ring.intersection(path(outside: Self.smoothedEdge, of: buttons))
        self.ring = ring
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let ring, let message = superview, let reader = message.superview else { return }
        let page = CGPath(rect: convert(message.bounds, from: message), transform: nil)
        if let ringOverButtons { fill(ringOverButtons, with: .textBackgroundColor, over: message) }
        fill(ring.intersection(page), over: message)
        fill(ring.subtracting(page), over: reader)
    }

    private func fill(_ path: CGPath, with color: NSColor = .keyboardFocusIndicatorColor, over surface: NSView) {
        surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            color.setFill()
            NSBezierPath(cgPath: path).fill()
        }
    }
}
