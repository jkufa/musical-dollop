import SwiftUI

struct FocusClear: View {
    let session: SpaceSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completions = 0

    var body: some View {
        ContentUnavailableView(
            "Focus is clear in \(session.mail.space.rawValue)", systemImage: "checkmark.circle"
        )
        .symbolEffect(.bounce.up.wholeSymbol, options: .nonRepeating, value: completions)
        .modifier(FloatingArrival(surface: .clear, when: session.move?.clearsFocus == true))
        .onChange(of: session.move?.id, initial: true) {
            if session.move?.clearsFocus == true && !reduceMotion { completions += 1 }
            session.finishClearing()
        }
    }
}
