import Foundation
import Testing

@testable import MailCore

struct LinkCleanerTests {
    @Test(arguments: [
        ("https://news.example/a?utm_source=mail&id=7&fbclid=x", "https://news.example/a?id=7"),
        ("https://news.example/a?utm_source=mail#part", "https://news.example/a#part"),
        ("https://news.example/a?q=a%2Bb+c&UTM_Medium=email&q=2", "https://news.example/a?q=a%2Bb+c&q=2"),
        ("https://news.example/a?mc%5Feid=1&empty=&flag", "https://news.example/a?empty=&flag"),
        ("https://news.example/a?mkt_tok=eyJpIjoi&id=7", "https://news.example/a?id=7"),
        ("https://news.example/a?utm_campaign=invite&ml_subscriber_hash=9&id=7", "https://news.example/a?id=7"),
    ])
    func removesKnownCampaignFields(_ original: String, _ cleaned: String) throws {
        #expect(LinkCleaner.clean(try #require(URL(string: original))).absoluteString == cleaned)
    }

    @Test(arguments: [
        "https://files.example/a.pdf?X-Amz-Signature=abc&utm_source=mail",
        "https://files.example/a.pdf?utm_source=mail&Expires=9&Signature=abc&Key-Pair-Id=K",
        "https://app.example/open?token=abc&utm_campaign=x",
        "https://app.example/open?next=eyJhbGciOi&utm_campaign=x&t=eyJhbGciOi",
        "https://list.example/unsubscribe?mc_eid=42&utm_source=mail",
        "https://app.example/password/reset?utm_source=mail&u=1",
        "https://click.example/ls/click?upn=u001.opaque",
        "https://app.example/list?action=unsubscribe&mc_eid=123&utm_source=mail",
        "https://app.example/list?do=opt%2Dout&utm_source=mail", "https://app.example/?utm_source=mail#/unsubscribe",
        "https://unsubscribe.example/?mc_eid=abc", "https://login.example/start?utm_source=mail&id=4",
        "https://api.example/a?oauth_signature=x&utm_source=mail", "https://api.example/a?url_sig=x&utm_source=mail",
        "https://api.example/a?accessToken=x&utm_source=mail",
        "https://list.example/unsub?mc_eid=abc&utm_source=letter",
        "https://app.example/a?utm_signature=x&utm_source=mail", "https://app.example/a?utm_token=x",
        "https://app.example/a?utm_expires=9&id=1", "https://app.example/a?utm_content=eyJhbGciOi&id=1",
        "https://app.example/log-in?mc_eid=abc", "https://app.example/?go=sign_in&mc_eid=a",
        "https://app.example/100%25?do=unsub%73cribe&mc_eid=abc", "https://app.example/?expires_at=123&utm_source=abc",
        "https://news.example/ls/click?upn=abc&utm_source=letter&mc_eid=id", "https://links.example/a?utm_source=mail",
        "https://news.example/out?to=https%3A%2F%2Fshop.example&utm_source=mail",
        "https://news.example/a?id=7", "https://news.example/a", "mailto:team@example.org?subject=utm_source",
    ])
    func leavesFunctionalSignedAndUnknownLinksAlone(_ original: String) throws {
        #expect(LinkCleaner.clean(try #require(URL(string: original))).absoluteString == original)
    }
}
