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
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityHint("Ask Delight for suggestions about this message")
        }
    }

    private func suggestions(_ suggestion: MailSuggestion) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("Delight suggests", systemImage: "sparkles")
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    choices(suggestion, stacked: false)
                    choices(suggestion, stacked: true)
                }
            }
            .padding(4)
        }
    }

    private func choices(_ suggestion: MailSuggestion, stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let category = suggestion.category {
                let label = CategoryLabel(name: category, appearance: appearance(category))
                choice(
                    "Categorize this conversation as \(category)", field: .category, stacked: stacked,
                    displayedTitle: Text("Categorize this conversation as \(label.text)")
                )
                if suggestion.removeFromFocus { Divider() }
            }
            if suggestion.removeFromFocus {
                choice("Remove this message from Focus", field: .focus, stacked: stacked)
            }
        }
    }

    private func choice(
        _ title: String, field: JevField, stacked: Bool, displayedTitle: Text? = nil
    ) -> some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            (displayedTitle ?? Text(verbatim: title))
                .accessibilityLabel(Text(verbatim: title))
                .fixedSize(horizontal: !stacked, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button("Approve") { actions.decide(field, approve: true) }
                    .accessibilityLabel("Approve. \(title)")
                Button("Dismiss") { actions.decide(field, approve: false) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss. \(title)")
            }
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}
