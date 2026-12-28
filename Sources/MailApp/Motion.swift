import MailCore
import SwiftUI

struct FloatingArrival: ViewModifier {
    enum Surface: CaseIterable {
        case palette, scrim, toast, clear, status

        var start: (opacity: Double, offset: CGFloat) {
            switch self {
            case .palette: (0.6, -4)
            case .toast: (0.6, 4)
            case .clear: (0.2, 6)
            case .scrim: (0, 0)
            case .status: (0.5, 0)
            }
        }

        func animation(in motion: MailMotion) -> Animation? {
            switch self {
            case .palette, .scrim: motion.arrival
            case .toast, .status: motion.feedback
            case .clear: motion.completion
            }
        }
    }

    private let surface: Surface
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived: Bool

    init(surface: Surface, when moves: Bool = true) {
        self.surface = surface
        _arrived = State(initialValue: !moves)
    }

    func body(content: Content) -> some View {
        let animation = surface.animation(in: theme.motion(reduceMotion: reduceMotion))
        let atRest = arrived || animation == nil
        content
            .animation(animation) { view in
                view
                    .opacity(atRest ? 1 : surface.start.opacity)
                    .visualOffset(y: atRest ? 0 : surface.start.offset)
            }
            .onAppear { arrived = true }
    }
}

extension View {
    func visualOffset(y distance: CGFloat) -> some View {
        visualEffect { effect, _ in effect.offset(y: distance) }
    }
}

nonisolated struct FilingMove: Identifiable, Equatable {
    let id = UUID()
    let thread: Int
    var clearsFocus: Bool

    init?(_ thread: Int, from previous: AccountMail, to updated: AccountMail) {
        func lists(_ threads: [MailThread]) -> Bool { threads.indices.contains { threads[$0].id == thread } }
        guard previous.mailbox == updated.mailbox, previous.selectedCategory == updated.selectedCategory,
            previous.search == updated.search, lists(previous.inbox.threads) != lists(updated.inbox.threads)
        else { return nil }
        self.thread = thread
        clearsFocus = updated.mailbox == .inbox && updated.search.isEmpty && updated.inbox.threads.isEmpty
    }
}
