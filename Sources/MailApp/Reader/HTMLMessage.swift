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
                    .modifier(PageMargin(edges: document.crowdedEdges))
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

extension EnvironmentValues {
    @Entry var pageSideMargin: CGFloat = 0
}

private struct PageMargin: ViewModifier {
    let edges: PageEdges?
    @Environment(\.pageSideMargin) private var sideMargin
    @Environment(\.mailTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let edges = colorScheme == .dark ? edges : nil
        let insets = edges?.insets(sides: sideMargin, ends: theme.pageMargin) ?? EdgeInsets()
        content
            .padding(.top, insets.top)
            .padding(.bottom, insets.bottom)
            .background {
                if let color = edges?.color {
                    Color(page: color)
                        .padding(.leading, -insets.leading)
                        .padding(.trailing, -insets.trailing)
                        .allowsHitTesting(false)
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

    func showRing(_ shapes: [LinkRing.Shape]) {
        if !shapes.isEmpty, subviews.last !== linkRing {
            clipsToBounds = false
            addSubview(linkRing)
        }
        linkRing.surround(shapes)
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
            const everywhere = {x: [-Infinity, Infinity], y: [-Infinity, Infinity]};
            const reaches = new Map([[document.body, everywhere]]);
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
            function isUnderlined(part, link) {
              const {textDecorationLine, textDecorationColor, display, float} = getComputedStyle(part);
              if (textDecorationLine !== 'none' && !/^rgba.*, 0\\)$/.test(textDecorationColor)) return true;
              const isApart = display.startsWith('inline-') || float !== 'none';
              return part !== link && !isApart && isUnderlined(part.parentElement, link);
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
                  // Even a blank can carry the line under a link.
                  if (!part.data.trim() && !isUnderlined(part.parentElement, link)) continue;
                  shows = false;
                  if (part.parentElement !== textParent) {
                    textParent = part.parentElement;
                    hasVisibleText = isVisible(textParent);
                    // A display:contents wrapper has no box, but its text can still be painted.
                    if (!hasVisibleText && getComputedStyle(textParent).visibility === 'visible') {
                      let owner = textParent;
                      while (getComputedStyle(owner).display === 'contents') owner = owner.parentElement;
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
            // A name can be all that’s left of a picture that can’t load.
            const hasName = link => [link, ...link.querySelectorAll('[aria-label], [alt], [title]')].some(part =>
              isVisible(part) &&
                [part.ariaLabel, part.alt, part === link ? '' : part.title].some(name => name?.trim()));
            const links = [...document.links];
            const visible = links.map(link => {
              if (!isVisible(link)) return false;
              const clip = clipFor(link.parentElement);
              const shown = showsLabel(link) ?? (hasName(link) && [...link.getClientRects()].some(box =>
                Math.max(box.left, clip.left) < Math.min(box.right, clip.right) &&
                Math.max(box.top, clip.top) < Math.min(box.bottom, clip.bottom)));
              if (shown && clip.boxes.length) extendBoxes(link, clip);
              return shown;
            });
            // VoiceOver skips a link only if the sender’s own markup hides it. The page and its tables can cut off
            // words too, as in a wide right-to-left message, so look past their edges.
            function lookPastPage() {
              reaches.clear();
              reaches.set(document.body, everywhere);
              for (const region of document.querySelectorAll('delight-body, delight-table')) {
                reaches.set(region, reachFor(region.parentElement));
              }
            }
            // A link without a size has nothing to cut off, even right at the edge of a box that fits its contents.
            const overlaps = (start, end, [from, to]) => start < end
              ? Math.max(start, from) < Math.min(end, to) : from < to && from <= start && start <= to;
            function isWithinReach(link) {
              const {x, y} = reachFor(link.parentElement);
              return [...link.getClientRects()].some(box =>
                overlaps(box.left, box.right, x) && overlaps(box.top, box.bottom, y));
            }
            const showsNothing = link => !showsLabel(link) && !(hasName(link) && isWithinReach(link));
            lookPastPage();
            const hidden = links.map((link, i) => !visible[i] && showsNothing(link));
            // The layout can change between this scan and a click, so measure again.
            window.showsNothing = link => {
              lookPastPage();
              return showsNothing(link);
            };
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
              hidden[i] = skipped;
            }
            links.forEach((link, i) => {
              const index = visible[i] ? 0 : -1;
              // WebKit ignores aria-hidden on a focused link, and Return would still open it. Taking the link out for a
              // moment ends its focus. Unlike blur(), that lets Tab go on from the same place.
              if (link === document.activeElement && (hidden[i] || link.tabIndex > index)) {
                const {parentElement, nextSibling} = link, selection = getSelection();
                const {anchorNode, anchorOffset, focusNode, focusOffset} = selection;
                link.remove();
                parentElement.insertBefore(link, nextSibling);
                if (anchorNode) selection.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
              }
              if (link.tabIndex !== index) link.tabIndex = index;
              // The filter drops this attribute from mail, so every value here comes from an earlier scan.
              const ariaHidden = hidden[i] ? 'true' : null;
              if (link.ariaHidden !== ariaHidden) link.ariaHidden = ariaHidden;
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

        var ringed: CGRect {
            CGRect(
                x: box.minX, y: box.minY + topInset, width: box.width,
                height: max(0, box.height - topInset - bottomInset))
        }
    }

    nonisolated struct Tones {
        private static let contrastWithAnyBackground = 3.0
        private static let contrastBetweenEdges = contrastWithAnyBackground * contrastWithAnyBackground
        private static let white = SRGB(gray: 255)
        private static let black = SRGB(gray: 0)
        private static let dimmestLightMail = SRGB(gray: 221)
        private static let brightestDarkMail = SRGB(gray: 51)

        let inner, middle, outer: SRGB

        init(accent: SRGB, dark: Bool, increased: Bool) {
            let (near, far) = dark ? (Self.black, Self.white) : (Self.white, Self.black)
            let onLightMail = Self.shade(
                accent, toward: Self.black, until: Self.contrastWithAnyBackground, with: Self.dimmestLightMail)
            inner = near
            middle = Self.shade(
                onLightMail, toward: Self.white, until: Self.contrastWithAnyBackground, with: Self.brightestDarkMail)
            outer = increased ? far : Self.shade(accent, toward: far, until: Self.contrastBetweenEdges, with: near)
        }

        private static func shade(
            _ color: SRGB, toward end: SRGB, until contrast: Double, with background: SRGB
        ) -> SRGB {
            stride(from: 0, to: 1, by: 0.005).lazy
                .map { PaletteColor(end, opacity: $0).composited(over: color) }
                .first { $0.contrast(with: background) >= contrast } ?? end
        }
    }

    nonisolated static let gap: CGFloat = 1.5
    private nonisolated static let width: CGFloat = 3.5
    private nonisolated static let edge: CGFloat = 1
    nonisolated static let reach = gap + width
    nonisolated static let clearance: CGFloat = 1
    nonisolated static let margin: CGFloat = 8
    nonisolated static let mostShapes = 64
    private var shapes: [Shape] = []

    override var isFlipped: Bool { true }

    override func hitTest(_: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    func surround(_ shapes: [Shape]) {
        isHidden = shapes.isEmpty
        guard !shapes.isEmpty else { return }
        setAccessibilityElement(false)
        frame = shapes.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -Self.margin, dy: -Self.margin).integral
        self.shapes = shapes
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let link = linkOnWholePixels()
        let reader = superview?.superview ?? self
        let tones = tones(for: reader.effectiveAppearance)
        let strokesFromOutside = [
            (tones.outer, Self.width), (tones.middle, Self.width - Self.edge), (tones.inner, innerEdgeInWholePixels),
        ]
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setLineJoin(.round)
        for (tone, reach) in strokesFromOutside {
            context.setStrokeColor(CGColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: 1))
            context.setLineWidth(2 * reach)
            context.addPath(link)
            context.strokePath()
        }
        cutOut(link, from: context)
        context.endTransparencyLayer()
    }

    private var innerEdgeInWholePixels: CGFloat {
        let scale = window?.backingScaleFactor ?? 2
        return ((Self.gap + Self.edge) * scale).rounded(.up) / scale - Self.gap
    }

    private func linkOnWholePixels() -> CGPath {
        shapes.reduce(into: CGMutablePath()) { path, shape in
            let side = backingAlignedRect(
                shape.ringed.offsetBy(dx: -frame.minX, dy: -frame.minY), options: .alignAllEdgesNearest
            ).insetBy(dx: -Self.gap, dy: -Self.gap)
            let corner = min(shape.corner, side.width / 2, side.height / 2)
            path.addRoundedRect(in: side, cornerWidth: corner, cornerHeight: corner)
        }
    }

    private func cutOut(_ link: CGPath, from context: CGContext) {
        context.setBlendMode(.clear)
        context.addPath(link)
        context.fillPath()
    }

    private func tones(for appearance: NSAppearance) -> Tones {
        var accent = SRGB(gray: 128)
        appearance.performAsCurrentDrawingAppearance {
            guard let color = NSColor.keyboardFocusIndicatorColor.usingColorSpace(.sRGB) else { return }
            accent = SRGB(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        }
        return Tones(
            accent: accent, dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
            increased: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
}
