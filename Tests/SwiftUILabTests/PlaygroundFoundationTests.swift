import MailApp
import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
struct PlaygroundFoundationTests {
    @Test func colorValuesShowHexAndOpacity() {
        #expect(ColorValue(Color.Resolved(red: 1, green: 0.5, blue: 0.02)).text == "#FF8005")
        #expect(ColorValue(Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0.55)).text == "#000000 55%")
        #expect(ColorValue(Color.Resolved(red: 1.2, green: -0.1, blue: 1)).text == "#FF00FF")
        #expect(ColorValue(Color.Resolved(red: 1, green: 1, blue: 1, opacity: 0)) == .transparent)
        #expect(ColorValue(nil) == .system)
        #expect(ColorValue.transparent.text == "None")
    }

    @Test func onlySystemStylesLackAColorValue() {
        let environment = EnvironmentValues()
        let values = DesignCatalog(density: .comfortable).colors.map { role in
            (role.name, role.colors.filter { $0.value(in: environment) == .system }.map(\.name))
        }.filter { !$0.1.isEmpty }
        #expect(values.map(\.0) == ["navigationSelection"])
        #expect(values.first?.1 == ["fill"])
    }

    @Test func transparentPartsReadNone() throws {
        let ordinary = try #require(
            DesignCatalog(density: .comfortable).colors.first { $0.name == "inboxRow(.ordinary)" })
        let transparent = ordinary.colors.filter { $0.value(in: EnvironmentValues()) == .transparent }
        #expect(transparent.map(\.name) == ["fill", "outline"])
    }

    @Test func measuresReadInTheirOwnUnits() {
        let texts = Density.allCases.map { density in
            ["previewLines", "rowVerticalPadding"].map { name in
                DesignCatalog(density: density).measure(name)?.valueText
            }
        }
        #expect(texts == [["2 lines", "12 pt"], ["1 line", "7 pt"]])
        #expect(CGFloat(16.5).pointText == "16.5 pt")
    }

    @Test func comparisonKeepsOnlyMeasuresThatVaryWithDensity() {
        let comparisons = DensityComparison.varying
        #expect(comparisons.map(\.name) == ["previewLines", "rowVerticalPadding"])
        #expect(comparisons.allSatisfy { $0.settings.map(\.density) == Density.allCases })
    }

    @Test func rowGuidesHaveTheirMeasures() {
        let catalog = DesignCatalog(density: .comfortable)
        #expect(catalog.measure("rowInset") != nil)
        #expect(catalog.measure("rowVerticalPadding") != nil)
    }

    @Test(arguments: [(72, 0.1), (300, 0.25), (380, 0.5), (510, 0.75), (680, 1), (900, 1)])
    func scaleIsTheLargestThatFitsTheReader(width: CGFloat, factor: CGFloat) {
        #expect(RulerScale.fitting(680, in: width) == RulerScale(factor: factor))
    }

    @Test func rulerMarksStayInsideTheirColumnAndApart() {
        #expect(RulerScale.full.marks(through: 680, in: 210) == [0, 50, 100, 150])
        #expect(RulerScale.full.marks(through: 72, in: 400) == [0, 50, 100])
        #expect(RulerScale(factor: 0.5).marks(through: 680, in: 210) == [0, 100, 200, 300])
        #expect(RulerScale(factor: 0.25).marks(through: 680, in: 210) == [0, 200, 400, 600])
        #expect(RulerScale.full.marks(through: 680, in: 0).isEmpty)
        #expect(RulerScale(factor: 0.5).text == "50%")
    }

    @Test func eachFontSurfaceHasFonts() {
        let surfaces = DesignCatalog(density: .comfortable).fonts.map(\.surface)
        #expect(Set(surfaces) == Set(DesignFont.Surface.allCases))
    }
}
