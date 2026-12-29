import SwiftUI

struct DraftSurface: View {
    let workspace: Workspace
    let extraSubjectHeight: CGFloat
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: DraftPresentation
    @State private var expandedSize = CGSize.zero
    @State private var foldedHeight: CGFloat = 0

    init(workspace: Workspace, extraSubjectHeight: CGFloat = 0) {
        self.workspace = workspace
        self.extraSubjectHeight = extraSubjectHeight
        _shown = State(initialValue: DraftPresentation(workspace))
    }

    var body: some View {
        let target = DraftPresentation(workspace)
        let editing = workspace.editor != nil
        let motion = theme.motion(reduceMotion: reduceMotion).disclosure
        let moves = motion != nil && target.isSameReplyCard(as: shown)
        Group {
            if let editor = workspace.editor {
                Composer(workspace: workspace, editor: editor)
                    .compositingGroup()
                    .onGeometryChange(for: CGSize.self, of: \.size) { expandedSize = $0 }
                    .id(ObjectIdentifier(editor))
            } else if let folded = workspace.surfacedDraft {
                FoldedDraft(workspace: workspace, editor: folded)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { foldedHeight = $0 }
                    .id(folded.id)
            }
        }
        .padding(.horizontal, theme.rowInset)
        .modifier(
            DraftCard(
                extent: moves ? shown.extent : target.extent, inset: theme.rowInset,
                editing: editing, workspace: workspace, expandedSize: expandedSize, foldedHeight: foldedHeight,
                conversation: workspace.showsConversation ? DraftLayout.visibleConversation + extraSubjectHeight : 0
            )
        )
        .id(workspace.composingNew)
        .onChange(of: target) { _, target in
            withAnimation(moves ? motion : nil) { shown = target }
        }
    }
}

extension Workspace {
    fileprivate var surfacedDraft: DraftEditor? { editor ?? (mailbox.isCollection ? nil : folded) }
}

private struct DraftPresentation: Equatable {
    private let draft: DraftEditor.ID?
    private let isReply: Bool
    let extent: DraftExtent

    init(_ workspace: Workspace) {
        let surfaced = workspace.surfacedDraft
        draft = surfaced?.id
        isReply = surfaced?.threadID != nil
        extent = DraftExtent(
            expanded: workspace.editor == nil ? 0 : 1, folded: workspace.editor == nil && surfaced != nil ? 1 : 0)
    }

    func isSameReplyCard(as previous: Self) -> Bool {
        isReply && (previous.draft == nil || previous.draft == draft)
    }
}

private nonisolated struct DraftExtent: Equatable {
    var expanded: CGFloat
    var folded: CGFloat

    var expansion: CGFloat {
        let total = expanded + folded
        return total > 0 ? min(max(expanded / total, 0), 1) : 1
    }

    func height(expandedHeight: CGFloat, foldedHeight: CGFloat) -> CGFloat {
        max(0, expanded) * expandedHeight + max(0, folded) * foldedHeight
    }
}

