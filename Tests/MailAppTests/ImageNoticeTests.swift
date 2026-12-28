import Testing

@testable import MailApp
@testable import MailCore

struct ImageNoticeTests {
    private func summary(
        ready: Int = 0, waiting: Int = 0, unavailable: Int = 0, trackers: Int = 0, personal: Int = 0, omitted: Int = 0
    ) -> ImageSummary {
        var summary = ImageSummary()
        (summary.ready, summary.waiting, summary.unavailable) = (ready, waiting, unavailable)
        (summary.trackers, summary.personal, summary.omitted) = (trackers, personal, omitted)
        return summary
    }

    private func notice(
        _ summary: ImageSummary, _ progress: ImageReport.Progress = .finished, mode: ImageMode = .background,
        hasRelay: Bool = true, offersDirect: Bool = true, isOpen: Bool = true, failed: Bool = false,
        direct: ImageNotice.DirectLoad? = nil
    ) -> ImageNotice? {
        ImageNotice(
            summary, progress,
            in: ImageNotice.Context(
                mode: mode, hasRelay: hasRelay, offersDirect: offersDirect, isOpen: isOpen, failedToOpen: failed,
                direct: direct, relayNote: nil))
    }

    @Test func mailWithoutRemoteImagesHasNoShield() {
        #expect(notice(summary()) == nil)
        #expect(notice(summary(omitted: 1)) == nil)
    }

    @Test func privateLoadingNeverClaimsMoreThanHappened() {
        let missing = summary(unavailable: 2)
        #expect(notice(summary(ready: 2))?.outcome == .complete)
        #expect(notice(summary(ready: 1, unavailable: 1))?.outcome == .partial)
        #expect(notice(missing)?.outcome == .missing)
        #expect(notice(missing, .skipped)?.outcome == .skipped)
        #expect(notice(summary(ready: 1, unavailable: 1), .skipped)?.outcome == .partial)
        #expect(notice(summary(ready: 1, unavailable: 1), .retrying)?.outcome == .retrying)
        #expect(notice(summary(ready: 1, waiting: 1), .fetching)?.outcome == .fetching)
        #expect(notice(summary(ready: 1, unavailable: 1), .unscheduled)?.outcome == .unscheduled)
        #expect(notice(missing, .retrying)?.outcome == .retrying)
        #expect(notice(missing, .retrying)?.detail.hasPrefix("Requests for some images were never sent.") == true)
        #expect(notice(missing)?.detail.contains("won’t request them again") == true)
        #expect(notice(missing, .unscheduled)?.outcome == .unscheduled)
        #expect(notice(summary(waiting: 1), .fetching)?.outcome == .fetching)
        #expect(notice(missing, .finished, hasRelay: false)?.outcome == .noRelay)
        #expect(notice(missing, .unscheduled, isOpen: false)?.outcome == .opening)
        #expect(notice(missing, .unscheduled, isOpen: false, failed: true)?.outcome == .locked)
        #expect(notice(summary(trackers: 1, personal: 1))?.outcome == .heldBack)
        #expect(notice(summary(ready: 2, trackers: 1))?.outcome == .complete)
        #expect(notice(summary(ready: 2, personal: 1))?.outcome == .partial)
        #expect(notice(summary(ready: 2, omitted: 1))?.outcome == .partial)
    }

    @Test func otherModesReportTheirOwnLimits() {
        let mail = summary(unavailable: 1, trackers: 2, personal: 1)
        #expect(notice(mail, mode: .ask)?.outcome == .blocked)
        #expect(notice(mail, mode: .ask, offersDirect: false)?.outcome == .unavailable)
        #expect(notice(mail, mode: .ask)?.notes == ["2 known trackers are never requested."])
        #expect(notice(mail, mode: .ask, direct: .loaded)?.outcome == .direct)
        #expect(notice(mail, mode: .ask, direct: .requested)?.outcome == .requested)
        #expect(notice(summary(trackers: 2), mode: .ask)?.outcome == .heldBack)
        #expect(notice(mail, mode: .never)?.outcome == .off)
        #expect(
            notice(mail, mode: .never, direct: .requested)?.notes.last?.hasPrefix("You asked for these images") == true)
        #expect(notice(mail)?.notes.last == "1 image is held back because its address identifies you.")
    }
}
