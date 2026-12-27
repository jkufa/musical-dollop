import SwiftUI
import Testing

@testable import MailApp

struct SeedPaletteColorTests {
    @Test(arguments: [
        ("#808D76", "#808D76"), ("808d76", "#808D76"), ("#abc", "#AABBCC"), ("ABC", "#AABBCC"),
        ("#808D76FF", "#808D76"), ("808d76ff", "#808D76"), ("  #39FF14\n", "#39FF14"), ("\t000 ", "#000000"),
    ])
    func readsOpaqueHex(_ input: String, _ expected: String) throws {
        #expect(try SRGB(hex: input).hex == expected)
    }

    @Test(arguments: [
        "", " ", "#", "##808D76", "#12", "#12345", "#1234567", "#123456789", "+12345", "-12345", "+123456", "0x1234",
        "#12 456", "# 123456", "12345G", "#ggg", "rgb(0,0,0)", "sage", "１２３４５６", "#ＡＢＣ", "#ABCF", "12345\u{301}6",
        "#808D76#",
    ])
    func rejectsOtherText(_ input: String) {
        #expect(throws: SeedError.format) { try SRGB(hex: input) }
    }

    @Test(arguments: ["#808D7680", "808D7600", "#808D76FE", "#ABC8", "0000"])
    func rejectsTransparentHex(_ input: String) {
        #expect(throws: SeedError.transparent) { try SRGB(hex: input) }
    }

    @Test func everyByteSurvivesHex() throws {
        for byte in UInt8.min...UInt8.max {
            let color = SRGB(red: byte, green: 255 - byte, blue: byte / 2)
            #expect(try SRGB(hex: color.hex) == color)
        }
    }

    @Test(arguments: [
        ("#FF0000", 0.62796, 0.25768, 29.234), ("#00FF00", 0.86644, 0.29483, 142.495),
        ("#0000FF", 0.45201, 0.31321, 264.052), ("#FFFF00", 0.96798, 0.21101, 109.769),
    ])
    func matchesPublishedOKLCH(_ hex: String, _ lightness: Double, _ chroma: Double, _ hue: Double) throws {
        let color = OKLCH(try SRGB(hex: hex))
        #expect(abs(color.lightness - lightness) < 0.0001)
        #expect(abs(color.chroma - chroma) < 0.0001)
        #expect(abs(color.hue - hue) < 0.05)
    }

    @Test func colorsSurviveOKLCH() {
        let steps = stride(from: UInt8.min, through: 255, by: 17)
        for red in steps {
            for green in steps {
                for blue in steps {
                    let color = SRGB(red: red, green: green, blue: blue)
                    #expect(OKLCH(color).srgb == color)
                }
            }
        }
    }

    @Test func graysHaveNoHue() {
        for byte in UInt8.min...UInt8.max {
            let color = OKLCH(SRGB(gray: byte))
            #expect(color.chroma == 0 && color.hue == 0)
            #expect(color.srgb == SRGB(gray: byte))
        }
    }

    @Test func mappingKeepsLightnessAndHue() {
        for hue in stride(from: 0.0, to: 360, by: 15) {
            for lightness in [0.3, 0.5, 0.7, 0.9] {
                let mapped = OKLCH(OKLCH(lightness: lightness, chroma: 0.4, hue: hue).srgb)
                let turn = abs(mapped.hue - hue)
                #expect(abs(mapped.lightness - lightness) < 0.005)
                #expect(min(turn, 360 - turn) < 3)
                #expect(mapped.chroma > 0.02 && mapped.chroma < 0.4)
            }
        }
    }

    @Test(arguments: ["#00FF00", "#FF0000", "#0000FF", "#FFFF00", "#00FFFF"])
    func pickerColorsReduceOnlyChroma(_ hex: String) throws {
        let display = try SRGB(hex: hex)
        let picked = Color.Resolved(
            colorSpace: .displayP3, red: Float(display.red), green: Float(display.green), blue: Float(display.blue),
            opacity: 0.3)
        let original = OKLCH(SRGB(red: Double(picked.red), green: Double(picked.green), blue: Double(picked.blue)))
        let mapped = OKLCH(SRGB(gamutMapping: picked))
        #expect(abs(mapped.lightness - original.lightness) < 0.005)
        #expect(abs(mapped.hue - original.hue) < 2)
        #expect(mapped.chroma < original.chroma)
    }

    @Test func pickerKeepsDisplayableColors() throws {
        for hex in ["#808D76", "#FF00FF", "#000000", "#FFFFFF", "#39FF14", "#010203"] {
            let color = try SRGB(hex: hex)
            let picked = Color.Resolved(
                red: Float(color.red), green: Float(color.green), blue: Float(color.blue), opacity: 0.5)
            #expect(SRGB(gamutMapping: picked) == color)
        }
    }

    @Test func pickerSurvivesInvalidComponents() {
        let values: [Float] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, 0.5]
        for red in values {
            for green in values {
                for blue in values {
                    let color = SRGB(gamutMapping: Color.Resolved(red: red, green: green, blue: blue))
                    #expect([color.red, color.green, color.blue].allSatisfy { (0...1).contains($0) })
                }
            }
        }
    }

    @Test(arguments: [
        ("#000000", "#FFFFFF", 21.0), ("#777777", "#FFFFFF", 4.478), ("#767676", "#FFFFFF", 4.542),
        ("#0000FF", "#FFFFFF", 8.592), ("#FF0000", "#FFFFFF", 3.998), ("#808D76", "#808D76", 1),
    ])
    func matchesPublishedContrast(_ first: String, _ second: String, _ expected: Double) throws {
        let (first, second) = (try SRGB(hex: first), try SRGB(hex: second))
        #expect(abs(first.contrast(with: second) - expected) < 0.001)
        #expect(first.contrast(with: second) == second.contrast(with: first))
    }

    @Test func compositesLikeAnEightBitSurface() {
        let shade = PaletteColor(SRGB(gray: 0), opacity: 0.5)
        #expect(shade.composited(over: SRGB(gray: 255)) == SRGB(gray: 128))
        #expect(PaletteColor.clear.composited(over: SRGB(gray: 30)) == SRGB(gray: 30))
        #expect(PaletteColor(SRGB(gray: 9)).composited(over: SRGB(gray: 30)) == SRGB(gray: 9))
    }
}
