import AppKit

enum DelightIcon {
    static func followAppearance() -> NSKeyValueObservation {
        NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { application, _ in
            Task { @MainActor in
                application.applicationIconImage = image(for: application.effectiveAppearance)
            }
        }
    }

    static func image(for appearance: NSAppearance) -> NSImage? {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let bundle: Bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
        return bundle.url(forResource: dark ? "AppIconInk" : "AppIcon", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) }
    }
}
