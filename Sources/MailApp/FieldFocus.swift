import SwiftUI

enum OpeningField: Equatable {
    case search(Int)
    case draft(DraftEditor.ID)
}

struct DraftHeader: Equatable {
    let draft: DraftEditor.ID
    let label: String
}

struct FieldFocus<Value: Hashable>: ViewModifier {
    let workspace: Workspace
    let value: Value
    var opens = true
    let trigger: OpeningField
    var header: DraftHeader?
    var selection: NSRange?
    let resting: Value
    let focus: FocusState<Value>.Binding
    @State private var pending = false

    func body(content: Content) -> some View {
        content
            .onChange(of: trigger, initial: true) {
                if opens, workspace.session.takesFocus(trigger), focus.wrappedValue != value { pending = true }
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
                FieldAnchor(
                    request: opens ? trigger : nil, header: header, selection: selection, covered: workspace.palette,
                    waiting: Binding(get: { pending && !workspace.palette }, set: { pending = $0 }))
            }
    }
}

struct FieldAnchor: NSViewRepresentable {
    let request: OpeningField?
    let header: DraftHeader?
    let selection: NSRange?
    let covered: Bool
    let waiting: Binding<Bool>

    struct Target {
        let control: NSTextField
        let header: DraftHeader?
        let selection: NSRange?
        @Binding var waiting: Bool

        func takeFocus() -> Bool { control.takeFocus(selecting: selection) }
    }

    func makeNSView(context _: Context) -> Mark { Mark() }

    func updateNSView(_ mark: Mark, context _: Context) {
        mark.waiting = waiting
        mark.header = header
        mark.selection = selection
        mark.request = request
        mark.covered = covered
    }

    static func field(for request: OpeningField, in root: NSView, layout: Bool = true) -> Target? {
        target(in: root, layout: layout) { mark, _ in mark.request == request }
    }

    static func field(for header: DraftHeader, in root: NSView) -> NSTextField? {
        target(in: root, layout: false) { mark, _ in mark.header == header }?.control
    }

    static func header(of field: NSTextField, in root: NSView) -> DraftHeader? {
        target(in: root, layout: false) { mark, control in mark.header != nil && control === field }?.header
    }

    private static func target(
        in root: NSView, layout: Bool, where matches: (Mark, NSTextField) -> Bool
    ) -> Target? {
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
        return marks.filter { $0.window === root.window }.compactMap { mark in
            fields.first { $0.window === root.window && $0.isEnabled && mark.lies(in: $0) && matches(mark, $0) }
                .map { Target(control: $0, header: mark.header, selection: mark.selection, waiting: mark.waiting) }
        }.first
    }

    final class Mark: NSView {
        fileprivate var request: OpeningField? {
            didSet { if request != oldValue { claimFocusOnceInstalled() } }
        }
        fileprivate var header: DraftHeader?
        fileprivate var selection: NSRange?
        fileprivate var covered = false {
            didSet { if oldValue && !covered { claimFocusOnceInstalled(evenIfMoved: true) } }
        }
        fileprivate var waiting = Binding.constant(false)

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            claimFocusOnceInstalled()
        }

        fileprivate func lies(in field: NSTextField) -> Bool {
            field.bounds.contains(field.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: self))
        }

        private func claimFocusOnceInstalled(evenIfMoved: Bool = false) {
            guard request != nil, let window else { return }
            let origin = window.focusOwner
            Task { [weak self, weak origin] in self?.claimFocus(from: origin, evenIfMoved: evenIfMoved) }
        }

        private func claimFocus(from origin: NSResponder?, evenIfMoved: Bool) {
            guard waiting.wrappedValue, let request, let window, let root = window.contentView,
                let field = FieldAnchor.field(for: request, in: root), field.waiting
            else { return }
            let owner = window.focusOwner
            let moved = owner !== origin && (window.firstResponder is NSTextView || owner is ConversationTable)
            if moved && !evenIfMoved || field.takeFocus() { field.waiting = false }
        }
    }
}