private struct DraftCard: ViewModifier, Animatable {
    var extent: DraftExtent
    let inset: CGFloat
    let editing: Bool
    let workspace: Workspace
    let expandedSize: CGSize
    let foldedHeight: CGFloat
    let conversation: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(extent.expanded, extent.folded) }
        set { (extent.expanded, extent.folded) = (newValue.first, newValue.second) }
    }

    func body(content: Content) -> some View {
        let expansion = extent.expansion
        let card = DraftOutline(inset: inset, radius: 10 + 2 * expansion)
        let previewOpacity = max(0, 1 - Double(expansion) / 0.2)
        let editorOpacity = min(1, max(0, (Double(expansion) - 0.16) / 0.2))
        DraftLayout(
            extent: extent, editing: editing, otherHeight: editing ? foldedHeight : expandedSize.height,
            conversation: conversation
        ) {
            content.opacity(editing ? editorOpacity : 1)
        }
        .overlay(alignment: .bottom) {
            if let draft = workspace.surfacedDraft {
                Group {
                    if editing, previewOpacity > 0 {
                        DraftStrip(editor: draft)
                            .padding(.horizontal, inset)
                            .opacity(previewOpacity)
                    } else if !editing, previewOpacity < 1 {
                        ClosingReply(workspace: workspace, editor: draft, size: expandedSize)
                            .opacity(editorOpacity)
                            .background(.background.opacity(1 - previewOpacity))
                    }
                }
                .padding(.bottom, DraftLayout.gap)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .clipShape(card)
        .contentShape(card)
        .background {
            card.fill(.quaternary).opacity(pow(Double(1 - expansion), 3))
        }
        .overlay { card.strokeBorder(.separator).opacity(expansion).allowsHitTesting(false) }
        .transaction { $0.animation = nil }
    }
}

private nonisolated struct DraftOutline: InsettableShape {
    let inset: CGFloat
    let radius: CGFloat
    var border: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let card = rect.insetBy(dx: inset, dy: DraftLayout.gap)
        guard !card.isNull, card.height > 0 else { return Path() }
        return RoundedRectangle(cornerRadius: radius).inset(by: border).path(in: card)
    }

    func inset(by amount: CGFloat) -> Self { Self(inset: inset, radius: radius, border: border + amount) }
}

private nonisolated struct DraftLayout: Layout {
    static let gap: CGFloat = 12
    static let visibleConversation: CGFloat = 222
    let extent: DraftExtent
    let editing: Bool
    let otherHeight: CGFloat
    let conversation: CGFloat

    private func contentProposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(
            width: proposal.width, height: proposal.height.map { max(0, $0 - 2 * Self.gap - conversation) })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let measured = view.sizeThatFits(contentProposal(proposal))
        let height = extent.height(
            expandedHeight: (editing ? measured.height : otherHeight) + 2 * Self.gap,
            foldedHeight: (editing ? otherHeight : measured.height) + 2 * Self.gap)
        return CGSize(width: measured.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard let view = subviews.first else { return }
        view.place(
            at: CGPoint(x: bounds.midX, y: bounds.maxY - Self.gap),
            anchor: .bottom,
            proposal: ProposedViewSize(width: bounds.width, height: contentProposal(proposal).height))
    }
}

private struct ClosingReply: View {
    private let workspace: Workspace
    private let editor: DraftEditor
    private let size: CGSize
    @State private var capture: Capture

    init(workspace: Workspace, editor: DraftEditor, size: CGSize) {
        self.workspace = workspace
        self.editor = editor
        self.size = size
        _capture = State(initialValue: Capture(editor: editor, size: size))
    }

    var body: some View {
        if let image = capture.image {
            image.fixedSize().frame(maxWidth: .infinity)
        } else {
            Color.clear.overlay(alignment: .top) {
                WrittenReply(workspace: workspace, editor: editor)
                    .frame(height: size.height > 0 ? size.height : nil, alignment: .top)
                    .padding(.top, DraftLayout.gap)
            }
        }
    }

    private final class Capture {
        private let editor: DraftEditor
        private let size: CGSize
        lazy var image = snapshot(editor, size: size)

        init(editor: DraftEditor, size: CGSize) {
            self.editor = editor
            self.size = size
        }
    }

    private static func snapshot(_ editor: DraftEditor, size: CGSize) -> Image? {
        guard let scroll = editor.bodyView.enclosingScrollView, scroll.window != nil, size.width > 0, size.height > 0
        else { return nil }
        let ancestors = sequence(first: scroll as NSView, next: \.superview)
        guard let card = ancestors.first(where: { $0.bounds.width == size.width && $0.bounds.maxY == size.height }),
            let layer = card.layer, let window = card.window
        else { return nil }
        let scale = window.backingScaleFactor
        guard
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        guard let bitmap = context.makeImage() else { return nil }
        return Image(decorative: bitmap, scale: scale)
    }
}
