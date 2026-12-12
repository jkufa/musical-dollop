import SwiftUI

struct WindowKeys: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context _: Context) -> KeyMonitor {
        KeyMonitor(workspace: workspace)
    }

    func updateNSView(_ view: KeyMonitor, context _: Context) {
        view.workspace = workspace
        view.updatePaletteFocus(visible: workspace.palette, reading: workspace.reading)
    }

    final class KeyMonitor: NSView {
        var workspace: Workspace
        private var monitor: Any?
        private weak var previousFocus: NSView?
        private var showingPalette = false
        private var wasReading = false

        func updatePaletteFocus(visible: Bool, reading: Bool) {
            guard showingPalette != visible, let window else { return }
            showingPalette = visible
            if visible {
                wasReading = reading
                previousFocus = window.firstResponder as? NSView
            } else {
                if wasReading == reading, let previousFocus, previousFocus.window === window {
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
                if !workspace.palette, let body = editor as? DraftText.BodyView, body.handleHistory(event) {
                    return nil
                }
                let handled = workspace.handleKey(event, editing: editor?.isEditable == true)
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
        } else if reading {
            run(.open)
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
        if !palette, let command = shortcut(key, modifiers: modifiers, editing: editing), enabled(command) {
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

    private func shortcut(_ key: String?, modifiers: NSEvent.ModifierFlags, editing: Bool) -> MailCommand? {
        if modifiers == .command {
            if key == "z" && !editing { return .undo }
            let commands: [String: MailCommand] = [
                "1": .space(.work), "2": .space(.personal), "n": .compose, "r": .reply,
            ]
            return commands[key ?? ""]
        }
        if modifiers == [.command, .shift] {
            if key == "r" { return .replyAll }
            if key == "s" { return .schedule }
        }
        guard modifiers.isEmpty, !editing else { return nil }
        if key == "e" { return .archive }
        if key == "v" { return .move }
        return nil
    }
}
