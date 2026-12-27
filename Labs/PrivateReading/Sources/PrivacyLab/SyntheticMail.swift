import Foundation
import MailCore

nonisolated struct SyntheticMail: Codable, Equatable, Identifiable, Sendable {
    static let newsletterImages = "images.fieldnotes.example"
    static let receiptImages = "images.postbox.example"
    static let unapprovedImages = "images.elsewhere.example"

    let id: String
    let raw: Data

    func message(for account: String) -> MailMessage? {
        WireMail.threads([RemoteMessage(id: id, raw: raw, unread: true)], account: account).first?.messages.last
    }

    static func markup(of message: MailMessage) -> String? {
        if case .html(let markup) = message.body { markup } else { nil }
    }

    static func newsletter(for account: String, token: String) -> SyntheticMail {
        let images = "https://\(newsletterImages)"
        let site = "https://fieldnotes.example"
        let signature = "Expires=1800000000&amp;Signature=\(token)"
        return compose(
            id: "newsletter-\(token)", from: "Field Notes <letters@fieldnotes.example>", recipient: account,
            subject: "Three walks before the light goes",
            html: """
                <img src="cid:mark" alt="Field Notes" width="40" height="40">
                <p>Start on the ridge an hour before sunset. Bring a layer you don’t mind sitting on.</p>
                <img src="\(images)/photo/ridge.png" alt="The ridge at dusk" width="640">
                <p>The harbor path is flat and quiet. It works in ordinary shoes.</p>
                <img src="\(images)/photo/harbor.png" alt="The harbor path" width="640">
                <p>One picture below has a web address made just for this copy of the message.</p>
                <img src="\(images)/photo/meadow.png?c=\(token)" alt="A meadow" width="640">
                <p><a href="\(site)/walks?id=3&amp;utm_source=letter&amp;mc_eid=\(token)">Read all three</a> ·
                <a href="\(site)/map.pdf?\(signature)&amp;utm_source=letter">Signed map</a> ·
                <a href="\(site)/unsubscribe?u=\(token)&amp;utm_source=letter">Unsubscribe</a></p>
                <img src="\(images)/pixel?open=\(token)" width="1" height="1" alt="">
                <img src="\(images)/wf/open?upn=\(token)" alt="">
                """)
    }

    static func receipt(for account: String, token: String) -> SyntheticMail {
        let address = account.replacing("@", with: "%40")
        return compose(
            id: "receipt-\(token)", from: "Postbox <orders@postbox.example>", recipient: account,
            subject: "Your parcel is on its way",
            html: """
                <img src="cid:mark" alt="Postbox" width="40" height="40">
                <p>It should arrive on Thursday. Nobody needs to sign for it.</p>
                <img src="https://\(receiptImages)/photo/van.png" alt="Delivery route" width="640">
                <img src="https://\(receiptImages)/photo/greeting.png?email=\(address)" alt="A greeting" width="640">
                """)
    }

    static func unapproved(for account: String, token: String) -> SyntheticMail {
        compose(
            id: "unapproved-\(token)", from: "Elsewhere <hello@elsewhere.example>", recipient: account,
            subject: "A picture from an unapproved host",
            html: """
                <p>The local gateway only knows two synthetic image hosts.</p>
                <img src="https://\(unapprovedImages)/photo/outside.png" alt="Outside the list" width="640">
                """)
    }

    private static func compose(id: String, from: String, recipient: String, subject: String, html: String)
        -> SyntheticMail
    {
        let raw = """
            From: \(from)
            To: \(recipient)
            Subject: \(subject)
            Message-ID: <\(id)@synthetic.example>
            Date: Thu, 24 Dec 2026 15:00:00 +0000
            MIME-Version: 1.0
            Content-Type: multipart/related; boundary=parts

            --parts
            Content-Type: text/html; charset=utf-8

            \(html)
            --parts
            Content-Type: image/png
            Content-ID: <mark>
            Content-Transfer-Encoding: base64

            \(mark)
            --parts--
            """
        return SyntheticMail(id: id, raw: Data(raw.utf8))
    }

    private static let mark = [
        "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",
        "SUVORK5CYII=",
    ].joined()
}
