import MailApp
import MailCore
import SwiftUI

enum PlaygroundPage: String, CaseIterable, Identifiable {
    case inbox = "Inbox rows"
    case navigation = "Commands & sidebar"
    case feedback = "Categories & feedback"
    case color = "Color"
    case contrast = "Contrast"
    case typography = "Typography"
    case spacing = "Spacing"

    static let components: [Self] = [.inbox, .navigation, .feedback]
    static let foundations: [Self] = [.color, .contrast, .typography, .spacing]

    var id: Self { self }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .navigation: "command"
        case .feedback: "tag"
        case .color: "paintpalette"
        case .contrast: "circle.lefthalf.filled"
        case .typography: "textformat"
        case .spacing: "ruler"
        }
    }

    var comparesAppearances: Bool { ![.contrast, .spacing].contains(self) }
    var respondsToContrast: Bool { self != .spacing }
    var respondsToDensity: Bool { [.inbox, .typography, .spacing].contains(self) }
}

nonisolated enum PlaygroundToast: String, CaseIterable, Identifiable {
    case confirmation = "Confirmation"
    case error = "Error"

    var id: Self { self }
}

extension ContrastExample {
    var page: PlaygroundPage {
        switch self {
        case .conversations, .secondaryText: .inbox
        case .commands, .sidebar: .navigation
        case .categoryLabel, .problem, .actions, .toasts: .feedback
        }
    }
}

enum ContrastFilter: String, CaseIterable {
    case all = "All"
    case attention = "Needs attention"
}

struct PlaygroundState: Equatable {
    var page = PlaygroundPage.inbox {
        didSet { if page != oldValue { pair = nil } }
    }
    var pair: ContrastPair?
    var palette = PaletteEditor()
    var contrastFilter = ContrastFilter.all
    var density = Density.comfortable
    var increasedContrast = false
    var mail = DesignMail.conversation
    var listFocused = true
    var unread: Set<DesignMail> = [.replies, .long]
    var command = DesignCommand.settle
    var filtering = false
    var section = DesignSection.focus
    var category = CategoryAppearance.suggested(for: "Travel")
    var toasts = Set(PlaygroundToast.allCases)

    var catalog: DesignCatalog { DesignCatalog(density: density, palette: palette.palette) }

    func contrast(in system: ColorSchemeContrast) -> ColorSchemeContrast {
        increasedContrast ? .increased : system
    }

    func failures(in system: ColorSchemeContrast) -> [ContrastResult] {
        palette.report.failures.filter { $0.variant.contrast == contrast(in: system) }
    }

    mutating func open(_ pair: ContrastPair) {
        page = pair.example.page
        self.pair = pair
    }

    func selection(of example: DesignMail) -> RowSelection {
        guard example == mail else { return .ordinary }
        return listFocused ? .emphasized : .unemphasized
    }

    mutating func moveMail(by offset: Int) {
        mail = mail.moved(by: offset)
    }

    mutating func moveCommand(by offset: Int) {
        command = command.moved(by: offset)
    }

    mutating func moveSection(by offset: Int) {
        section = section.moved(by: offset)
    }
}

extension CaseIterable where Self: Equatable, AllCases == [Self] {
    func moved(by offset: Int) -> Self {
        let cases = Self.allCases
        guard let index = cases.firstIndex(of: self) else { return self }
        return cases[min(max(index + offset, 0), cases.count - 1)]
    }
}
