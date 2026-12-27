import SwiftUI

struct DraftSurface: View {
    let workspace: Workspace
    @Environment(\.mailTheme) private var theme
    @State private var present = false
    @State private var lastShown: DraftEditor.ID?

    var body: some View {
        let editor = workspace.editor
        let folded = workspace.mailbox.isCollection ? nil : workspace.folded
        let draft = editor ?? folded
        VStack(spacing: 0) {
            if let editor {
                Composer(workspace: workspace, editor: editor)
                    .modifier(DraftCard(folded: false, arrives: present))
                    .id(editor.id)
            } else if let folded {
                FoldedDraft(workspace: workspace, editor: folded)
                    .modifier(DraftCard(folded: true, arrives: lastShown == folded.id))
                    .id(folded.id)
            }
        }
        .padding(.horizontal, theme.rowInset)
        .padding(.vertical, draft == nil ? 0 : 12)
        .frame(maxWidth: .infinity)
        .onAppear { present = true }
        .onChange(of: draft?.id, initial: true) { _, shown in lastShown = shown }
    }
}

private struct DraftCard: ViewModifier {
    private static let settlingDistance: CGFloat = 10
    private static let startingOpacity = 0.35

    private let folded: Bool
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived: Bool

    init(folded: Bool, arrives: Bool) {
        self.folded = folded
        _arrived = State(initialValue: !arrives)
    }

    func body(content: Content) -> some View {
        let motion = theme.motion(reduceMotion: reduceMotion)
        let atRest = arrived || motion.disclosure == nil
        content
            .animation(motion.arrival) { $0.opacity(atRest ? 1 : Self.startingOpacity) }
            .background {
                surface
                    .opacity(atRest ? 1 : Self.startingOpacity)
                    .padding(.top, atRest ? 0 : folded ? -Self.settlingDistance : Self.settlingDistance)
                    .animation(motion.disclosure, value: arrived)
            }
            .onAppear { arrived = true }
    }

    @ViewBuilder private var surface: some View {
        if folded {
            RoundedRectangle(cornerRadius: 10).fill(.quaternary)
        } else {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.separator)
        }
    }
}
