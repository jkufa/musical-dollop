import SwiftUI

struct FocusClear: View {
    let session: SpaceSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mailTheme) private var theme
    @State private var completions = 0

    var body: some View {
        ContentUnavailableView {
            Label {
                Text("Focus is clear in \(session.mail.space.rawValue)").font(theme.subjectFont)
            } icon: {
                Image(systemName: "checkmark.circle").font(.title)
            }
        }
        .symbolEffect(.bounce.up.wholeSymbol, options: .nonRepeating, value: completions)
        .modifier(FloatingArrival(surface: .clear, when: session.move?.clearsFocus == true))
        .onChange(of: session.move?.id, initial: true) {
            if session.move?.clearsFocus == true && !reduceMotion { completions += 1 }
            session.finishClearing()
        }
    }
}
