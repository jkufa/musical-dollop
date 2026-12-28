import Foundation
import Testing

@testable import MailApp

struct CategoryAppearanceTests {
    @Test func suggestionsMatchCategoryNamesRegardlessOfCaseAndSurroundingSpaces() {
        let defaults: [String: CategoryAppearance] = [
            "Shopping": .init(emoji: "🛍️", color: .orange),
            "Jobs": .init(emoji: "💼", color: .indigo),
            "Travel": .init(emoji: "✈️", color: .blue),
            "Finance": .init(emoji: "💰", color: .green),
            "Projects": .init(emoji: "📁", color: .teal),
            "Reading": .init(emoji: "📚", color: .purple),
            "Family": .init(emoji: "🏡", color: .pink),
        ]
        for (name, expected) in defaults {
            #expect(CategoryAppearance.suggested(for: name) == expected)
            #expect(CategoryAppearance.suggested(for: " \(name.uppercased())\n") == expected)
        }
        let fallback = CategoryAppearance(emoji: "🏷️", color: .gray)
        #expect(CategoryAppearance.suggested(for: "Travel plans") == fallback)
        #expect(CategoryAppearance.suggested(for: "") == fallback)
        #expect(Set(CategoryAppearance.emojiChoices) == Set(defaults.values.map(\.emoji) + [fallback.emoji]))
    }

    @Test(arguments: CategoryAppearance.emojiChoices + ["👩🏽‍💻", "👨‍👩‍👧‍👦", "🇯🇵", "❤️", "1️⃣", "#️⃣", "🦋"])
    func acceptsOneEmojiWithoutSplittingSequences(_ emoji: String) {
        #expect(CategoryAppearance.customEmoji(" \(emoji)\n") == emoji)
    }

    @Test(arguments: [
        "", " ", "ab", "é", "1", "#", "*", "🏽", "🎯🎯", "🛒 sale", "a\u{FE0F}", "🇦", "©", "✈\u{FE0E}", "👩\u{200D}",
    ])
    func rejectsInvalidCustomEmoji(_ input: String) {
        #expect(CategoryAppearance.customEmoji(input) == nil)
    }

    @Test(arguments: CategoryColor.allCases)
    func customAppearancesRoundTrip(_ color: CategoryColor) throws {
        var appearance = CategoryAppearance.suggested(for: "Projects")
        appearance.emoji = "👩🏽‍🔬"
        appearance.color = color
        let data = try JSONEncoder().encode(appearance)
        let decoded = try JSONDecoder().decode(CategoryAppearance.self, from: data)
        #expect(decoded == appearance)
    }

    @Test func savedAppearancesKeepTheirEncoding() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(CategoryAppearance.suggested(for: "Projects"))
        #expect(String(bytes: data, encoding: .utf8) == #"{"color":"teal","emoji":"📁"}"#)
    }
}
