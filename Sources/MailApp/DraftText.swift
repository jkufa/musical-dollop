import MailCore
import SwiftUI

struct DraftText: NSViewRepresentable {
    let editor: DraftEditor
    let covered: Bool
    @Environment(\.mailTheme) private var theme

    func makeCoordinator() -> Coordinator {
        Coordinator(editor)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let text = editor.bodyView
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: text.frame.size))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        if text.font != theme.editorFont { text.font = theme.editorFont }
        text.delegate = context.coordinator
        text.covered = covered
        text.focusOnOpen = editor.draft.threadID != nil || !editor.draft.recipient.isEmpty
        scroll.documentView = text
        text.setFrameSize(NSSize(width: scroll.contentSize.width, height: text.frame.height))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context _: Context) {
        guard let text = scroll.documentView as? BodyView else { return }
        text.covered = covered
        if text.font != theme.editorFont { text.font = theme.editorFont }
    }

    final class BodyView: NSTextView {
        var focusOnOpen = false
        var covered = false {
            didSet { if oldValue && !covered { claimFocus() } }
        }
        private let history = UndoManager()
        override var undoManager: UndoManager? { history }

        convenience init(draft: Draft) {
            self.init(frame: .zero)
            setAccessibilityLabel("Message")
            isRichText = false
            importsGraphics = false
            drawsBackground = false
            allowsUndo = true
            isContinuousSpellCheckingEnabled = true
            isVerticallyResizable = true
            isHorizontallyResizable = false
            autoresizingMask = [.width]
            textContainer?.widthTracksTextView = true
            textContainer?.lineFragmentPadding = 0
            textColor = .textColor
            string = draft.body
            let caret = min(max(0, draft.caret), string.utf16.count)
            setSelectedRange(NSRange(location: caret, length: 0))
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            claimFocus()
        }

        private func claimFocus() {
            guard window != nil, focusOnOpen else { return }
            Task { [weak self] in self?.takeOpeningFocus() }
        }

        var awaitsFocus: Bool { window != nil && focusOnOpen && !covered }

        func takeOpeningFocus() {
            guard awaitsFocus else { return }
            focusOnOpen = false
            window?.makeFirstResponder(self)
            scrollRangeToVisible(selectedRange())
        }

        func handleHistory(_ event: NSEvent) -> Bool {
            guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return false }
            switch event.modifierFlags.intersection([.command, .control, .option, .shift]) {
            case .command: undo(nil)
            case [.command, .shift]: redo(nil)
            default: return false
            }
            return true
        }

        @objc func undo(_: Any?) {
            guard history.canUndo else { return }
            history.undo()
            didChangeText()
        }

        @objc func redo(_: Any?) {
            guard history.canRedo else { return }
            history.redo()
            didChangeText()
        }

        override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
        override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let editor: DraftEditor
        init(_ editor: DraftEditor) { self.editor = editor }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NSTextView else { return }
            editor.draft.body = text.string
            editor.draft.caret = text.selectedRange().location
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let text = notification.object as? NSTextView, text.window != nil,
                text.string == editor.draft.body, text.selectedRange().location != editor.draft.caret
            else { return }
            editor.draft.caret = text.selectedRange().location
        }
    }
}
