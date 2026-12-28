import Combine
import SwiftUI

struct WindowKeys: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context _: Context) -> KeyMonitor {
        KeyMonitor(workspace: workspace)
    }

    func updateNSView(_ view: KeyMonitor, context _: Context) {
        view.workspace = workspace
        view.updatePaletteFocus(visible: workspace.palette, zen: workspace.zen)
        view.updateZenFocus(zen: workspace.zen)
    }

    final class KeyMonitor: NSView {
        var workspace: Workspace
        private var monitor: Any?
        private weak var previousFocus: NSView?
        private var previousSelection: NSRange?
        private var showingPalette = false
        private var wasZen = false
        private var searchBeforePalette = 0
        private var opening: OpeningField?
        private weak var lastSession: SpaceSession?
        private var lastSearchRequest: Int
        private var responder: AnyCancellable?
        private weak var focusOutsideZen: NSView?
        private var readingInZen = false

        func updateZenFocus(zen: Bool) {
            guard readingInZen != zen else { return }
            readingInZen = zen
            guard !zen else { return }
            let origin = focusOutsideZen
            Task { [weak self, weak origin] in
                guard let self, let window, let origin, origin.window === window, opening == nil,
                    !workspace.zen, !workspace.palette,
                    window.firstResponder === window || window.firstResponder is ReadingFocus.Target
                else { return }
                window.makeFirstResponder(origin)
            }
        }

        private func trackFocus(_ responder: NSResponder?) {
            let text = responder as? NSTextView
            setEditingText(text?.isEditable == true)
            guard !workspace.zen, !workspace.palette else { return }
            focusOutsideZen = text?.isFieldEditor == true ? nil : responder as? NSView
        }

        private func setEditingText(_ editing: Bool) {
            if workspace.editingText != editing { workspace.editingText = editing }
        }

        func updatePaletteFocus(visible: Bool, zen: Bool) {
            guard showingPalette != visible, let window else { return }
            showingPalette = visible
            if visible {
                wasZen = zen
                searchBeforePalette = workspace.session.searchRequest
                let text = window.firstResponder as? NSTextView
                let owner: AnyObject? = text?.isFieldEditor == true ? text?.delegate : window.firstResponder
                previousFocus = owner as? NSView
                previousSelection = text?.selectedRange()
            } else {
                if searchBeforePalette != workspace.session.searchRequest, !(previousFocus is NSTextField) {
                    let draft = workspace.editor
                    workspace.session.draftBeforeSearch = previousFocus === draft?.bodyView ? draft : nil
                }
                if opening != nil, previousFocus is ConversationTable { previousFocus = nil }
                if wasZen == zen, let previousFocus, previousFocus.window === window {
                    window.makeFirstResponder(previousFocus)
                    if let previousSelection, let editor = (previousFocus as? NSTextField)?.currentEditor() {
                        editor.selectedRange = previousSelection
                    }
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
                previousSelection = nil
            }
        }

        private var pendingReply: OpeningField? {
            workspace.editor.flatMap { $0.bodyView.awaitsFocus ? .draft($0.id) : nil }
        }

        private func trackSearchRequest(for event: NSEvent) {
            let session = workspace.session
            guard lastSession !== session || lastSearchRequest != session.searchRequest else { return }
            defer {
                lastSession = session
                lastSearchRequest = session.searchRequest
            }
            guard event.type == .keyDown, lastSession === session, workspace.searchOpen, !workspace.zen
            else { return }
            opening = .search(session.searchRequest)
            finishFocusTransfer()
        }

        private func awaitsOpeningField(for event: NSEvent, in window: NSWindow) -> Bool {
            guard let opening = opening ?? pendingReply, !workspace.palette, event.keyCode != 53,
                event.dependsOnEditing || event.modifierFlags.isDisjoint(with: [.command, .control]),
                (window.firstResponder as? NSTextView)?.hasMarkedText() != true, let root = window.contentView
            else { return false }
            let field = FieldAnchor.field(for: opening, in: root)
            self.opening = nil
            switch opening {
            case .search(let request):
                guard request == workspace.session.searchRequest, !workspace.zen, workspace.searchOpen
                else { return false }
            case .draft(let id):
                guard let editor = workspace.editor, editor.id == id else { return false }
                if editor.bodyView.awaitsFocus {
                    editor.bodyView.takeOpeningFocus()
                    return window.firstResponder !== editor.bodyView
                }
                if window.firstResponder === editor.bodyView || field == nil && !editor.bodyView.focusOnOpen {
                    return false
                }
            }
            if let (control, waiting) = field {
                let focusedElsewhere =
                    window.firstResponder is ConversationTable || window.firstResponder is NSTextView
                if !waiting, event.dependsOnEditing || focusedElsewhere { return false }
                if control.currentEditor() != nil || window.makeFirstResponder(control) { return false }
            }
            self.opening = opening
            return true
        }

        private func searchHasFocus(in window: NSWindow, layout: Bool = true) -> Bool {
            let request = OpeningField.search(workspace.session.searchRequest)
            guard workspace.searchOpen, !workspace.palette, let root = window.contentView,
                let (field, waiting) = FieldAnchor.field(for: request, in: root, layout: layout)
            else { return false }
            return field.currentEditor() != nil || waiting && opening == request
        }

        init(workspace: Workspace) {
            self.workspace = workspace
            lastSession = workspace.session
            lastSearchRequest = workspace.session.searchRequest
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
            responder = window?.publisher(for: \.firstResponder).sink { [weak self] in self?.trackFocus($0) }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                return filter(event)
            }
        }

        func filter(_ event: NSEvent) -> NSEvent? {
            guard let window, window === event.window else { return event }
            trackSearchRequest(for: event)
            guard event.type == .keyDown else {
                opening = nil
                return event
            }
            showPaletteField(in: window)
            let awaitsField = awaitsOpeningField(for: event, in: window)
            if awaitsField, event.dependsOnEditing { return nil }
            let editor = window.firstResponder as? NSTextView
            if editor?.hasMarkedText() == true { return event }
            if let body = editor as? DraftText.BodyView, !workspace.palette {
                if workspace.editor?.bodyView !== body {
                    window.makeFirstResponder(nil)
                } else if body.handleHistory(event) {
                    return nil
                }
            }
            if event.isEscape, !event.isARepeat, !workspace.sheetPresented, searchHasFocus(in: window) {
                workspace.closeSearch(returningFocus: true)
                return nil
            }
            let editing = awaitsField || (window.firstResponder as? NSTextView)?.isEditable == true
            setEditingText(editing)
            let composing =
                editor is DraftText.BodyView
                || (event.keyCode == 36 && workspace.editor?.editingHeader == true
                    && !searchHasFocus(in: window, layout: false))
            let handled = handle(event, editing: editing, composing: composing)
            return handled ? nil : event
        }

        private func showPaletteField(in window: NSWindow) {
            let searching = (window.firstResponder as? NSTextView)?.delegate is PaletteField
            if workspace.palette != searching { finishFocusTransfer() }
        }

        private func handle(_ event: NSEvent, editing: Bool, composing: Bool) -> Bool {
            let session = workspace.session
            let search = session.searchRequest
            let draft = session.editor?.id
            let wasInZen = session.zen
            guard workspace.handleKey(event, editing: editing, composing: composing) else { return false }
            guard workspace.session === session else {
                opening = nil
                return true
            }
            if !wasInZen, session.zen { finishFocusTransfer() }
            if search != session.searchRequest {
                lastSearchRequest = session.searchRequest
                opening = .search(session.searchRequest)
            } else if draft != session.editor?.id {
                opening = session.editor.map { .draft($0.id) }
            } else {
                return true
            }
            if opening != nil, !workspace.palette { finishFocusTransfer() }
            return true
        }

        private func finishFocusTransfer() {
            guard let root = window?.contentView else { return }
            root.needsLayout = true
            root.layoutSubtreeIfNeeded()
        }
    }
}

