import MailApp
import SwiftUI

extension NSUserInterfaceItemIdentifier {
    static let appearancePane = Self("appearancePane")
}

struct AppearancePair<Content: View>: View {
    let increasedContrast: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: PlaygroundLayout.paneSpacing) {
            ForEach([ColorScheme.light, .dark], id: \.self, content: pane)
        }
    }

    private func pane(_ scheme: ColorScheme) -> some View {
        AppearanceHost(scheme: scheme, increasedContrast: increasedContrast, content: content)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: 10))
            .separatorOutline(in: .rect(cornerRadius: 10))
            .accessibilityLabel(scheme == .dark ? "Dark appearance" : "Light appearance")
    }
}

private struct AppearanceHost<Content: View>: NSViewControllerRepresentable {
    let scheme: ColorScheme
    let increasedContrast: Bool
    let content: Content

    func makeNSViewController(context: Context) -> NSHostingController<Surface> {
        let host = NSHostingController(rootView: surface(in: context.environment))
        host.sizingOptions = [.intrinsicContentSize]
        host.safeAreaRegions = []
        host.view.identifier = .appearancePane
        host.view.appearance = NSAppearance(named: appearance)
        return host
    }

    func updateNSViewController(_ host: NSHostingController<Surface>, context: Context) {
        if host.view.appearance?.name != appearance { host.view.appearance = NSAppearance(named: appearance) }
        host.rootView = surface(in: context.environment)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsViewController host: NSHostingController<Surface>, context _: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        guard width > 0 else { return .zero }
        let fitting = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: fitting.height)
    }

    private func surface(in environment: EnvironmentValues) -> Surface {
        Surface(
            contrast: increasedContrast ? .increased : environment.colorSchemeContrast,
            palette: environment.designPalette, isEnabled: environment.isEnabled,
            typeSize: environment.dynamicTypeSize, reduceMotion: environment.accessibilityReduceMotion,
            content: content)
    }

    private var appearance: NSAppearance.Name { scheme == .dark ? .darkAqua : .aqua }

    struct Surface: View {
        let contrast: ColorSchemeContrast
        let palette: SeedPalette?
        let isEnabled: Bool
        let typeSize: DynamicTypeSize
        let reduceMotion: Bool
        let content: Content

        var body: some View {
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .paletteSurface()
                .disabled(!isEnabled)
                .dynamicTypeSize(typeSize)
                .environment(\._accessibilityReduceMotion, reduceMotion)
                .environment(\._colorSchemeContrast, contrast)
                .environment(\.designPalette, palette)
        }
    }
}
