import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
struct InboxGalleryTests {
    @Test func changingDesignKeepsTheSameOpenReply() {
        var inbox = GalleryInbox()
        inbox.select(.doors)
        inbox.starred[includes: .doors] = true
        inbox.replying = true
        inbox.draft = "See you at six."
        for design in InboxDesign.allCases {
            inbox.design = design
            #expect(inbox.selected == .doors)
            #expect(inbox.starred.contains(.doors))
            #expect(inbox.replying)
            #expect(inbox.draft == "See you at six.")
        }
    }

    @Test func navigationWrapsAndKeepsEachDraftWithItsMessage() {
        var inbox = GalleryInbox()
        inbox.replying = true
        inbox.draft = "Sending the mix tomorrow."
        inbox.step(-1)
        #expect(inbox.selected == .friday)
        #expect(!inbox.replying)
        #expect(inbox.draft.isEmpty)
        inbox.draft = "I’ll bring my keyboard."
        inbox.design = .prism
        inbox.step(1)
        #expect(inbox.selected == .radio)
        #expect(inbox.draft == "Sending the mix tomorrow.")
        inbox.draft = ""
        #expect(inbox.drafts == [.friday: "I’ll bring my keyboard."])
    }

    @Test func galleryFitsTheSmallestLabWindow() {
        _ = NSApplication.shared
        for design in InboxDesign.allCases {
            let inbox = GalleryInbox(design: design, selected: .friday, replying: true)
            let gallery = InboxGallery(inbox: .constant(inbox)) { Issue.record("Unexpected dismissal") }
            let host = NSHostingController(rootView: gallery)
            let minimum = host.sizeThatFits(in: .zero)
            #expect(minimum.width <= 978)
            #expect(minimum.height <= 620)
        }
    }
}
