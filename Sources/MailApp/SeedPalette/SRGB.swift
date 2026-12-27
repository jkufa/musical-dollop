import Foundation
import SwiftUI

package nonisolated enum SeedError: Error, Equatable, Sendable {
    case format, transparent
}

package nonisolated struct SRGB: Hashable, Sendable {
    package let red: Double
    package let green: Double
    package let blue: Double

    package init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    package init(red: UInt8, green: UInt8, blue: UInt8) {
        self.init(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }

    init(gray: UInt8) { self.init(red: gray, green: gray, blue: gray) }

    package init(hex input: String) throws(SeedError) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = Array(trimmed.hasPrefix("#") ? trimmed.dropFirst() : trimmed[...])
        guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw .format
        }
        let values = digits.compactMap(\.hexDigitValue)
        let bytes =
            values.count < 6
            ? values.map { UInt8($0 * 17) }
            : stride(from: 0, to: values.count, by: 2).map { UInt8(values[$0] * 16 + values[$0 + 1]) }
        guard bytes.count == 3 || bytes[3] == 255 else { throw .transparent }
        guard values.count != 4 else { throw .format }
        self.init(red: bytes[0], green: bytes[1], blue: bytes[2])
    }

    package init(gamutMapping color: Color.Resolved) {
        let components = [color.red, color.green, color.blue].map { component in
            component.isNaN ? 0 : min(max(Double(component), -1), 2)
        }
        let extended = SRGB(red: components[0], green: components[1], blue: components[2])
        self = extended.isInGamut ? extended.quantized : OKLCH(extended).srgb
    }

    package var hex: String {
        "#"
            + [red, green, blue].map { component in
                let digits = String(Int((component * 255).rounded()), radix: 16, uppercase: true)
                return digits.count == 1 ? "0" + digits : digits
            }.joined()
    }

    var quantized: SRGB {
        func byte(_ component: Double) -> Double { (min(max(component, 0), 1) * 255).rounded() / 255 }
        return SRGB(red: byte(red), green: byte(green), blue: byte(blue))
    }

    var luminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    package func contrast(with other: SRGB) -> Double { contrast(withLuminance: other.luminance) }

    func contrast(withLuminance other: Double) -> Double {
        let own = luminance
        return (max(own, other) + 0.05) / (min(own, other) + 0.05)
    }

    static func linear(_ component: Double) -> Double {
        let size = abs(component)
        let value = size <= 0.04045 ? size / 12.92 : pow((size + 0.055) / 1.055, 2.4)
        return component < 0 ? -value : value
    }

    static func encoded(_ component: Double) -> Double {
        let size = abs(component)
        let value = size <= 0.0031308 ? size * 12.92 : 1.055 * pow(size, 1 / 2.4) - 0.055
        return component < 0 ? -value : value
    }

    private var isInGamut: Bool {
        min(red, green, blue) >= -Self.conversionNoise && max(red, green, blue) <= 1 + Self.conversionNoise
    }

    private static let conversionNoise = 1e-4
}

package nonisolated struct PaletteColor: Hashable, Sendable {
    package let base: SRGB
    package let opacity: Double

    package init(_ base: SRGB, opacity: Double = 1) {
        self.base = base
        self.opacity = opacity
    }

    static let clear = PaletteColor(SRGB(gray: 0), opacity: 0)

    package func composited(over background: SRGB) -> SRGB {
        guard opacity < 1 else { return base }
        func mix(_ front: Double, _ back: Double) -> Double { front * opacity + back * (1 - opacity) }
        return SRGB(
            red: mix(base.red, background.red), green: mix(base.green, background.green),
            blue: mix(base.blue, background.blue)
        ).quantized
    }
}
