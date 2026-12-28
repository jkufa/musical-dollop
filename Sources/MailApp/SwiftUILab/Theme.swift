import SwiftUI

struct ReadingTheme: Equatable {
    var accent: Ink = .blue
    var typeface: Typeface = .serif
    var corner: CGFloat = 18
    var space: CGFloat = 16

    var headline: Font { .system(.largeTitle, design: typeface.design, weight: .bold) }

    enum Typeface: String, CaseIterable {
        case system, serif, rounded, monospaced

        var design: Font.Design {
            switch self {
            case .system: .default
            case .serif: .serif
            case .rounded: .rounded
            case .monospaced: .monospaced
            }
        }

        var source: String { self == .system ? ".default" : ".\(rawValue)" }
    }

    enum Ink: String, CaseIterable {
        case blue, violet, berry, rust, pine, graphite

        var color: Color {
            switch self {
            case .blue: Color(red: 0.12, green: 0.32, blue: 0.86)
            case .violet: Color(red: 0.43, green: 0.24, blue: 0.81)
            case .berry: Color(red: 0.72, green: 0.12, blue: 0.36)
            case .rust: Color(red: 0.72, green: 0.26, blue: 0.08)
            case .pine: Color(red: 0.05, green: 0.41, blue: 0.31)
            case .graphite: Color(red: 0.21, green: 0.24, blue: 0.29)
            }
        }
    }

    enum Preset: String, CaseIterable {
        case journal = "Journal"
        case trail = "Trail"
        case mono = "Mono"

        var theme: ReadingTheme {
            switch self {
            case .journal: ReadingTheme()
            case .trail: ReadingTheme(accent: .pine, typeface: .rounded, corner: 26, space: 20)
            case .mono: ReadingTheme(accent: .graphite, typeface: .monospaced, corner: 3, space: 10)
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var readingTheme = ReadingTheme()
}

extension Color {
    static let paper = Color(nsColor: .textBackgroundColor)
    static let workbench = Color(nsColor: .windowBackgroundColor)
    static let sunlit = Color(red: 1, green: 0.96, blue: 0.76)
    static let dusk = Color(red: 0.21, green: 0.34, blue: 0.67)
    static let dawn = Color(red: 0.98, green: 0.56, blue: 0.45)
    static let horizon = Color(red: 1, green: 0.79, blue: 0.48)
    static let twilight = Color(red: 0.33, green: 0.25, blue: 0.52)
    static let deepBlue = Color(red: 0.028, green: 0.09, blue: 0.23)
}

enum InboxDesign: String, CaseIterable {
    case quiet = "Quiet"
    case folio = "Folio"
    case press = "Press"
    case prism = "Prism"

    var ink: Color {
        switch self {
        case .quiet: .graphiteInk
        case .folio: .bookInk
        case .press: .pressInk
        case .prism: .white
        }
    }

    var ground: Color {
        switch self {
        case .quiet: .white
        case .folio: .bookPaper
        case .press: .pressYellow
        case .prism: .midnight
        }
    }

    var accent: Color {
        switch self {
        case .quiet: .signalBlue
        case .folio: .bookInk
        case .press: .pressInk
        case .prism: .pearl
        }
    }

    var text: Font {
        switch self {
        case .quiet: .custom("HelveticaNeue", size: 17, relativeTo: .body)
        case .folio: .custom("Baskerville", size: 23, relativeTo: .body)
        case .press: .custom("AvenirNext-Medium", size: 18, relativeTo: .body)
        case .prism: .custom("AvenirNext-Medium", size: 18, relativeTo: .body)
        }
    }
}

extension Color {
    static let graphiteInk = Color(red: 0.105, green: 0.115, blue: 0.14)
    static let signalBlue = Color(red: 0.09, green: 0.31, blue: 0.89)
    static let bookPaper = Color(red: 0.97, green: 0.965, blue: 0.925)
    static let bookInk = Color(red: 0.075, green: 0.215, blue: 0.17)
    static let pressInk = Color(red: 0.08, green: 0.045, blue: 0.13)
    static let pressYellow = Color(red: 1, green: 0.846, blue: 0.14)
    static let pressPink = Color(red: 1, green: 0.46, blue: 0.69)
    static let pressOrange = Color(red: 1, green: 0.35, blue: 0.16)
    static let pressBlue = Color(red: 0.28, green: 0.31, blue: 0.97)
    static let pressStock = Color(red: 1, green: 0.98, blue: 0.9)
    static let midnight = Color(red: 0.035, green: 0.031, blue: 0.117)
    static let cobalt = Color(red: 0.16, green: 0.21, blue: 0.98)
    static let magentaGlow = Color(red: 0.9, green: 0.12, blue: 0.78)
    static let crystal = Color(red: 0.25, green: 0.98, blue: 1)
    static let pearl = Color(red: 0.86, green: 0.83, blue: 1)
}
