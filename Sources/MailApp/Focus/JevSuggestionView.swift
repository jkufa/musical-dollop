import MailCore
import SwiftUI

struct JevIndicator: View {
    var style: ContrastStyle?
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Image(systemName: "sparkles")
            .font(.caption)
            .foregroundStyle(
                SystemStyle(native: .secondary, replacement: style ?? theme.colors.secondaryText.replacement)
            )
            .accessibilityLabel("Delight suggestion available")
            .help("Delight suggestion available")
    }
}

struct JevSuggestionView: View {
    let actions: JevMessageActions
    let appearance: (String) -> CategoryAppearance
    @State private var asking = false
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Group {
            switch actions.state {
            case .ready:
                EmptyView()
            case .requesting:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Asking Delight…")
                }
                .foregroundStyle(.secondary)
                .onAppear { asking = true }
                .onDisappear { asking = false }
            case .unchanged:
                status("Delight has no suggestions", button: "Ask Again")
                    .modifier(FloatingArrival(surface: .status, when: asking))
            case .failed(let problem):
                status(problem, button: "Try Again")
                    .modifier(FloatingArrival(surface: .status, when: asking))
            case .suggested(_, let suggestion):
                suggestions(suggestion)
                    .modifier(FloatingArrival(surface: .status, when: asking))
            }
        }
        .font(theme.metadataFont)
        .controlSize(.small)
        .padding(.bottom, 14)
    }

    private func status(_ text: String, button: String) -> some View {
        HStack {
            Text(verbatim: text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: actions.ask)
                .buttonStyle(.compactBorderless)
                .fixedSize()
                .accessibilityHint("Ask Delight for suggestions about this message")
        }
    }

    private func suggestions(_ suggestion: MailSuggestion) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Label("Delight suggests", systemImage: "sparkles")
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                choices(suggestion)
            }
            .padding(4)
        }
    }

    private func choices(_ suggestion: MailSuggestion) -> some View {
        ChoiceList {
            if let category = suggestion.category {
                let label = CategoryLabel(name: category, appearance: appearance(category))
                choice(
                    "Categorize this conversation as \(category)", field: .category,
                    displayedTitle: Text("Categorize this conversation as \(label.text)")
                )
                if suggestion.removeFromFocus { Divider() }
            }
            if suggestion.removeFromFocus {
                choice("Remove this message from Focus", field: .focus)
            }
        }
    }

    private func choice(_ title: String, field: JevField, displayedTitle: Text? = nil) -> some View {
        ChoiceRow {
            (displayedTitle ?? Text(verbatim: title))
                .accessibilityLabel(Text(verbatim: title))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button("Approve") { actions.decide(field, approve: true) }
                    .buttonStyle(.compact)
                    .accessibilityLabel("Approve. \(title)")
                Button("Dismiss") { actions.decide(field, approve: false) }
                    .buttonStyle(.compactBorderless)
                    .accessibilityLabel("Dismiss. \(title)")
            }
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}

private nonisolated struct ChoiceList: Layout {
    private static let spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let sizes = zip(subviews, offers(proposal.width, to: subviews)).map { $0.sizeThatFits($1) }
        let height = sizes.map(\.height).reduce(0, +) + Self.spacing * CGFloat(max(0, sizes.count - 1))
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        _ = zip(subviews, offers(bounds.width, to: subviews)).reduce(bounds.minY) { top, item in
            let (view, offer) = item
            view.place(at: CGPoint(x: bounds.minX, y: top), proposal: offer)
            return top + view.sizeThatFits(offer).height + Self.spacing
        }
    }

    private func offers(_ width: CGFloat?, to subviews: Subviews) -> [ProposedViewSize] {
        let oneLineWidths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let everyChoiceFits = width.map { width in oneLineWidths.allSatisfy { $0 <= width } } ?? true
        return oneLineWidths.enumerated().map { index, oneLine in
            let isDivider = !index.isMultiple(of: 2)
            let tooNarrowForOneLine = oneLine - 1
            let offer = everyChoiceFits || isDivider ? width : width.map { min($0, tooNarrowForOneLine) }
            return ProposedViewSize(width: offer, height: nil)
        }
    }
}

private nonisolated struct ChoiceRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let layout = arrangement(proposal.width, of: subviews)
        var cache = layout.makeCache(subviews: subviews)
        return layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let layout = arrangement(proposal.width, of: subviews)
        var cache = layout.makeCache(subviews: subviews)
        layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }

    private func arrangement(_ width: CGFloat?, of subviews: Subviews) -> AnyLayout {
        let oneLine = AnyLayout(HStackLayout(spacing: 24))
        var cache = oneLine.makeCache(subviews: subviews)
        let needed = oneLine.sizeThatFits(proposal: .unspecified, subviews: subviews, cache: &cache).width
        return (width ?? needed) < needed ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : oneLine
    }
}
