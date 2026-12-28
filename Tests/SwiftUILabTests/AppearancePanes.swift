import AppKit

@testable import SwiftUILab

extension NSView {
    var appearancePanes: [NSView] {
        panes.sorted { left, right in
            let (left, right) = (frame(of: left), frame(of: right))
            return (left.minY, left.minX) < (right.minY, right.minX)
        }
    }

    func frame(of descendant: NSView) -> CGRect { descendant.convert(descendant.bounds, to: self) }

    private var panes: [NSView] { identifier == .appearancePane ? [self] : subviews.flatMap(\.panes) }
}
