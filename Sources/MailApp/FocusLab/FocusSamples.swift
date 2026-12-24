import Foundation
import MailCore

nonisolated enum FocusSample: String, Sendable {
    case interview = "Interview invitation"
    case digest = "Job digest"
    case change = "Flight change"
    case ticket = "Ticket receipt"
    case request = "Review request"
    case merged = "Merge notification"
    case issue = "Newsletter"
    case proof = "Print proof"
    case family = "Family plans"
    case question = "Short question"
    case reply = "Urgent reply"

    private struct Letter {
        let sender: String
        let mailbox: String
        let subject: String
        let body: String
        let category: String?
        let importance: Double?
    }

    private var letter: Letter {
        switch self {
        case .interview:
            Letter(
                sender: "Fieldwork Jobs", mailbox: "jobs", subject: "An interview with Atlas Studio",
                body: """
                    Hi Sam,

                    Atlas Studio would like to meet you about the product designer role. Can you join the team \
                    on Thursday at 10 AM?

                    Please confirm by noon tomorrow. If that time doesn’t work, send two others that do.

                    Mina
                    """,
                category: "Jobs", importance: 0.97)
        case .digest:
            Letter(
                sender: "Fieldwork Jobs", mailbox: "jobs", subject: "Your weekly design jobs",
                body: """
                    We found six new roles that match your search for product design in New York.

                    Product Designer · North Pier
                    Design Engineer · Orchard Press
                    Brand Designer · Civic Arts

                    We’ll send your next roundup on Monday.
                    """,
                category: "Jobs", importance: 0.04)
        case .change:
            Letter(
                sender: "Coast Air", mailbox: "flights", subject: "Your flight now leaves at 8 AM",
                body: """
                    Your nonstop flight to Seattle will depart two hours earlier than planned. Please confirm \
                    the new departure today or choose another flight at no charge.

                    New York to Seattle
                    Thursday, 8 AM – 11:15 AM
                    Terminal 4 · Seat 12A
                    """,
                category: "Travel", importance: 0.98)
        case .ticket:
            Letter(
                sender: "Coast Air", mailbox: "flights", subject: "Receipt for your flight to Seattle",
                body: "Your ticket is paid in full. Keep this receipt for your records.\n\nNew York to Seattle · $285",
                category: "Receipts", importance: 0.03)
        case .request:
            Letter(
                sender: "Forge", mailbox: "forge", subject: "Nora requested your review",
                body: """
                    Can you check the changes to keyboard navigation before we ship?

                    I moved the previous and next buttons back into the toolbar. The tab order should now \
                    follow the reading order.
                    """,
                category: "Projects", importance: 0.93)
        case .merged:
            Letter(
                sender: "Forge", mailbox: "forge", subject: "Merged the new search shortcuts",
                body: "All checks passed. The changes to search shortcuts are now on the main branch.",
                category: "Projects", importance: 0.02)
        case .issue:
            Letter(
                sender: "In Print", mailbox: "dispatch", subject: "The art of a good index",
                body: """
                    This week we’re visiting a small bindery in the Hudson Valley and taking a closer look \
                    at what makes an index useful.
                    """,
                category: "Reading", importance: 0.06)
        case .proof:
            Letter(
                sender: "Noor Ellis", mailbox: "noor", subject: "One last look at the proofs",
                body: """
                    The printer can hold our slot until 3 PM. Can you check the blue on the cover and let \
                    me know if we’re good to go?

                    I left both versions by the window so you can see them in daylight.
                    """,
                category: "Projects", importance: 0.91)
        case .family:
            Letter(
                sender: "Alex Chen", mailbox: "alex", subject: "Dinner at ours on Saturday?",
                body: "We’re making dumplings at six. Can you bring the big steamer and a couple of extra chairs?",
                category: "Family", importance: 0.88)
        case .question:
            Letter(
                sender: "Lou Park", mailbox: "lou", subject: "A quick question",
                body: "Could we switch to the other one?", category: nil, importance: nil)
        case .reply:
            Letter(
                sender: "Ren Hart", mailbox: "ren", subject: "Can you confirm today?",
                body: "I’m following up on the note below. Could you confirm by 4 PM? I’ll wait for your reply.",
                category: nil, importance: 0.96)
        }
    }

    static func seed(for space: MailSpace) -> [FocusMessage] {
        let samples: [FocusSample] =
            space == .work
            ? [.merged, .issue, .question, .ticket, .proof, .digest, .request, .change, .interview]
            : [.issue, .question, .digest, .ticket, .interview, .family, .change]
        return samples.enumerated().map { index, sample in
            let flight = sample == .change || sample == .ticket
            let time = Date.now.addingTimeInterval(Double(index - samples.count) * 540)
            return sample.message(thread: flight ? "seattle" : nil, time: time)
        }
    }

    static let outage: [FocusSample] = [.ticket, .digest, .change, .issue]

    func message(thread: String? = nil, subject: String? = nil, time: Date = .now) -> FocusMessage {
        let id = "\(Int(time.timeIntervalSince1970))-\(UUID().uuidString)"
        let content = letter
        return FocusMessage(
            id: id, threadID: thread ?? id, sender: content.sender, address: "\(content.mailbox)@example.com",
            subject: subject ?? content.subject, text: content.body, kind: rawValue)
    }

    static func timestamp(_ message: FocusMessage) -> String {
        guard let seconds = TimeInterval(message.id.prefix(while: \.isNumber)) else { return "" }
        let date = Date(timeIntervalSince1970: seconds)
        return Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .omitted)
    }

    nonisolated struct Sorter: FocusClassifier {
        var paused = false

        func classify(_ request: FocusRequest) async throws -> FocusPrediction {
            try await Task.sleep(for: .milliseconds(25))
            if paused { throw FocusFailure.offline }
            let message = request.message
            let letter = message.kind.flatMap(FocusSample.init(rawValue:))?.letter
            let example = request.examples.last { example in
                example.kind == message.kind && example.address.lowercased() == message.address.lowercased()
            }
            let category = example?.category ?? letter?.category
            return FocusPrediction(
                category: category.flatMap { request.categories.contains($0) ? $0 : nil },
                importance: example?.include.map { $0 ? 0.99 : 0.01 } ?? letter?.importance,
                appliedExample: example)
        }
    }
}
