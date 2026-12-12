public enum SampleMail {
    public static func inbox(count: Int) -> [MailThread] {
        guard count > 0 else { return [] }
        var threads = Array(conversations.prefix(count))
        threads.reserveCapacity(count)
        while threads.count < count {
            threads.append(generatedThread(offset: threads.count - conversations.count))
        }
        return threads
    }

    public static func work(count: Int = 12) -> [MailThread] {
        guard count > 0 else { return [] }
        let first = MailThread(
            id: 1, subject: "Friday’s studio walkthrough",
            preview: "Could you bring the new proofs? We’ll start in the gallery at ten.",
            unread: false,
            earlier: [
                MailMessage(
                    id: 7, sender: "Ari Bell", address: "ari@example.com", timestamp: "Monday",
                    body: .plain("The gallery is ours on Friday. Can you join Sam and me for a walkthrough?")),
                MailMessage(
                    id: 8, sender: "You", address: "studio@example.com", timestamp: "Monday",
                    body: .plain("Yes. I’ll bring two paper samples for the window wall.")),
                MailMessage(
                    id: 9, sender: "Sam Rivera", address: "sam@example.com", timestamp: "Tuesday",
                    body: .plain("Let’s try the warmer white next to the oak frames. The gallery lights are cool.")),
                MailMessage(
                    id: 10, sender: "You", address: "studio@example.com", timestamp: "Yesterday",
                    body: .plain("I’ve ordered the warmer stock and a neutral sheet for comparison.")),
                MailMessage(
                    id: 11, sender: "Ari Bell", address: "ari@example.com", timestamp: "8:06 AM",
                    body: .plain("Will the proofs be ready for Friday? I’d like to see them in daylight.")),
                MailMessage(
                    id: 12, sender: "You", address: "studio@example.com", timestamp: "9:15 AM",
                    body: .plain("They’ll be ready this afternoon. Where should we meet?")),
            ],
            latest: MailMessage(
                id: 13, sender: "Ari Bell", address: "ari@example.com", timestamp: "10:42 AM",
                body: .plain(
                    """
                    Could you bring the new proofs? We’ll start in the gallery at ten.

                    I’ve copied Sam so we can review the labels together.

                    Ari
                    """
                ),
                copies: ["sam@example.com"], deliveredTo: "proofs@example.com")
        )
        return [first] + inbox(count: count).dropFirst()
    }

    private static let conversations = [
        note(
            1, ("Mira Chen", "mira"), "10:42 AM",
            "Dinner on Saturday?",
            """
            Six works for me. Let’s meet at the little table by the kitchen. I’ve asked them to save it for us.

            Bring the photos from Lisbon if you remember. I’d love to see how the film turned out.

            Mira
            """,
            earlier: [
                MailMessage(
                    id: 11, sender: "Mira Chen", address: "mira@example.com", timestamp: "8:06 AM",
                    body: .plain("The pasta place on Grove has a table on Saturday. Are you free for an early dinner?")
                ),
                MailMessage(
                    id: 12, sender: "You", address: "me@example.com", timestamp: "9:15 AM",
                    body: .plain("Yes! Would six work? I can walk over from the studio.")
                ),
            ]
        ),
        MailThread(
            id: 2, subject: "Field Notes Nº 38 — A city before sunrise",
            preview: "A walk along the river, a baker’s first batch and three stops worth getting up early for.",
            unread: true,
            latest: MailMessage(
                id: 20, sender: "Field Notes", address: "letters@example.com", timestamp: "10:18 AM",
                body: .html(newsletter)
            )
        ),
        note(
            3, ("Elena Rossi · Northside Community Printmaking Workshop", "workshop"), "9:54 AM",
            "A change to the entrance for this weekend’s open studio and a note about collecting prints",
            """
            Please come through the courtyard on Mercer Street this weekend. The front door will be closed while we \
            reinstall the glass.

            Your prints are dry and ready for pickup. Ask for the flat file marked “Thursday” at the desk, and bring a \
            folder that can hold an 11 × 17 inch sheet.

            See you soon,
            Elena
            """,
            unread: true
        ),
        note(
            4, ("Noah Patel", "noah"), "9:32 AM",
            "Made it!",
            "Just landed. I’ll call you once I’m on the train."
        ),
        note(
            5, ("Harbor Books", "orders"), "8:44 AM",
            "Your order is ready for pickup",
            """
            We’ve set aside both books at the front counter. Please show this email when you stop by.

            Order HB-8241
            The Garden at Night · $22.00
            On Foot in Kyoto · $18.00

            Paid online · $40.00

            We’re open from 10 AM to 7 PM every day except Monday.
            """
        ),
        note(
            6, ("Sam Rivera", "sam"), "Yesterday",
            "First pass at the exhibition labels",
            """
            I’ll trim the captions to forty words and bring a set on cream stock. Could you check the spelling of \
            the artists’ names before Friday?

            I’m especially unsure about the credit for the photograph on the west wall.
            """,
            unread: true,
            earlier: [
                MailMessage(
                    id: 61, sender: "You", address: "studio@example.com", timestamp: "Dec 10",
                    body: .plain("Can we try the shorter captions on the wall first? I’ll cut the mats to size.")
                )
            ]
        ),
        note(
            7, ("Juniper Cinema", "tickets"), "Yesterday",
            "Two tickets for the 7:30 show",
            """
            Your seats are in row F, seats 5 and 6. Doors open at 7 PM.

            Screen 2
            Friday, December 18
            Reservation JC-729

            The director will stay for a short conversation after the screening.
            """
        ),
        note(
            8, ("Zoë Martín", "zoe"), "Yesterday",
            "Café de la Plaza ☕",
            "Encontré la receta de la tarta de almendras. Te llevo una copia el domingo. ¡Y una porción también!"
        ),
        note(
            9, ("West Street Library", "holds"), "Dec 10",
            "A hold is waiting for you",
            "Your copy of The Sound of Snow is on the first floor. We’ll keep it on the shelf until December 16.",
            unread: true
        ),
        note(
            10, ("Avery Kim", "avery"), "Dec 10",
            "Rehearsal moved upstairs",
            "The piano downstairs is being tuned. Same time, room 306. There’s an elevator past the box office."
        ),
        note(
            11, ("Wren & Finch", "repairs"), "Dec 10",
            "Repair estimate for your camera",
            """
            The light seals need replacing, but the shutter is still accurate. We can do the work for $65 and have it \
            ready by Thursday.

            Would you like us to go ahead?

            Jo
            Wren & Finch Camera Repair
            """
        ),
        note(
            12, ("Theo Hall", "theo"), "Dec 10",
            "Your blue scarf",
            "Found it tucked into the back of the couch. I’ll leave it with the doorman on my way out."
        ),
    ]

    private static func note(
        _ id: Int, _ sender: (name: String, mailbox: String), _ timestamp: String, _ subject: String, _ text: String,
        unread: Bool = false, earlier: [MailMessage] = []
    ) -> MailThread {
        let preview = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return MailThread(
            id: id, subject: subject, preview: preview, unread: unread, earlier: earlier,
            latest: MailMessage(
                id: id * 10 + earlier.count + 1, sender: sender.name, address: "\(sender.mailbox)@example.com",
                timestamp: timestamp, body: .plain(text)
            )
        )
    }

    private static let archive = [
        (
            "The Listening Room", "radio", "Session",
            "A live recording from the back room with a trio of local musicians."
        ),
        ("Brooklyn Co-op", "groceries", "Delivery", "Your weekly box is packed. Check the label for storage tips."),
        ("Sora Lee", "sora", "Photo roll", "The scans are ready. There’s a lovely frame near the end of this set."),
        ("Northline Rail", "rail", "Trip receipt", "Thanks for riding with us. Your fare has been paid in full."),
        ("Portside Running Club", "routes", "Route", "Meet at the ferry steps for a loop around the harbor."),
        ("Paper & Type", "type", "Proof", "Please take a look at the revisions before we send this to press."),
        ("Thursday Kitchen", "kitchen", "Recipe", "A quick supper that makes the most of what’s in the pantry."),
        ("Open Studio", "studio", "Booking", "Your desk is reserved. Collect the key at reception when you arrive."),
        ("East Pier Gardens", "garden", "Volunteer shift", "Thanks for signing up. We’ll have gloves at the gate."),
    ]

    private static func generatedThread(offset: Int) -> MailThread {
        let (sender, mailbox, title, text) = archive[offset % archive.count]
        let number = offset / archive.count + 1
        let id = conversations.count + offset + 1
        let date = archiveDates[(offset / 32) % archiveDates.count]
        let subject = "\(title) #\(number)"
        return MailThread(
            id: id, subject: subject, preview: text, unread: id.isMultiple(of: 7),
            latest: MailMessage(
                id: id * 10, sender: sender, address: "\(mailbox)@example.com", timestamp: date,
                body: .plain("\(text)\n\n\(subject) · \(date)")
            )
        )
    }

    private static let archiveDates = [
        "Dec", "Nov", "Oct", "Sep", "Aug", "Jul", "Jun", "May", "Apr", "Mar", "Feb", "Jan",
    ].flatMap { month in
        let days = month == "Dec" ? 9 : 28
        return (1...days).reversed().map { day in "\(month) \(day)" }
    }
}
