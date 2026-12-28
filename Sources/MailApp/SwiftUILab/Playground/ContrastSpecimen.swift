import MailApp
import SwiftUI

struct ContrastSpecimen: View {
    let pair: ContrastPair
    let density: Density
    let increasedContrast: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                SpecimenHeader(
                    title: pair.title,
                    detail: "Opened from \(PlaygroundPage.contrast.rawValue). Your examples are below.")
                Spacer(minLength: 0)
                Button("Close example", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Close example")
            }
            AppearancePair(increasedContrast: increasedContrast) {
                example
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { surface }
            }
        }
    }

    @ViewBuilder private var example: some View {
        switch pair.example {
        case .conversations:
            DesignInboxRow(.conversation, density: density, selection: pair.rowSelection, unread: true)
                .transformEnvironment(\._accessibilityDifferentiateWithoutColor) { differentiates in
                    differentiates = differentiates || pair.showsRowOutline
                }
        case .secondaryText:
            Text("Updated just now").paneSecondary()
        case .commands:
            DesignCommandRow(
                pair.category == nil ? .settle : .travel, selected: pair.isSelected, appearance: appearance,
                action: { () })
        case .sidebar:
            DesignSidebarRow(.focus, selected: pair.isSelected, appearance: appearance, action: { () })
        case .categoryLabel:
            DesignCategoryLabel("Travel", appearance: appearance)
        case .problem:
            VStack(alignment: .leading, spacing: 4) {
                DesignProblem("Couldn’t save the category.")
                Text("Check your connection, then try again.").paneSecondary()
            }
        case .actions:
            DesignActions()
        case .toasts:
            if pair.foreground == .problem {
                DesignToast("Couldn’t save this change. Try again.", isError: true, dismiss: close)
            } else {
                DesignToast("Settled", action: "Undo settle", dismiss: close)
            }
        }
    }

    private var appearance: CategoryAppearance {
        var appearance = CategoryAppearance.suggested(for: "Travel")
        appearance.color = pair.category ?? appearance.color
        return appearance
    }

    private var bringsItsOwnMaterial: Bool { pair.example == .toasts }

    @ViewBuilder private var surface: some View {
        switch pair.background.first {
        case .window: WindowSurface()
        case .material where !bringsItsOwnMaterial: Rectangle().fill(.regularMaterial)
        default: EmptyView()
        }
    }
}

private struct WindowSurface: View {
    @Environment(\.designPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        palette?.table[.window, PaletteVariant(scheme, contrast)].base.swatch
            ?? Color(nsColor: .windowBackgroundColor)
    }
}
