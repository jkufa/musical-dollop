import AppKit
import SwiftUI

extension View {
    func onceSheetTakesKeyboard(perform action: @escaping () -> Void) -> some View {
        background { KeyWindowWatcher(action: action).frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

private struct KeyWindowWatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context _: Context) -> Watcher { Watcher() }

    func updateNSView(_ watcher: Watcher, context _: Context) { watcher.action = action }

    final class Watcher: NSView {
        fileprivate var action: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWaiting()
            guard let window else { return }
            guard !window.isKeyWindow else { return becameKey() }
            NotificationCenter.default.addObserver(
                self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        }

        private func stopWaiting() {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        @objc private func becameKey() {
            stopWaiting()
            Task { [weak self] in
                guard let self, window != nil else { return }
                action?()
            }
        }
    }
}
