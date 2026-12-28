import AppKit
import SwiftUI

extension View {
    func passesTabToNeighbors() -> some View {
        background(alignment: .topLeading) { PaneEdge(leading: true).frame(width: 1, height: 1) }
            .overlay(alignment: .bottomTrailing) { PaneEdge(leading: false).frame(width: 1, height: 1) }
    }
}

private struct PaneEdge: NSViewRepresentable {
    let leading: Bool

    func makeNSView(context _: Context) -> KeyStop { KeyStop(leading: leading) }

    func updateNSView(_ view: KeyStop, context: Context) { view.enabled = context.environment.isEnabled }

    final class KeyStop: NSView {
        var enabled = true
        private let leading: Bool

        init(leading: Bool) {
            self.leading = leading
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var acceptsFirstResponder: Bool { enabled && NSApp.isFullKeyboardAccessEnabled }

        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            guard let window else { return false }
            let forward =
                switch window.keyViewSelectionDirection {
                case .selectingNext: true
                case .selectingPrevious: false
                default: leading != leavesPane(from: window.firstResponder)
                }
            Task { [weak self] in
                guard let self, let window = self.window, window.firstResponder === self else { return }
                if forward { window.selectNextKeyView(nil) } else { window.selectPreviousKeyView(nil) }
            }
            return true
        }

        private func leavesPane(from responder: NSResponder?) -> Bool {
            guard let view = responder as? NSView, let pane = superview?.superview else { return false }
            return view.isDescendant(of: pane)
        }
    }
}
