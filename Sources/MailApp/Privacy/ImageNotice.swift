import MailCore

nonisolated struct ImageNotice: Equatable, Sendable {
    enum DirectLoad: Sendable { case requested, loaded }

    struct Context: Sendable {
        let mode: ImageMode
        let hasRelay: Bool
        let offersDirect: Bool
        let isOpen: Bool
        let failedToOpen: Bool
        let direct: DirectLoad?
        let relayNote: String?
    }

    enum Outcome: Equatable, Sendable {
        case blocked, unavailable, requested, direct, off
        case opening, locked, noRelay
        case unscheduled, fetching, retrying, skipped, complete, partial, missing
        case heldBack
    }

    let outcome: Outcome
    let notes: [String]

    init?(_ summary: ImageSummary, _ progress: ImageReport.Progress, in context: Context) {
        guard !summary.isEmpty else { return nil }
        outcome = Self.outcome(summary, progress, in: context)
        notes = Self.notes(summary, outcome: outcome, in: context)
    }

    private static func outcome(
        _ summary: ImageSummary, _ progress: ImageReport.Progress, in context: Context
    ) -> Outcome {
        switch context.mode {
        case .never: .off
        case .ask where summary.unavailable + summary.personal == 0: .heldBack
        case .ask: asked[context.direct] ?? (context.offersDirect ? .blocked : .unavailable)
        case .background: background(summary, progress, in: context)
        }
    }

    private static let asked: [DirectLoad?: Outcome] = [.requested: .requested, .loaded: .direct]

    private static func background(
        _ summary: ImageSummary, _ progress: ImageReport.Progress, in context: Context
    ) -> Outcome {
        let missing = summary.waiting + summary.unavailable
        if summary.ready + missing == 0 { return .heldBack }
        guard context.isOpen else { return context.failedToOpen ? .locked : .opening }
        if missing == 0 { return summary.personal + summary.omitted == 0 ? .complete : .partial }
        guard context.hasRelay else { return .noRelay }
        let isOver = progress == .finished || progress == .skipped
        return isOver && summary.ready > 0 ? .partial : unfinished[progress] ?? .missing
    }

    private static let unfinished: [ImageReport.Progress: Outcome] = [
        .fetching: .fetching, .retrying: .retrying, .skipped: .skipped, .unscheduled: .unscheduled,
    ]

    private static func notes(_ summary: ImageSummary, outcome: Outcome, in context: Context) -> [String] {
        let personal = context.mode == .background ? summary.personal : 0
        let omitted = outcome == .off ? 0 : summary.omitted
        let asked = context.direct != nil && context.mode != .ask
        return [
            count(
                summary.trackers, "1 known tracker is never requested.",
                "\(summary.trackers) known trackers are never requested."),
            count(
                personal, "1 image is held back because its address identifies you.",
                "\(personal) images are held back because their addresses identify you."),
            count(omitted, "Delight can’t load 1 other image.", "Delight can’t load \(omitted) other images."),
            asked ? "You asked for these images directly earlier, so the sender may have seen your IP address." : nil,
            context.mode == .background ? context.relayNote : nil,
        ].compactMap(\.self)
    }

    private static func count(_ number: Int, _ one: String, _ many: String) -> String? {
        number == 0 ? nil : number == 1 ? one : many
    }

    var symbol: String {
        switch outcome {
        case .complete: "checkmark.shield"
        case .direct, .requested, .locked, .noRelay: "exclamationmark.shield"
        case .fetching, .retrying, .opening, .partial: "shield.lefthalf.filled"
        case .off, .heldBack: "lock.shield"
        case .blocked, .unavailable, .unscheduled, .skipped, .missing: "shield"
        }
    }

    var title: String {
        switch outcome {
        case .blocked, .unavailable: "Remote images are blocked"
        case .requested: "Images were requested directly"
        case .direct: "Images were loaded directly"
        case .off: "Remote images are off"
        case .opening: "Opening saved images"
        case .locked: "Saved images couldn’t open"
        case .noRelay: "Private loading isn’t available"
        case .unscheduled: "Images aren’t available yet"
        case .fetching: "Images are loading privately"
        case .retrying: "Some images will be tried again"
        case .skipped: "Images aren’t loaded privately"
        case .complete: "Images were loaded privately"
        case .partial: "Some images aren’t available"
        case .missing: "Images aren’t available"
        case .heldBack: "Images are held back"
        }
    }

    var detail: String {
        switch outcome {
        case .blocked: "They load only if you ask. That shows the sender your IP address and when you looked."
        case .unavailable: "This preview can’t load images directly from the sender."
        case .requested: "The sender’s servers may have seen your IP address and when you asked."
        case .direct: "The sender’s servers could see your IP address and when you loaded the images."
        case .off: "Delight doesn’t request remote images for this account."
        case .opening: "Opening a message never requests its images."
        case .locked: "Delight will try again after the next mail check. It won’t load them directly instead."
        case .noRelay: "This version of Delight has no relay, so nothing is requested. Only saved images appear."
        case .unscheduled: "Delight requests images after it checks for mail, not when you open a message."
        case .fetching:
            "They’ll appear here if they arrive. Opening this message doesn’t change when they’re requested."
        case .retrying:
            "Requests for some images were never sent. Delight will try those again after a later mail check."
        case .skipped:
            "Delight treats this message as older than private loading, so it doesn’t ask the relay for them."
        case .complete:
            "They came through the relay, not straight from the sender. Opening this message didn’t request them."
        case .partial: "The images shown were loaded privately. Delight won’t load the others directly instead."
        case .missing:
            "They couldn’t be fetched, or they’re no longer saved. Delight won’t request them again for this message."
        case .heldBack: "Delight doesn’t request the remote images it found in this message."
        }
    }
}
