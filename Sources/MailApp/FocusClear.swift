import MailCore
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

struct EmptyList: View {
    let title: LocalizedStringKey
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Text(title)
            .font(theme.listSubjectFont)
            .foregroundStyle(theme.colors.inboxRow(.ordinary).detail)
            .multilineTextAlignment(.center)
            .padding(.horizontal, theme.rowInset)
            .allowsHitTesting(false)
    }
}

extension Workspace {
    var emptyListTitle: LocalizedStringKey? {
        guard !mailbox.isCollection, !showsConversation, inbox.threads.isEmpty else { return nil }
        if !session.mail.search.isEmpty { return "No matches" }
        return mailbox == .inbox ? FocusClear.title(in: space) : "No messages"
    }
}

struct FocusClear: View {
    let session: SpaceSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completions = 0

    static func title(in space: MailSpace) -> LocalizedStringKey { "Focus is clear in \(space.rawValue)" }

    var body: some View {
        EmptyReader(title: Self.title(in: session.mail.space), symbol: "checkmark.circle")
            .symbolEffect(.bounce.up.wholeSymbol, options: .nonRepeating, value: completions)
            .modifier(FloatingArrival(surface: .clear, when: session.move?.clearsFocus == true))
            .onChange(of: session.move?.id, initial: true) {
                if session.move?.clearsFocus == true && !reduceMotion { completions += 1 }
                session.finishClearing()
            }
    }
}
