import SwiftUI

enum OpeningField: Equatable {
    case search(Int)
    case draft(DraftEditor.ID)
}

struct FieldFocus<Value: Hashable>: ViewModifier {
    let workspace: Workspace
    let value: Value
    var opens = true
    let trigger: OpeningField
    let resting: Value
    let focus: FocusState<Value>.Binding
    @State private var pending = false

    func body(content: Content) -> some View {
        content
            .onChange(of: trigger, initial: true) {
                if opens, focus.wrappedValue != value { pending = true }
            }
            .onChange(of: focus.wrappedValue) {
                if focus.wrappedValue != resting { pending = false }
            }
            .onChange(of: workspace.session.searchRequest) {
                if case .draft = trigger { pending = false }
            }
            .onChange(of: workspace.editor?.id) {
                if case .search = trigger, workspace.editor != nil { pending = false }
            }
            .background {
                if opens {
                    FieldAnchor(
                        request: trigger, covered: workspace.palette,
                        waiting: Binding(get: { pending && !workspace.palette }, set: { pending = $0 }))
                }
            }
    }
}

struct FieldAnchor: NSViewRepresentable {
    let request: OpeningField
    let covered: Bool
    let waiting: Binding<Bool>

    struct Target {
        let control: NSTextField
        @Binding var waiting: Bool
    }

    func makeNSView(context _: Context) -> Mark { Mark() }

    func updateNSView(_ mark: Mark, context _: Context) {
        mark.waiting = waiting
        mark.request = request
        mark.covered = covered
    }

    static func field(for request: OpeningField, in root: NSView, layout: Bool = true) -> Target? {
        var marks = [Mark]()
        var fields = [NSTextField]()
        func collect(_ view: NSView) {
            if let mark = view as? Mark {
                marks.append(mark)
            } else if let field = view as? NSTextField, field.isEditable {
                fields.append(field)
            } else {
                view.subviews.forEach { collect($0) }
            }
        }
        collect(root)
        if layout {
            for view in marks.flatMap({ sequence(first: $0, next: \.superview) }) { view.needsLayout = true }
            root.needsLayout = true
            root.layoutSubtreeIfNeeded()
        }
        guard let mark = marks.first(where: { $0.request == request && $0.window === root.window }) else { return nil }
        let center = CGPoint(x: mark.bounds.midX, y: mark.bounds.midY)
        guard
            let field = fields.first(where: { field in
                field.window === root.window && field.isEnabled
                    && field.bounds.contains(field.convert(center, from: mark))
            })
        else { return nil }
        return Target(control: field, waiting: mark.waiting)
    }

    final class Mark: NSView {
        fileprivate var request: OpeningField? {
            didSet { if request != oldValue { claimFocusOnceInstalled() } }
        }
        fileprivate var covered = false {
            didSet { if oldValue && !covered { claimFocusOnceInstalled(evenIfMoved: true) } }
        }
        fileprivate var waiting = Binding.constant(false)

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            claimFocusOnceInstalled()
        }

        private func claimFocusOnceInstalled(evenIfMoved: Bool = false) {
            guard let window else { return }
            let origin = window.focusOwner
            Task { [weak self, weak origin] in self?.claimFocus(from: origin, evenIfMoved: evenIfMoved) }
        }

        private func claimFocus(from origin: NSResponder?, evenIfMoved: Bool) {
            guard waiting.wrappedValue, let request, let window, let root = window.contentView,
                let field = FieldAnchor.field(for: request, in: root), field.waiting
            else { return }
            let owner = window.focusOwner
            let moved = owner !== origin && (window.firstResponder is NSTextView || owner is ConversationTable)
            if moved && !evenIfMoved || window.makeFirstResponder(field.control) { field.waiting = false }
        }
    }
}

struct DraftPlace {
    weak var draft: DraftEditor?
    weak var view: NSView?
    var selection = NSRange()

    func restoreFocus(in editor: DraftEditor?) {
        guard let editor, editor === draft, let view, let window = editor.bodyView.window, view.window === window,
            window.makeFirstResponder(view), let text = (view as? NSTextField)?.currentEditor()
        else { return }
        text.selectedRange = selection
    }
}

extension Workspace {
    var draftPlace: DraftPlace? {
        guard let draft = session.editor, let window = draft.bodyView.window, let root = window.contentView
        else { return nil }
        let body = draft.bodyView
        if window.firstResponder === body || body.awaitsFocus { return DraftPlace(draft: draft, view: body) }
        let recipient = FieldAnchor.field(for: .draft(draft.id), in: root, layout: false)
        if let recipient, recipient.waiting { return DraftPlace(draft: draft, view: recipient.control) }
        if window.firstResponder === window { return session.placeBeforeSearch }
        guard let text = window.firstResponder as? NSTextView, text.isFieldEditor else { return nil }
        let field = text.delegate as? NSTextField
        let search = FieldAnchor.field(for: .search(session.searchRequest), in: root, layout: false)
        if field is PaletteField || field === search?.control { return session.placeBeforeSearch }
        return DraftPlace(draft: draft, view: field, selection: text.selectedRange())
    }
}

extension NSWindow {
    fileprivate var focusOwner: NSResponder? {
        guard let text = firstResponder as? NSTextView, text.isFieldEditor else { return firstResponder }
        return text.delegate as? NSResponder
    }
}
