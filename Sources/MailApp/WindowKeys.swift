import Combine
import MailCore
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
        private weak var shown: SpaceSession?
        private weak var previousFocus: NSView?
        private var previousSelection: NSRange?
        private var showingPalette = false
        private weak var paletteSession: SpaceSession?
        private var wasZen = false
        private var searchBeforePalette = 0
        private var opening: OpeningField?
        private var responder: AnyCancellable?
        private var endEditing: AnyCancellable?
        private weak var focusOutsideZen: NSView?
        private var readingInZen = false

        func updateZenFocus(zen: Bool) {
            guard readingInZen != zen else { return }
            readingInZen = zen
            guard !zen else { return }
            let origin = focusOutsideZen
            Task { [weak self, weak origin] in
                guard let self, let window, let origin, origin.window === window, opening == nil,
                    workspace.session.openingField == nil, !workspace.zen, !workspace.palette,
                    window.firstResponder === window || window.firstResponder is ReadingFocus.Target
                else { return }
                window.makeFirstResponder(origin)
            }
        }

        private func trackFocus(_ responder: NSResponder?) {
            let text = responder as? NSTextView
            setEditingText(text?.isEditable == true)
            guard !workspace.zen, !workspace.palette else { return }
            if workspace.searchOpen, let draft = workspace.editor, responder === draft.bodyView {
                workspace.session.placeBeforeSearch = DraftPlace(draft: draft)
            }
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
                paletteSession = workspace.session
                searchBeforePalette = workspace.session.searchRequest
                let text = window.firstResponder as? NSTextView
                let owner: AnyObject? = text?.isFieldEditor == true ? text?.delegate : window.firstResponder
                previousFocus = owner as? NSView
                previousSelection = text?.selectedRange()
            } else {
                let changedSpace = paletteSession !== workspace.session
                if !changedSpace, searchBeforePalette != workspace.session.searchRequest {
                    workspace.session.placeBeforeSearch = workspace.place(for: workspace.focusBeforePalette)
                }
                let opensField = opening != nil || workspace.session.openingField != nil
                if opensField && previousFocus is ConversationTable || changedSpace && previousSelection != nil {
                    previousFocus = nil
                }
                if wasZen == zen, let previousFocus, previousFocus.window === window {
                    window.makeFirstResponder(previousFocus)
                    if let previousSelection, let editor = (previousFocus as? NSTextField)?.currentEditor() {
                        editor.selectedRange = previousSelection
                    }
                    if previousFocus is DraftText.BodyView {
                        Task { [weak self, weak previousFocus] in
                            guard let self, let window = self.window, opening == nil, let previousFocus,
                                previousFocus.window === window,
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

        private func followSession() {
            guard shown !== workspace.session || !workspace.onScreen else { return }
            opening = nil
            finishFocusTransfer()
            shown = workspace.session
        }

        private static func activeMonitor(in view: NSView?) -> KeyMonitor? {
            guard let view else { return nil }
            if let monitor = view as? KeyMonitor { return monitor.workspace.onScreen ? monitor : nil }
            return view.subviews.lazy.compactMap { activeMonitor(in: $0) }.first
        }

        private var pendingReply: OpeningField? {
            workspace.editor.flatMap { $0.bodyView.awaitsFocus ? .draft($0.id) : nil }
        }

        private func trackOpeningField() {
            let session = workspace.session
            if case .draft(let id) = opening, id != session.editor?.id { opening = nil }
            guard let field = session.openingField else { return }
            session.openingField = nil
            if case .search = field, !workspace.searchOpen || workspace.zen { return }
            opening = field
            if !workspace.palette { finishFocusTransfer() }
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
            if let field {
                let focusedElsewhere =
                    window.firstResponder is ConversationTable || window.firstResponder is NSTextView
                if !field.waiting, event.dependsOnEditing || focusedElsewhere { return false }
                if field.control.currentEditor() != nil || field.takeFocus() {
                    field.waiting = false
                    return false
                }
            }
            self.opening = opening
            return true
        }

        private func searchHasFocus(in window: NSWindow, layout: Bool = true) -> Bool {
            let request = OpeningField.search(workspace.session.searchRequest)
            guard workspace.searchOpen, !workspace.palette, let root = window.contentView,
                let field = FieldAnchor.field(for: request, in: root, layout: layout)
            else { return false }
            return field.control.currentEditor() != nil || field.waiting && opening == request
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
            responder = window?.publisher(for: \.firstResponder).sink { [weak self] in self?.trackFocus($0) }
            endEditing = nil
            guard window != nil else { return }
            shown = workspace.session
            endEditing = NotificationCenter.default.publisher(for: NSText.didEndEditingNotification).sink {
                [weak self] note in
                guard let self, let text = note.object as? NSTextView, text.window === window,
                    let field = text.delegate as? NSTextField, workspace.searchOpen,
                    let root = window?.contentView, workspace.session.placeBeforeSearch?.field(in: root) === field
                else { return }
                workspace.session.placeBeforeSearch?.selection = text.selectedRange()
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                return filter(event)
            }
        }

        func filter(_ event: NSEvent) -> NSEvent? {
            guard let window, window === event.window else { return event }
            followSession()
            if workspace.onScreen, self.window === window { return respond(to: event, in: window) }
            guard let next = Self.activeMonitor(in: window.contentView) else {
                return event.type == .keyDown ? nil : event
            }
            return next.filter(event)
        }

        private func respond(to event: NSEvent, in window: NSWindow) -> NSEvent? {
            trackOpeningField()
            guard event.type == .keyDown else {
                if workspace.searchOpen, !workspace.palette {
                    workspace.session.placeBeforeSearch = workspace.draftPlace
                }
                settleOpeningBeforeClick(in: window)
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
                || (event.keyCode == 36 && editsHeader(in: window) && !searchHasFocus(in: window, layout: false))
            let handled = handle(event, editing: editing, composing: composing)
            return handled ? nil : event
        }

        private func settleOpeningBeforeClick(in window: NSWindow) {
            defer { opening = nil }
            guard !workspace.palette else { return }
            let composing = (window.firstResponder as? NSTextView)?.hasMarkedText() == true
            if let body = workspace.editor?.bodyView, body.awaitsFocus {
                body.focusOnOpen = false
                if !composing { window.makeFirstResponder(body) }
            } else if let opening, let root = window.contentView,
                let field = FieldAnchor.field(for: opening, in: root, layout: false), field.waiting
            {
                if case .draft = opening, !composing { _ = field.takeFocus() }
                field.waiting = false
            }
        }

        private func editsHeader(in window: NSWindow) -> Bool {
            guard let draft = workspace.editor else { return false }
            guard !draft.editingHeader, let root = window.contentView else { return draft.editingHeader }
            let field = (window.firstResponder as? NSTextView)?.delegate as? NSTextField
            return field.flatMap { FieldAnchor.header(of: $0, in: root) }?.draft == draft.id
        }

        private func showPaletteField(in window: NSWindow) {
            let searching = (window.firstResponder as? NSTextView)?.delegate is PaletteField
            if workspace.palette != searching { finishFocusTransfer() }
        }

        private func handle(_ event: NSEvent, editing: Bool, composing: Bool) -> Bool {
            let session = workspace.session
            let wasInZen = session.zen
            guard workspace.handleKey(event, editing: editing, composing: composing) else { return false }
            guard workspace.session === session, workspace.onScreen else {
                followSession()
                trackOpeningField()
                return true
            }
            if !wasInZen, session.zen { finishFocusTransfer() }
            trackOpeningField()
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
    fileprivate var onScreen: Bool { accounts?.current.map { $0 === self } ?? true }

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
