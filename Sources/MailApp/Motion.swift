import SwiftUI

struct FloatingArrival: ViewModifier {
    enum Surface { case palette, toast }

    let surface: Surface
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    func body(content: Content) -> some View {
        let motion = theme.motion(reduceMotion: reduceMotion)
        let animation = surface == .palette ? motion.arrival : motion.feedback
        let atRest = arrived || animation == nil
        content
            .animation(animation) { view in
                view
                    .opacity(atRest ? 1 : 0.6)
                    .offset(y: atRest ? 0 : (surface == .palette ? -4 : 4))
            }
            .onAppear { arrived = true }
    }
}
