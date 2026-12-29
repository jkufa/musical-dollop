import MailCore
import SwiftUI

struct ReadingPlace: Equatable {
    let message: MailMessage.ID
    let fraction: CGFloat
    var gap: CGFloat
    let width: CGFloat
    let height: CGFloat
    let anchorDepth: CGFloat
    let landmarks: Landmarks?
    let edge: VerticalEdge?

    init(
        message: MailMessage.ID, offset: CGFloat, in body: CGRect, landmarks: Landmarks? = nil,
        edge: VerticalEdge? = nil, viewport: CGFloat = 0
    ) {
        let inside = min(max(offset, body.minY), body.maxY)
        self.message = message
        fraction = body.height > 0 ? (inside - body.minY) / body.height : 0
        gap = offset - inside
        width = body.width
        height = body.height
        anchorDepth = max(0, viewport / 2 + min(0, gap))
        self.landmarks = landmarks
        self.edge = edge
    }
}

nonisolated struct Landmarks: Equatable {
    static let limit = 400
    let tops: [CGFloat]
    let height: CGFloat

    func follow(_ fraction: CGFloat, to wrapped: Landmarks, anchorDepth: CGFloat) -> CGFloat {
        guard tops.count == wrapped.tops.count, height > 0, wrapped.height > 0 else { return fraction }
        let offset = fraction * height
        let pairs = zip(tops, wrapped.tops)
        let above = pairs.filter { $0.0 <= offset }.max { $0.0 < $1.0 } ?? (0, 0)
        let below = pairs.filter { $0.0 > offset }.min { $0.0 < $1.0 } ?? (height, wrapped.height)
        guard below.0 > above.0 else { return above.1 / wrapped.height }
        let distance = below.0 - offset
        let alignedWithStart = offset - above.0 <= 1
        let fitsAfterReflow = distance <= below.1 - above.1
        if !alignedWithStart, below.0 < height, distance <= anchorDepth, fitsAfterReflow {
            return (below.1 - distance) / wrapped.height
        }
        let progress = (offset - above.0) / (below.0 - above.0)
        return (above.1 + progress * (below.1 - above.1)) / wrapped.height
    }
}

final class ReadingPosition: NSObject {
    var replying = false
    var onMove: ((ReadingPlace) -> Void)?
    var bringIntoView: ((MailMessage.ID) -> Void)?
    var measureRows: ((MailMessage.ID) -> Void)?
    private weak var scroll: NSScrollView?
    private let marks = NSHashTable<ReadingMark.Mark>.weakObjects()
    private var place: ReadingPlace?
    private var lookup: Task<Void, Never>?
    private var layout = Layout()
    private var holding = false
    private var clamped = false
    private var layingOut = false
    private var scrolling = false
    private var adjusting = false

    private struct Layout {
        let offset: CGFloat
        let viewport: CGSize
        let document: CGSize

        var end: CGFloat { max(0, document.height - viewport.height) }
        var edge: VerticalEdge? { offset <= 0 ? .top : offset >= end - 1 ? .bottom : nil }

        func isNear(_ body: CGRect) -> Bool {
            (body.minY - viewport.height...body.maxY + viewport.height).contains(offset)
        }

        init(_ clip: NSClipView? = nil) {
            offset = clip?.bounds.minY ?? 0
            viewport = clip?.bounds.size ?? .zero
            document = clip?.documentRect.size ?? .zero
        }
    }

    func holdThroughReflow(measuringHistory: Bool = false) {
        guard let place, place.edge != .top else { return }
        holding = true
        if measuringHistory { measureRows?(place.message) }
    }

    func hold(_ place: ReadingPlace) {
        self.place = place
        holding = true
        keepPlace()
    }

    func forget() {
        place = nil
        stopHolding()
    }

    func messagesToggled() {
        stopHolding()
        Task { recordPlace() }
    }

    private func stopHolding() {
        holding = false
        lookup?.cancel()
        lookup = nil
    }

