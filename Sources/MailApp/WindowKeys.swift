import SwiftUI

struct WindowKeys: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context _: Context) -> KeyMonitor {
        KeyMonitor(workspace: workspace)
    }

    func updateNSView(_ view: KeyMonitor, context _: Context) {
        view.workspace = workspace
    }

    final class KeyMonitor: NSView {
        var workspace: Workspace
        private var monitor: Any?

        init(workspace: Workspace) {
            self.workspace = workspace
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window === event.window else { return event }
                let editor = window.firstResponder as? NSTextView
                if editor?.hasMarkedText() == true { return event }
                let handled = workspace.handleKey(event, editing: editor?.isEditable == true)
                if handled && !workspace.palette && editor?.isFieldEditor == true {
                    window.makeFirstResponder(nil)
                }
                return handled ? nil : event
            }
        }
    }
}

extension Workspace {
    private func dismiss() -> Bool {
        if palette { togglePalette() } else if reading { run(.open) } else { return false }
        return true
    }

    func handleKey(_ event: NSEvent, editing: Bool) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command && key == "k" {
            togglePalette()
            return true
        }
        guard modifiers.isEmpty, palette || !editing else { return false }
        switch event.keyCode {
        case 53:
            return dismiss()
        case 36, 76:
            if !event.isARepeat { confirm() }
        case 125, 126:
            let next = event.keyCode == 125
            if palette {
                moveHighlight(by: next ? 1 : -1)
            } else if !reading {
                run(next ? .next : .previous)
            } else {
                return false
            }
        default:
            guard !palette, key == "j" || key == "k" else { return false }
            run(key == "j" ? .next : .previous)
        }
        return true
    }
}
