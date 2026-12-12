import SwiftUI

struct WindowKeys: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context _: Context) -> KeyMonitor {
        KeyMonitor(workspace: workspace)
    }

    func updateNSView(_ view: KeyMonitor, context _: Context) {
        view.workspace = workspace
        view.updatePaletteFocus(visible: workspace.palette, zen: workspace.zen)
    }

    final class KeyMonitor: NSView {
        var workspace: Workspace
        private var monitor: Any?
        private weak var previousFocus: NSView?
        private var showingPalette = false
        private var wasZen = false

        func updatePaletteFocus(visible: Bool, zen: Bool) {
            guard showingPalette != visible, let window else { return }
            showingPalette = visible
            if visible {
                wasZen = zen
                previousFocus = window.firstResponder as? NSView
            } else {
                if wasZen == zen, let previousFocus, previousFocus.window === window {
                    window.makeFirstResponder(previousFocus)
                    if previousFocus is DraftText.BodyView {
                        Task { [weak previousFocus, weak window] in
                            guard let previousFocus, let window, previousFocus.window === window,
                                window.firstResponder === window || window.firstResponder == nil
                            else { return }
                            window.makeFirstResponder(previousFocus)
                        }
                    }
                }
                previousFocus = nil
            }
        }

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
                if let body = editor as? DraftText.BodyView, !workspace.palette {
                    if workspace.editor?.bodyView !== body {
                        window.makeFirstResponder(nil)
                    } else if body.handleHistory(event) {
                        return nil
                    }
                }
                let editing = (window.firstResponder as? NSTextView)?.isEditable == true
                let handled = workspace.handleKey(event, editing: editing)
                return handled ? nil : event
            }
        }
    }
}

extension Workspace {
    private func dismiss() -> Bool {
        if palette {
            if step == nil { togglePalette() } else { showPalette() }
        } else if editor != nil {
            run(.fold)
        } else if zen {
            run(.zen)
        } else {
            return false
        }
        return true
    }

    func handleKey(_ event: NSEvent, editing: Bool) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command && event.keyCode == 36 && editing && !palette && editor != nil {
            if !event.isARepeat { send() }
            return true
        }
        if modifiers == .command && key == "k" {
            togglePalette()
            return true
        }
        if !palette, let command = shortcut(event, modifiers: modifiers, editing: editing), enabled(command) {
            if !event.isARepeat { run(command) }
            return true
        }
        guard modifiers.isEmpty, palette || !editing || (event.keyCode == 53 && editor != nil) else { return false }
        return navigate(event, key: key)
    }

    private func navigate(_ event: NSEvent, key: String?) -> Bool {
        switch event.keyCode {
        case 53:
            return dismiss()
        case 36, 76:
            guard palette else { return false }
            if !event.isARepeat { confirm() }
        case 125, 126:
            let next = event.keyCode == 125
            if palette {
                moveHighlight(by: next ? 1 : -1)
            } else if !zen {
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

    private func shortcut(_ event: NSEvent, modifiers: NSEvent.ModifierFlags, editing: Bool) -> MailCommand? {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch modifiers {
        case .command:
            if key == "z" && !editing { return .undo }
            return ["1": .space(.work), "2": .space(.personal), "n": .compose, "r": .reply, "j": .jump][key]
        case [.command, .shift]:
            return ["r": .replyAll, "s": .schedule, "d": .density, "l": .samples][key]
        case [.command, .option]:
            return ["s": .sidebar, "z": .zen][key]
        case .control where event.keyCode == 48: return .nextSection
        case [.control, .shift] where event.keyCode == 48: return .previousSection
        case [] where !editing: return ["e": .settle, "v": .move][key]
        default: return nil
        }
    }
}