extension NSEvent {
    fileprivate var isEscape: Bool {
        keyCode == 53 && modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
    }

    fileprivate var dependsOnEditing: Bool {
        let modifiers = modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .control || modifiers == [.control, .shift] { return keyCode != 48 }
        guard modifiers.contains(.command), !modifiers.contains(.control) else { return false }
        if [36, 51, 76, 117].contains(keyCode) || (123...126).contains(keyCode) { return true }
        guard let key = charactersIgnoringModifiers?.lowercased() else { return false }
        return (modifiers == .command && ["a", "c", "v", "x", "z"].contains(key))
            || (key == "v" && modifiers.contains(.shift))
            || (modifiers == [.command, .shift] && ["z", "f", "a"].contains(key))
    }
}

extension Workspace {
    private func dismiss() -> Bool {
        if palette {
            if step == nil || step == .suggestions { togglePalette() } else { showPalette() }
        } else if editor != nil {
            run(.fold)
        } else if zen {
            run(.zen)
        } else {
            return false
        }
        return true
    }

    func handleKey(_ event: NSEvent, editing: Bool, composing: Bool = false) -> Bool {
        guard !sheetPresented else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.isARepeat && actsOncePerPress(event, modifiers: modifiers) { return true }
        if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "a" {
            if !editing && !palette && !event.isARepeat { run(.suggestions) }
            return true
        }
        if handleWindowAction(event, modifiers: modifiers) || (editing && ignoresTyping(event, modifiers: modifiers)) {
            return true
        }
        if modifiers == .command && event.keyCode == 36 && editing && composing && !palette && editor != nil {
            if !event.isARepeat { send() }
            return true
        }
        if step == nil, let command = shortcut(event, modifiers: modifiers, editing: editing || palette),
            enabled(command)
        {
            if !event.isARepeat { run(command) }
            return true
        }
        guard modifiers.isEmpty, palette || !editing || (event.keyCode == 53 && editor != nil) else { return false }
        return navigate(event)
    }

