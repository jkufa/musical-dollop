import SwiftUI

nonisolated struct OKLCH: Hashable, Sendable {
    var lightness: Double
    var chroma: Double
    var hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init(_ color: SRGB) {
        let (red, green, blue) = (SRGB.linear(color.red), SRGB.linear(color.green), SRGB.linear(color.blue))
        let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        let greenRed = 1.9779984951 * long - 2.428592205 * medium + 0.4505937099 * short
        let blueYellow = 0.0259040371 * long + 0.7827717662 * medium - 0.808675766 * short
        let chroma = hypot(greenRed, blueYellow)
        let isGray = chroma < Self.conversionNoise
        let degrees = Angle(radians: atan2(blueYellow, greenRed)).degrees
        self.init(
            lightness: 0.2104542553 * long + 0.793617785 * medium - 0.0040720468 * short,
            chroma: isGray ? 0 : chroma, hue: isGray ? 0 : (degrees + 360).truncatingRemainder(dividingBy: 360))
    }

    func with(lightness: Double) -> OKLCH { OKLCH(lightness: lightness, chroma: chroma, hue: hue) }

    var srgb: SRGB {
        let lightness = min(max(lightness, 0), 1)
        guard chroma > 0, lightness > 0, lightness < 1 else {
            let gray = SRGB.encoded(lightness * lightness * lightness)
            return SRGB(red: gray, green: gray, blue: gray).quantized
        }
        let radians = Angle(degrees: hue).radians
        let direction = (greenRed: cos(radians), blueYellow: sin(radians))
        func linear(_ chroma: Double) -> SRGB {
            Self.linear(
                lightness: lightness, greenRed: chroma * direction.greenRed, blueYellow: chroma * direction.blueYellow)
        }
        let requested = linear(chroma)
        let fitted = requested.isDisplayable ? requested : linear(Self.largestChroma(below: chroma, linear: linear))
        return SRGB(
            red: SRGB.encoded(fitted.red), green: SRGB.encoded(fitted.green), blue: SRGB.encoded(fitted.blue)
        ).quantized
    }

    private static func largestChroma(below limit: Double, linear: (Double) -> SRGB) -> Double {
        var (inside, outside) = (0.0, limit)
        for _ in 0..<chromaSearchSteps {
            let middle = (inside + outside) / 2
            if linear(middle).isDisplayable { inside = middle } else { outside = middle }
        }
        return inside
    }

    private static func linear(lightness: Double, greenRed: Double, blueYellow: Double) -> SRGB {
        func cube(_ value: Double) -> Double { value * value * value }
        let long = cube(lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow)
        let medium = cube(lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow)
        let short = cube(lightness - 0.0894841775 * greenRed - 1.291485548 * blueYellow)
        return SRGB(
            red: 4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
            green: -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
            blue: -0.0041960863 * long - 0.7034186147 * medium + 1.707614701 * short)
    }

    private static let chromaSearchSteps = 16
    private static let conversionNoise = 1e-6
}

extension SRGB {
    fileprivate nonisolated var isDisplayable: Bool {
        min(red, green, blue) >= -1e-6 && max(red, green, blue) <= 1 + 1e-6
    }
}
