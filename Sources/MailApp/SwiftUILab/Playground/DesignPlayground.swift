import MailApp
import SwiftUI

enum PlaygroundLayout {
    static let paneSpacing: CGFloat = 16
    static let pageInset: CGFloat = 20
}

struct DesignPlayground: View {
    @Binding var state: PlaygroundState
    let close: () -> Void
    @State private var pageWidth: CGFloat?
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @FocusState private var sidebarFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 204)
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                PaletteBar(state: $state).zIndex(1)
                Divider()
                if state.page.comparesAppearances {
                    headings { AppearanceHeadings() }
                } else if state.page == .contrast {
                    headings { ContrastHeadings() }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if let pair = state.pair {
                            ContrastSpecimen(
                                pair: pair, density: state.density, increasedContrast: state.increasedContrast
                            ) { state.pair = nil }
                        }
                        page
                    }
                    .environment(\.designPalette, state.palette.palette)
                    .padding(PlaygroundLayout.pageInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { pageWidth = $0 }
                }
                .id(state.page)
            }
            .background(Color.workbench)
        }
        .onAppear(perform: followSystemColors)
        .onChange(of: systemScheme, followSystemColors)
        .onChange(of: systemContrast, followSystemColors)
        .onChange(of: reducesTransparency, followSystemColors)
        .onReceive(NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)) { _ in
            followSystemColors()
        }
    }

    private func followSystemColors() {
        SystemColors.refresh()
        state.palette.follow(.current)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("SwiftUI Lab", systemImage: "chevron.left", action: close)
                .buttonStyle(.plain)
                .font(.headline)
                .keyboardShortcut("[")
                .help("Back to SwiftUI Lab (⌘[)")
                .padding(.leading, 18)
                .padding(.top, 48)
            List(selection: $state.page) {
                section("Components", PlaygroundPage.components)
                section("Foundations", PlaygroundPage.foundations)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .focused($sidebarFocused)
        }
        .background(.regularMaterial)
        .onAppear { sidebarFocused = true }
    }

    private func section(_ title: String, _ pages: [PlaygroundPage]) -> some View {
        Section(title) {
            ForEach(pages) { page in
                Label(page.rawValue, systemImage: page.symbol).tag(page)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            Text(state.page.rawValue)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if state.page.respondsToDensity {
                Picker("Density", selection: $state.density) {
                    ForEach(Density.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Row density")
            }
            if state.page.respondsToContrast {
                Toggle("Increase contrast (simulated)", isOn: $state.increasedContrast)
                    .toggleStyle(.checkbox)
                    .disabled(systemContrast == .increased)
                    .help(
                        systemContrast == .increased
                            ? "Increase Contrast is already on in System Settings."
                            : "Previews the increased SwiftUI colors. AppKit colors don’t change."
                    )
            }
            Button("Reset playground", systemImage: "arrow.counterclockwise") {
                state = PlaygroundState(page: state.page)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Reset every example, the palette, density and contrast")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, PlaygroundLayout.pageInset)
        .frame(height: 54)
        .background(Color.paper)
    }

    @ViewBuilder private func headings(@ViewBuilder _ columns: () -> some View) -> some View {
        columns()
            .font(.subheadline.bold())
            .foregroundStyle(.secondary)
            .padding(.horizontal, PlaygroundLayout.pageInset)
            .frame(maxWidth: pageWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 30)
        Divider()
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .inbox: InboxPage(state: $state)
        case .navigation: NavigationPage(state: $state)
        case .feedback: FeedbackPage(state: $state)
        case .color: ColorPage(state: $state)
        case .contrast: ContrastPage(state: $state)
        case .typography: TypographyPage(state: state)
        case .spacing: SpacingPage(state: state)
        }
    }
}

private struct AppearanceHeadings: View {
    var body: some View {
        HStack(spacing: PlaygroundLayout.paneSpacing) {
            Label("Light", systemImage: "sun.max").frame(maxWidth: .infinity, alignment: .leading)
            Label("Dark", systemImage: "moon").frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
