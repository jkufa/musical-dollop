import Testing

@testable import MailApp

@MainActor
struct MotionTests {
    @Test func reduceMotionDisablesEveryTransitionInBothDensities() {
        for density in Density.allCases {
            let theme = MailTheme(density: density)
            let still = theme.motion(reduceMotion: true)
            #expect(still.feedback == nil)
            #expect(still.arrival == nil)
            #expect(still.disclosure == nil)
            let regular = theme.motion(reduceMotion: false)
            #expect(regular.feedback != nil)
            #expect(regular.arrival != nil)
            #expect(regular.disclosure != nil)
        }
    }
}
