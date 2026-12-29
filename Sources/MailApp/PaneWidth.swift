import AppKit
import SwiftUI

final class PaneWidth {
    fileprivate(set) var preferred: CGFloat
    fileprivate(set) var shown: CGFloat
    fileprivate let narrowestNeighbor: CGFloat

    init(_ preferred: CGFloat, besideAtLeast narrowestNeighbor: CGFloat) {
        self.preferred = preferred
        self.narrowestNeighbor = narrowestNeighbor
        shown = preferred
    }
}

extension EnvironmentValues {
    @Entry var listWidth: PaneWidth?
}

extension View {
    func holdsWidth(_ width: PaneWidth) -> some View { background(PaneWidthHolder(width: width)) }
}

private struct PaneWidthHolder: NSViewRepresentable {
    let width: PaneWidth

    func makeNSView(context _: Context) -> Holder { Holder(width: width) }

    func updateNSView(_ view: Holder, context _: Context) { view.width = width }

    final class Holder: NSView {
        private static let yieldsToDividerDrag = NSLayoutConstraint.Priority(
            NSLayoutConstraint.Priority.dragThatCannotResizeWindow.rawValue - 1)
        var width: PaneWidth
        private var hold: NSLayoutConstraint?
        private var last: CGFloat?
        private weak var split: NSSplitView?

        init(width: PaneWidth) {
            self.width = width
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            hold?.isActive = false
            hold = nil
            last = nil
            holdPane()
        }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            if hold == nil { holdPane() }
            guard let hold, let split, size.width > 0, size.width != last else { return }
            let room = split.bounds.width - split.dividerThickness - width.narrowestNeighbor
            let held = min(width.preferred, room)
            if let last, abs(last - held) < 1, abs(size.width - held) >= 1 {
                width.preferred = size.width
                hold.constant = size.width
            }
            last = size.width
            width.shown = size.width
        }

        override func hitTest(_: NSPoint) -> NSView? { nil }

        private func holdPane() {
            guard window != nil else { return }
            split = sequence(first: self as NSView, next: \.superview).lazy.compactMap { $0 as? NSSplitView }.first
            guard let pane = split?.arrangedSubviews.first(where: isDescendant) else { return }
            let hold = pane.widthAnchor.constraint(equalToConstant: width.preferred)
            hold.priority = Self.yieldsToDividerDrag
            hold.isActive = true
            self.hold = hold
        }
    }
}