    private func actsOncePerPress(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        switch modifiers {
        case []: event.keyCode == 53 || step == .suggestions && highlight < 0
        case .command: event.charactersIgnoringModifiers?.lowercased() == "k"
        default: false
        }
    }

    private func ignoresTyping(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        let leavesField = [48, 53].contains(event.keyCode)
        return awaitingSuggestion && !leavesField && modifiers.isDisjoint(with: [.command, .control])
    }

    private func handleWindowAction(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command && key == ",", !palette, let accounts {
            if !event.isARepeat { accounts.presented = true }
            return true
        }
        if modifiers == [.command, .option] && key == "r", connection != nil {
            if !event.isARepeat { refreshMail() }
            return true
        }
        if modifiers == .command && key == "/" {
            if !event.isARepeat { run(.guide) }
            return true
        }
        if modifiers == .command && key == "k" {
            togglePalette()
            return true
        }
        return false
    }

    private func navigate(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53:
            return dismiss()
        case 36, 76:
            if palette {
                if !event.isARepeat { confirm() }
            } else if case .draft(let draft) = selectedItem {
                if !event.isARepeat { run(.resume(draft.id)) }
            } else {
                return false
            }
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
            return false
        }
        return true
    }

    private func shortcut(_ event: NSEvent, modifiers: NSEvent.ModifierFlags, editing: Bool) -> MailCommand? {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch modifiers {
        case .command:
            if key == "z" && !editing { return .undo }
            return ["1": .space(.work), "2": .space(.personal), "n": .compose, "r": .reply, "j": .jump, "f": .search][
                key]
        case [.command, .shift]:
            if key == "f" && !editing { return .toggleFocus }
            return ["r": .replyAll, "s": .schedule, "d": .density, "l": .samples][key]
        case [.command, .option]:
            return ["s": .sidebar, "z": .zen, "u": .undoSend][key]
        case .control where event.keyCode == 48: return .nextSection
        case [.control, .shift] where event.keyCode == 48: return .previousSection
        case [] where !editing: return MailCommand.letterCommand(for: key)
        default: return nil
        }
    }
}
