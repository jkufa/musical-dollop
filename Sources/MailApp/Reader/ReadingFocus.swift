import SwiftUI

struct ReadingFocus: NSViewRepresentable {
    let reading: Bool
    let workspace: Workspace?
    @Binding var scrollBarWidth: CGFloat

    func makeNSView(context _: Context) -> Target {
        let target = Target()
        target.onScrollBarResize = { [width = $scrollBarWidth] measured in
            if width.wrappedValue != measured { width.wrappedValue = measured }
        }
        return target
    }

    func updateNSView(_ target: Target, context _: Context) {
        target.update(reading: reading, covered: workspace?.palette == true) { [weak workspace] in
            workspace.map { $0.reading && !$0.palette } ?? true
        }
    }

    final class Target: NSView {
        var onScrollBarResize: ((CGFloat) -> Void)?
        private var reading = false
        private var covered = false
        private var pending = false
        private var available = { true }
        private let ring = FocusRing()
        private var reachedByTab = false {
            didSet { if reachedByTab != oldValue { showRing() } }
        }

        override var acceptsFirstResponder: Bool { reading }

        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            reachedByTab = window?.keyViewSelectionDirection != .directSelection
            enclosingScrollView?.setAccessibilityFocused(true)
            return super.becomeFirstResponder()
        }

        override func resignFirstResponder() -> Bool {
            reachedByTab = false
            enclosingScrollView?.setAccessibilityFocused(false)
            return super.resignFirstResponder()
        }

        @objc private func showRing() {
            ring.isHidden = !reachedByTab || window?.isKeyWindow != true
            guard !ring.isHidden, let scroll = enclosingScrollView else { return }
            scroll.clipsToBounds = false
            ring.frame = scroll.bounds.insetBy(dx: FocusRing.inset, dy: FocusRing.inset - FocusRing.clearance)
            if ring.superview !== scroll { scroll.addSubview(ring) }
        }

        override func keyDown(with event: NSEvent) {
            if enclosingScrollView?.scrollsReader(with: event) != true { super.keyDown(with: event) }
        }

        func update(reading: Bool, covered: Bool, available: @escaping () -> Bool) {
            if reading != self.reading { pending = reading }
            self.reading = reading
            if !reading { reachedByTab = false }
            self.covered = covered
            self.available = available
            claimFocus()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window, let scroll = enclosingScrollView else { return }
            scroll.setAccessibilityLabel("Reader")
            center.addObserver(
                self, selector: #selector(showRing), name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(
                self, selector: #selector(showRing), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(
                self, selector: #selector(showRing), name: NSView.frameDidChangeNotification, object: scroll)
            center.addObserver(
                self, selector: #selector(measureScrollBar), name: NSView.frameDidChangeNotification,
                object: scroll.contentView)
            measureScrollBar()
            claimFocus()
        }

        @objc private func measureScrollBar() {
            Task { [weak self] in
                guard let self, window != nil, let scroll = enclosingScrollView else { return }
                onScrollBarResize?(max(0, scroll.bounds.width - scroll.contentView.bounds.width))
            }
        }

        private func claimFocus() {
            guard pending, !covered, window != nil else { return }
            Task { [weak self] in
                guard let self, pending, available(), let window else { return }
                pending = false
                window.makeFirstResponder(self)
            }
        }
    }
}

final class FocusRing: NSBox {
    static let inset: CGFloat = 6
    static let clearance: CGFloat = 12

    convenience init() {
        self.init(frame: .zero)
        boxType = .custom
        titlePosition = .noTitle
        borderColor = .keyboardFocusIndicatorColor
        borderWidth = 3
        cornerRadius = 12
        fillColor = .clear
        setAccessibilityElement(false)
    }

    override func hitTest(_: NSPoint) -> NSView? { nil }
}
