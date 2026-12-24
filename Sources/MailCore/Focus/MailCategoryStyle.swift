import Foundation

public struct MailCategoryStyle: Codable, Equatable, Sendable {
    public let name: String
    public let emoji: String
    public let color: String

    public init(name: String, emoji: String, color: String) {
        self.name = name
        self.emoji = emoji
        self.color = color
    }
}

extension MailDatabase {
    public func categoryStyles(in space: MailSpace) throws -> [MailCategoryStyle] {
        try records(MailCategoryStyle.self, in: space, category: "category-style")
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func saveCategoryStyle(_ style: MailCategoryStyle, in space: MailSpace) throws {
        guard MailFocus.categoryName(style.name) == style.name,
            style.emoji.count == 1, !style.color.isEmpty
        else { throw MailStoreError.invalidChange }
        try put(style, in: space, category: "category-style", key: style.name.lowercased())
    }
}
