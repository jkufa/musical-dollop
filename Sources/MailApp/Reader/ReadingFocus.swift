import SwiftUI

struct ReadingFocus: NSViewRepresentable {
    let reading: Bool
    let workspace: Workspace?

    func makeNSView(context _: Context) -> Target { Target() }

    func updateNSView(_ target: Target, context _: Context) {
        target.update(reading: reading, covered: workspace?.palette == true) { [weak workspace] in
            workspace.map { $0.reading && !$0.palette } ?? true
        }
    }

    final class Target: NSView {
        private var reading = false
        private var covered = false
        private var pending = false
        private var available = { true }

        override var acceptsFirstResponder: Bool { reading }

        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func keyDown(with event: NSEvent) {
            if enclosingScrollView?.scrollsReader(with: event) != true { super.keyDown(with: event) }
        }

        func update(reading: Bool, covered: Bool, available: @escaping () -> Bool) {
            if reading != self.reading { pending = reading }
            self.reading = reading
            self.covered = covered
            self.available = available
            claimFocus()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            claimFocus()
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

extension NSScrollView {
    func scrollsReader(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let clip = contentView
        let line: CGFloat = 40
        let page = max(line, clip.bounds.height - line)
        let distance: CGFloat? =
            switch (event.keyCode, modifiers) {
            case (125, []): line
            case (126, []): -line
            case (49, []), (121, []): page
            case (49, .shift), (116, []): -page
            case (115, []), (126, .command): -clip.documentRect.height
            case (119, []), (125, .command): clip.documentRect.height
            default: nil
            }
        guard let distance else { return false }
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: distance)).origin)
        reflectScrolledClipView(clip)
        return true
    }
}
