import Testing

@testable import MailCore

struct ReaderStyleTests {
    @Test func repeatedInlineStylesShareOneBudgetEntry() {
        var styles = ReaderHTMLStyles()
        let style = "color:red;" + String(repeating: " ", count: 990)
        for _ in 0..<256 {
            #expect(styles.inline(style) == "color:red")
        }
        #expect(styles.inline(style) == "color:red")
        #expect(styles.filter(String(repeating: " ", count: 256_000), scoped: true) == nil)
        #expect(styles.inline(style) == "color:red")
        #expect(styles.inline("color:blue") == nil)
    }

    @Test func inlineStylesRequireIdenticalBytesForReuse() {
        var styles = ReaderHTMLStyles()
        let ascii = "color:blacK;background:url(bad)"
        let kelvin = "color:blac\u{212A};background:url(bad)"
        #expect(ascii == kelvin)
        #expect(styles.inline(ascii) == "color:blacK")
        #expect(styles.inline(kelvin)?.isEmpty == true)
        #expect(styles.inline(ascii) == "color:blacK")
    }
}
