import SwiftUI

struct EmptyReader: View {
    let title: LocalizedStringKey
    let symbol: String
    @Environment(\.mailTheme) private var theme

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title).font(theme.subjectFont)
            } icon: {
                Image(systemName: symbol).font(.title)
            }
        }
    }
}

struct FocusClear: View {
    let session: SpaceSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completions = 0

    var body: some View {
        EmptyReader(title: "Focus is clear in \(session.mail.space.rawValue)", symbol: "checkmark.circle")
            .symbolEffect(.bounce.up.wholeSymbol, options: .nonRepeating, value: completions)
            .modifier(FloatingArrival(surface: .clear, when: session.move?.clearsFocus == true))
            .onChange(of: session.move?.id, initial: true) {
                if session.move?.clearsFocus == true && !reduceMotion { completions += 1 }
                session.finishClearing()
            }
    }
}