    fileprivate func add(_ mark: ReadingMark.Mark) {
        marks.add(mark)
        defer { keepPlace() }
        guard let scroll = mark.enclosingScrollView, scroll !== self.scroll, let document = scroll.documentView
        else { return }
        self.scroll = scroll
        layout = Layout(scroll.contentView)
        let center = NotificationCenter.default
        center.removeObserver(self)
        for (name, view) in [
            (NSView.boundsDidChangeNotification, scroll.contentView),
            (NSView.frameDidChangeNotification, scroll.contentView),
            (NSView.frameDidChangeNotification, document),
        ] {
            center.addObserver(self, selector: #selector(changed), name: name, object: view)
        }
        for (name, action) in [
            (NSScrollView.willNavigateReader, #selector(navigating)),
            (NSScrollView.didNavigateReader, #selector(holdAfterKeyScroll)),
            (NSScrollView.willStartLiveScrollNotification, #selector(scrollingBegan)),
            (NSScrollView.didEndLiveScrollNotification, #selector(scrollingEnded)),
        ] {
            center.addObserver(self, selector: action, name: name, object: scroll)
        }
    }

    @objc private func navigating(_ notification: Notification) {
        guard holding, lookup != nil || layingOut, var place, place.edge == nil,
            let step = notification.userInfo?[NSScrollView.readerStepKey] as? CGFloat
        else { return stopHolding() }
        place.gap += step
        self.place = place
        onMove?(place)
        lookup?.cancel()
        lookUp(place.message, afterStep: true)
    }

    @objc private func holdAfterKeyScroll() {
        holding = lookup != nil || wantedOffset != nil
    }

    @objc private func scrollingBegan() {
        scrolling = true
        stopHolding()
    }

    @objc private func scrollingEnded() {
        scrolling = false
        keepPlace()
    }

    @objc private func changed() {
        guard let scroll, !adjusting else { return }
        let previous = layout
        layout = Layout(scroll.contentView)
        let clampedNow = previous.offset > layout.end && abs(layout.offset - layout.end) <= 1
        if clampedNow { clamped = true }
        if layout.viewport == previous.viewport, layout.document.height == previous.document.height {
            if layout.offset != previous.offset, !clampedNow { moved() }
        } else {
            resized(from: previous)
        }
    }

    private func moved() {
        guard !(holding && (layingOut || lookup != nil)) else { return keepPlace() }
        holding = false
        recordPlace()
    }

    private func resized(from previous: Layout) {
        let sameWidth =
            layout.viewport.width == previous.viewport.width
            && layout.document.width == previous.document.width
        if !sameWidth, place != nil { holding = true }
        guard sameWidth, !holding else { return keepPlaceThroughLayout() }
        guard !scrolling else { return }
        if place?.edge == .bottom, replying, previous.edge == .bottom {
            move(to: layout.end)
            recordPlace()
        } else if layout.viewport.height < previous.viewport.height {
            restoreClampedPlace()
        } else if layout.viewport == previous.viewport {
            Task { recordPlaceAfterLayout() }
        }
    }

    private func keepPlaceThroughLayout() {
        layingOut = true
        Task { layingOut = false }
        keepPlace()
    }

    private func restoreClampedPlace() {
        guard clamped, let wantedOffset, wantedOffset > layout.offset else { return }
        move(to: min(wantedOffset, layout.end))
        clamped = layout.end < wantedOffset
    }

    private func recordPlaceAfterLayout() {
        guard place != nil, !holding, !clamped else { return }
        recordPlace()
    }

    fileprivate func bodyMoved() { keepPlace() }

    fileprivate func bodyReflowed() {
        if holding { keepPlace() } else { Task { recordPlaceAfterLayout() } }
    }

    private var wantedOffset: CGFloat? {
        guard let place else { return nil }
        switch place.edge {
        case .top: return 0
        case .bottom, nil:
            guard let mark = mark(for: place.message), let body = frame(of: mark) else { return nil }
            return place.edge == .bottom
                ? layout.end : body.minY + mark.fraction(at: place) * body.height + place.gap
        }
    }

    private func keepPlace() {
        guard holding, !scrolling || layingOut, scroll != nil, let place else { return }
        if !applyPlace(), !scrolling, lookup == nil { lookUp(place.message) }
    }

    private func lookUp(_ message: MailMessage.ID, afterStep: Bool = false) {
        let (turnLimit, turnsToBuildRow, turnsUntilSwiftUIStopsScrolling) = (60, 3, 3)
        lookup = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            var steadyTurns = 0
            for turn in 0..<turnLimit where steadyTurns < turnsUntilSwiftUIStopsScrolling {
                if turn.isMultiple(of: turnsToBuildRow), wantedOffset == nil { bringIntoView?(message) }
                if turn == turnsToBuildRow, wantedOffset == nil { measureRows?(message) }
                scroll?.window?.contentView?.layoutSubtreeIfNeeded()
                let before = layout.offset
                steadyTurns = applyPlace() && layout.offset == before ? steadyTurns + 1 : 0
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
            }
            lookup = nil
            if afterStep, wantedOffset != nil { return recordPlace() }
            guard wantedOffset == nil else { return }
            forget()
            move(to: 0)
        }
    }

    private func applyPlace() -> Bool {
        guard let wantedOffset else { return false }
        move(to: min(max(0, wantedOffset), layout.end))
        return true
    }

    private func move(to offset: CGFloat) {
        guard let scroll else { return }
        let scale = scroll.window?.backingScaleFactor ?? 1
        let offset = (offset * scale).rounded() / scale
        guard scroll.contentView.bounds.minY != offset else { return }
        adjusting = true
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: offset))
        scroll.reflectScrolledClipView(clip)
        adjusting = false
        layout = Layout(clip)
    }

    private func recordPlace() {
        let bodies = marks.allObjects.compactMap { mark in frame(of: mark).map { (mark, $0) } }
            .sorted { $0.1.minY < $1.1.minY }
        let nearby = bodies.filter { layout.isNear($0.1) }
        guard let (mark, body) = nearby.last(where: { $0.1.minY <= layout.offset }) ?? nearby.first ?? bodies.last
        else { return }
        let place = ReadingPlace(
            message: mark.message, offset: layout.offset, in: body, landmarks: mark.landmarks,
            edge: layout.edge, viewport: layout.viewport.height)
        self.place = place
        clamped = false
        onMove?(place)
    }

    private func mark(for message: MailMessage.ID) -> ReadingMark.Mark? {
        marks.allObjects.first { $0.message == message && $0.window != nil }
    }

    private func frame(of mark: ReadingMark.Mark) -> CGRect? {
        guard mark.window != nil, let document = scroll?.documentView else { return nil }
        return mark.convert(mark.bounds, to: document)
    }
}

extension EnvironmentValues {
    @Entry var readingPosition: ReadingPosition?
}

struct ReadingMark: NSViewRepresentable {
    let message: MailMessage.ID
    var text: String?
    var landmarks: Landmarks?

    func makeNSView(context: Context) -> Mark {
        Mark(message: message, text: text, landmarks: landmarks, position: context.environment.readingPosition)
    }

    func updateNSView(_ mark: Mark, context _: Context) {
        mark.text = text
        mark.landmarks = landmarks
    }

    final class Mark: NSView {
        let message: MailMessage.ID
        fileprivate var text: String?
        fileprivate var landmarks: Landmarks? {
            didSet { if landmarks != oldValue { needsLayout = true } }
        }
        private let position: ReadingPosition?
        private var followed: (place: ReadingPlace, fraction: CGFloat)?

        init(message: MailMessage.ID, text: String?, landmarks: Landmarks?, position: ReadingPosition?) {
            self.message = message
            self.text = text
            self.landmarks = landmarks
            self.position = position
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) is unavailable") }

        func fraction(at place: ReadingPlace) -> CGFloat {
            if let before = place.landmarks, let now = landmarks {
                return before.follow(place.fraction, to: now, anchorDepth: place.anchorDepth)
            }
            let width = bounds.width
            guard let text, width != place.width, width > 0, place.width > 0, place.fraction > 0, place.fraction < 1
            else { return place.fraction }
            if let followed, followed.place == place { return followed.fraction }
            let fraction = WrappedText(text, width: width).fraction(
                at: WrappedText(text, width: place.width).point(at: place))
            followed = (place, fraction)
            return fraction
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard window != nil, let superview else { return }
            center.addObserver(
                self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: superview)
            position?.add(self)
        }

        @objc private func moved() { position?.bodyMoved() }

        override func layout() {
            super.layout()
            position?.bodyReflowed()
        }

        override func setFrameSize(_ size: NSSize) {
            if size.width != frame.width { followed = nil }
            super.setFrameSize(size)
            position?.bodyMoved()
        }
    }
}

struct WrappedText {
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    private let height: CGFloat

    init(_ text: String, width: CGFloat) {
        let spacing = NSMutableParagraphStyle()
        spacing.lineSpacing = PlainMessage.lineSpacing
        storage = NSTextStorage(
            string: text, attributes: [.font: NSFont.preferredFont(forTextStyle: .title3), .paragraphStyle: spacing])
        container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        height = manager.usedRect(for: container).height
    }

    func point(at place: ReadingPlace) -> (character: Int, below: CGFloat) {
        guard manager.numberOfGlyphs > 0, height > 0 else { return (0, 0) }
        let offset = place.fraction * height
        let glyph = manager.glyphIndex(for: NSPoint(x: 0, y: offset), in: container)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let character = manager.characterIndexForGlyph(at: glyph)
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: character, length: 0))
        let firstGlyph = manager.glyphIndexForCharacter(at: paragraph.location)
        let firstLine = manager.lineFragmentRect(forGlyphAt: firstGlyph, effectiveRange: nil)
        let next = NSMaxRange(paragraph)
        if line.minY > firstLine.minY, next < storage.length {
            let start = manager.glyphIndexForCharacter(at: next)
            let top = manager.lineFragmentRect(forGlyphAt: start, effectiveRange: nil).minY
            let measured = place.fraction * place.height
            let fromBottom = height - top
            let paragraphTop = top <= fromBottom ? top : place.height - fromBottom
            let distance = paragraphTop - measured
            if distance >= 0 && distance <= place.anchorDepth { return (next, -distance) }
        }
        return (character, offset - line.minY)
    }

    func fraction(at point: (character: Int, below: CGFloat)) -> CGFloat {
        guard manager.numberOfGlyphs > 0, height > 0 else { return 0 }
        let glyph = manager.glyphIndexForCharacter(at: point.character)
        let offset = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + point.below
        return min(1, max(0, offset / height))
    }
}
