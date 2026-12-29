import AppKit
import SwiftUI

final class PaneWidth {
    fileprivate(set) var points: CGFloat

    init(_ points: CGFloat) { self.points = points }
}

extension View {
    func recordsWidth(in width: PaneWidth) -> some View { background(PaneWidthRecorder(width: width)) }
}

private struct PaneWidthRecorder: NSViewRepresentable {
    let width: PaneWidth

    func makeNSView(context _: Context) -> Recorder { Recorder(width: width) }

    func updateNSView(_ view: Recorder, context _: Context) { view.width = width }

    final class Recorder: NSView {
        var width: PaneWidth

        init(width: PaneWidth) {
            self.width = width
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            width.points = size.width
        }

        override func hitTest(_: NSPoint) -> NSView? { nil }
    }
}
