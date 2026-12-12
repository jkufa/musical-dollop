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
        let text = BodyView()
        text.setAccessibilityLabel("Message")
        text.isRichText = false
        text.importsGraphics = false
        text.drawsBackground = false
        text.allowsUndo = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.font = theme.editorFont
        text.textColor = .textColor
        text.string = editor.draft.body
        let caret = min(max(0, editor.draft.caret), text.string.utf16.count)
        text.setSelectedRange(NSRange(location: caret, length: 0))
        text.delegate = context.coordinator
        text.focusOnOpen = editor.draft.threadID != nil || !editor.draft.recipient.isEmpty
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context _: Context) {
        (scroll.documentView as? NSTextView)?.font = theme.editorFont
    }

    final class BodyView: NSTextView {
        var focusOnOpen = false
        private let history = UndoManager()
        override var undoManager: UndoManager? { history }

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
