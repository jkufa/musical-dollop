import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct CommandGuideTests {
    @Test func guideFitsSmallestInboxWindow() {
        _ = NSApplication.shared
        let size = NSHostingView(rootView: CommandGuide()).fittingSize
        #expect(size.width <= 910)
        #expect(size.height <= 550)
    }
}
