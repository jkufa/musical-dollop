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
    @State private var pending: Value?
    @State private var search = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: trigger, initial: true) { request() }
            .onChange(of: focus.wrappedValue) {
                if focus.wrappedValue != resting { pending = nil } else { reconcilePendingFocus() }
            }
            .onChange(of: workspace.palette) { reconcilePendingFocus() }
            .onChange(of: workspace.session.searchRequest) {
                if case .draft = trigger { cancel() }
            }
            .onChange(of: workspace.editor?.id) {
                if case .search = trigger, workspace.editor != nil { cancel() }
            }
            .background {
                if opens { FieldAnchor(request: trigger) { pending != nil && !workspace.palette } }
            }
    }

    private func cancel() {
        pending = nil
        focus.wrappedValue = resting
    }

    private func request() {
        guard opens, focus.wrappedValue != value else { return }
        pending = value
        search = workspace.session.searchRequest
        if !workspace.palette { focus.wrappedValue = value }
    }

    private func reconcilePendingFocus() {
        guard let pending else { return }
        if workspace.palette {
            focus.wrappedValue = resting
        } else if search == workspace.session.searchRequest {
            focus.wrappedValue = pending
        } else {
            self.pending = nil
        }
    }
}

struct FieldAnchor: NSViewRepresentable {
    let request: OpeningField
    let waiting: () -> Bool

    func makeNSView(context _: Context) -> Mark { Mark() }

    func updateNSView(_ mark: Mark, context _: Context) {
        mark.request = request
        mark.waiting = waiting
    }

    static func field(for request: OpeningField, in root: NSView, layout: Bool = true) -> (
        control: NSTextField, waiting: Bool
    )? {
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
        return (field, mark.waiting())
    }

    final class Mark: NSView {
        fileprivate var request: OpeningField? {
            didSet { if request != oldValue { claimFocusOnceInstalled() } }
        }
        fileprivate var waiting = { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            claimFocusOnceInstalled()
        }

        private func claimFocusOnceInstalled() {
            guard window != nil else { return }
            Task { [weak self] in self?.claimDroppedFocus() }
        }

        private func claimDroppedFocus() {
            guard waiting(), let request, let window, let root = window.contentView,
                let (field, stillWaiting) = FieldAnchor.field(for: request, in: root), stillWaiting,
                !(window.firstResponder is NSTextView), !(window.firstResponder is ConversationTable)
            else { return }
            window.makeFirstResponder(field)
        }
    }
}