struct DraftPlace {
    weak var draft: DraftEditor?
    var header: String?
    var selection: NSRange?

    func field(in root: NSView) -> NSTextField? {
        guard let draft, let header else { return nil }
        return FieldAnchor.field(for: DraftHeader(draft: draft.id, label: header), in: root)
    }

    func restoreFocus(in editor: DraftEditor?) {
        guard let editor, editor === draft, let window = editor.bodyView.window, let root = window.contentView
        else { return }
        guard header != nil else {
            window.makeFirstResponder(editor.bodyView)
            return
        }
        _ = field(in: root)?.takeFocus(selecting: selection)
    }
}

enum WritingFocus {
    case search
    case draft(DraftPlace?)
}

extension SpaceSession {
    func takesFocus(_ field: OpeningField) -> Bool {
        switch (focusOnReturn, field) {
        case (.search, .draft), (.draft, .search): false
        default: true
        }
    }

    func returningPlace(in editor: DraftEditor) -> DraftPlace? {
        guard case .draft(let place?) = focusOnReturn, place.draft === editor else { return nil }
        return place
    }
}

extension Workspace {
    var writingFocus: WritingFocus? {
        guard let draft = session.editor, let window = draft.bodyView.window, let root = window.contentView
        else { return nil }
        let request = OpeningField.search(session.searchRequest)
        let search = searchOpen ? FieldAnchor.field(for: request, in: root, layout: false) : nil
        if search?.waiting ?? (searchOpen && session.openingField == request) { return .search }
        let body = draft.bodyView
        if window.firstResponder === body || body.awaitsFocus { return .draft(DraftPlace(draft: draft)) }
        let opening = FieldAnchor.field(for: .draft(draft.id), in: root, layout: false)
        if let opening, opening.waiting {
            return .draft(DraftPlace(draft: draft, header: opening.header?.label, selection: opening.selection))
        }
        if search?.control.currentEditor() != nil { return .search }
        if window.firstResponder === window { return .draft(session.placeBeforeSearch) }
        guard let text = window.firstResponder as? NSTextView, text.isFieldEditor,
            let field = text.delegate as? NSTextField
        else { return .draft(nil) }
        if field is PaletteField { return .draft(session.placeBeforeSearch) }
        guard let header = FieldAnchor.header(of: field, in: root), header.draft == draft.id else { return .draft(nil) }
        return .draft(DraftPlace(draft: draft, header: header.label, selection: text.selectedRange()))
    }

    var draftPlace: DraftPlace? { place(for: writingFocus) }

    func place(for focus: WritingFocus?) -> DraftPlace? {
        switch focus {
        case .search: session.placeBeforeSearch
        case .draft(let place): place
        case nil: nil
        }
    }

    func rememberFocus() {
        guard let draft = session.editor else {
            session.focusOnReturn = nil
            return
        }
        guard let window = draft.bodyView.window else { return }
        let leavesPalette = (window.firstResponder as? NSTextView)?.delegate is PaletteField
        session.focusOnReturn = leavesPalette ? focusBeforePalette : writingFocus
    }

    func returnFocus() {
        if let editor, session.takesFocus(.draft(editor.id)) {
            session.openingField = .draft(editor.id)
        } else if searchOpen {
            session.openingField = .search(session.searchRequest)
        }
    }
}

extension NSTextField {
    fileprivate func takeFocus(selecting selection: NSRange?) -> Bool {
        guard let window, window.makeFirstResponder(self) else { return false }
        if let selection, let text = currentEditor() {
            let length = text.string.utf16.count
            let start = min(selection.location, length)
            text.selectedRange = NSRange(location: start, length: min(selection.length, length - start))
        }
        return true
    }
}

extension NSWindow {
    fileprivate var focusOwner: NSResponder? {
        guard let text = firstResponder as? NSTextView, text.isFieldEditor else { return firstResponder }
        return text.delegate as? NSResponder
    }
}
