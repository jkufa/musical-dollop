import AppKit
import Testing

@testable import MailApp

@MainActor
struct DelightIconTests {
    @Test(arguments: [false, true], [false, true])
    func dockIconMatchesAppearance(dark: Bool, increasedContrast: Bool) throws {
        let lightName: NSAppearance.Name = increasedContrast ? .accessibilityHighContrastAqua : .aqua
        let darkName: NSAppearance.Name = increasedContrast ? .accessibilityHighContrastDarkAqua : .darkAqua
        let appearance = try #require(NSAppearance(named: dark ? darkName : lightName))
        let icon = try #require(DelightIcon.image(for: appearance))
        let bitmap = try #require(icon.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let background = try #require(
            bitmap.colorAt(x: bitmap.pixelsWide * 3 / 4, y: bitmap.pixelsHigh / 4)?.usingColorSpace(.sRGB))
        #expect(background.alphaComponent == 1)
        #expect(dark ? background.brightnessComponent < 0.5 : background.brightnessComponent > 0.9)
    }
}
