import MailCore
import SwiftUI

struct DraftText: NSViewRepresentable {
    let editor: DraftEditor
    @Environment(\.mailTheme) private var theme

    func makeCoordinator() -> Coordinator {
        Coordinator(editor)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let text = editor.bodyView
        if text.font != theme.editorFont { text.font = theme.editorFont }
        text.delegate = context.coordinator
        text.focusOnOpen = editor.draft.threadID != nil || !editor.draft.recipient.isEmpty
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context _: Context) {
        guard let text = scroll.documentView as? NSTextView, text.font != theme.editorFont else { return }
        text.font = theme.editorFont
    }

    final class BodyView: NSTextView {
        var focusOnOpen = false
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
            guard window != nil, focusOnOpen else { return }
            focusOnOpen = false
            Task { [weak self] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
                scrollRangeToVisible(selectedRange())
            }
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
