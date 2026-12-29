import MailCore
import SwiftUI

struct DraftText: NSViewRepresentable {
    let editor: DraftEditor
    let opens: Bool
    let covered: Bool
    @Environment(\.mailTheme) private var theme

    func makeCoordinator() -> Coordinator {
        Coordinator(editor)
    }

    func makeNSView(context: Context) -> BodyScroll {
        BodyScroll(editor, opens: opens, delegate: context.coordinator)
    }

    func updateNSView(_: BodyScroll, context _: Context) {
        let text = editor.bodyView
        text.covered = covered
        if text.font != theme.editorFont { text.font = theme.editorFont }
    }

    final class BodyScroll: NSScrollView {
        private let editor: DraftEditor
        private let opens: Bool
        private weak var textDelegate: Coordinator?

        init(_ editor: DraftEditor, opens: Bool, delegate: Coordinator) {
            self.editor = editor
            self.opens = opens
            textDelegate = delegate
            super.init(frame: .zero)
            drawsBackground = false
            hasVerticalScroller = true
            autohidesScrollers = true
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { takeSharedBody() }
        }

        private func takeSharedBody() {
            let text = editor.bodyView
            guard documentView !== text else { return }
            text.delegate = textDelegate
            text.focusOnOpen = opens
            documentView = text
            text.setFrameSize(NSSize(width: contentSize.width, height: text.frame.height))
        }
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
