import SwiftUI

struct ProblemLabel: View {
    let message: String
    @Environment(\.mailTheme) private var theme

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.colors.problemSymbol)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .accessibilityLabel(Text(verbatim: "Error: \(message)"))
        }
    }
}
