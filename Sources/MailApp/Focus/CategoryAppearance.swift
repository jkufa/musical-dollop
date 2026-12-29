import SwiftUI

package nonisolated enum CategoryColor: String, CaseIterable, Codable, Sendable {
    case red, orange, green, teal, blue, indigo, purple, pink, gray

    var tint: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .gray: .gray
        }
    }

    @MainActor var label: ContrastStyle {
        ContrastStyle(standard: tint.mix(with: .primary, by: 0.5), increased: tint.mix(with: .primary, by: 0.75))
    }
}

package nonisolated struct CategoryAppearance: Codable, Hashable, Sendable {
    package var emoji: String
    package var color: CategoryColor

    private static let suggestions: [(name: String, appearance: CategoryAppearance)] = [
        ("shopping", Self(emoji: "🛍️", color: .orange)),
        ("jobs", Self(emoji: "💼", color: .indigo)),
        ("travel", Self(emoji: "✈️", color: .blue)),
        ("finance", Self(emoji: "💰", color: .green)),
        ("projects", Self(emoji: "📁", color: .teal)),
        ("reading", Self(emoji: "📚", color: .purple)),
        ("family", Self(emoji: "🏡", color: .pink)),
    ]
    private static let fallback = Self(emoji: "🏷️", color: .gray)
    static let emojiChoices = suggestions.map(\.appearance.emoji) + [fallback.emoji]

    package static func suggested(for name: String) -> Self {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return suggestions.first { $0.name == key }?.appearance ?? fallback
    }

    static func customEmoji(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = value.unicodeScalars
        guard value.count == 1, let first = scalars.first,
            first.properties.isEmoji, !first.properties.isEmojiModifier,
            !scalars.contains("\u{FE0E}"), scalars.last != "\u{200D}"
        else { return nil }
        if first.isASCII {
            return scalars.last == "\u{20E3}" ? value : nil
        }
        let regionalIndicators: ClosedRange<Unicode.Scalar> = "🇦"..."🇿"
        if regionalIndicators.contains(first) {
            return scalars.count == 2 && scalars.allSatisfy(regionalIndicators.contains) ? value : nil
        }
        let emojiStyle =
            first.properties.isEmojiPresentation || scalars.contains("\u{FE0F}")
            || scalars.contains(where: \.properties.isEmojiModifier)
        return emojiStyle ? value : nil
    }
}

struct CategoryLabel: View {
    let name: String
    let appearance: CategoryAppearance
    var highlighted = false

    var text: Text {
        let label = Text(verbatim: "\(appearance.emoji)\u{00A0}\(name)")
        return highlighted ? label : label.foregroundStyle(appearance.color.label)
    }

    var body: some View {
        text
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityValue("\(appearance.emoji), \(appearance.color.rawValue)")
    }
}

struct CategoryAppearancePicker: View {
    private enum Choice: Hashable {
        case emoji(String)
        case customEmoji
        case color(CategoryColor)
    }

    @Binding var appearance: CategoryAppearance
    var focusesSelection = false
    @FocusState private var focused: Choice?
    @State private var enteringEmoji = false
    @State private var input = ""

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 8) {
            GridRow {
                Text("Emoji").padding(.trailing, 6)
                ForEach(CategoryAppearance.emojiChoices, id: \.self) { emoji in
                    choice(.emoji(emoji), selected: appearance.emoji == emoji) {
                        appearance.emoji = emoji
                    } label: {
                        Text(emoji)
                    }
                    .accessibilityLabel("Emoji \(emoji)")
                }
                customChoice
            }
            GridRow {
                Text("Color")
                ForEach(CategoryColor.allCases, id: \.self) { color in
                    choice(.color(color), selected: appearance.color == color) {
                        appearance.color = color
                    } label: {
                        Circle().fill(color.tint).frame(width: 16, height: 16)
                    }
                    .accessibilityLabel("Color \(color.rawValue)")
                    .help(color.rawValue.capitalized)
                }
            }
        }
        .onceSheetTakesKeyboard { if focusesSelection { focused = selectedEmoji } }
    }

    private var selectedEmoji: Choice {
        CategoryAppearance.emojiChoices.contains(appearance.emoji) ? .emoji(appearance.emoji) : .customEmoji
    }

    private var customChoice: some View {
        let custom = !CategoryAppearance.emojiChoices.contains(appearance.emoji)
        return choice(.customEmoji, selected: custom) {
            input = ""
            enteringEmoji = true
        } label: {
            if custom {
                Text(appearance.emoji)
            } else {
                Image(systemName: "plus").accessibilityHidden(true)
            }
        }
        .accessibilityLabel("Custom emoji")
        .accessibilityValue(custom ? appearance.emoji : "")
        .help("Enter a custom emoji")
        .popover(isPresented: $enteringEmoji) {
            let emoji = CategoryAppearance.customEmoji(input)
            HStack {
                TextField("Enter one emoji", text: $input)
                    .frame(width: 130)
                Button("Use") {
                    guard let emoji else { return }
                    appearance.emoji = emoji
                    enteringEmoji = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(emoji == nil)
            }
            .padding()
        }
    }

    private func choice(
        _ value: Choice, selected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .frame(width: 24, height: 24)
                .contentShape(.rect)
                .contentShape(.focusEffect, .circle)
                .overlay {
                    if selected {
                        Circle().strokeBorder(.primary, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .focused($focused, equals: value)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
