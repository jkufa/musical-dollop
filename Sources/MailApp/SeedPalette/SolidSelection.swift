nonisolated struct SolidSelection {
    let fill: SRGB
    let ink: SRGB

    init(accent: SRGB, dark: Bool, increased: Bool) {
        let takesWhite = accent.contrast(with: Self.white) >= Self.contrastNeededForWhite
        let target = takesWhite ? (increased ? 0.095 : 0.145) : (increased ? 0.32 : 0.29)
        ink = takesWhite ? Self.white : Self.black
        fill = accent.with(
            luminance: !dark ? min(accent.luminance, target) : takesWhite ? target : max(accent.luminance, target))
    }

    static func detailOpacity(increased: Bool) -> Double { increased ? 1 : 0.9 }

    private static let white = SRGB(gray: 255)
    private static let black = SRGB(gray: 0)
    private static let contrastNeededForWhite = 3.0
}

extension SRGB {
    nonisolated fileprivate func with(luminance target: Double) -> SRGB {
        let current = luminance
        let white = current < target ? (target - current) / (1 - current) : 0
        let scale = current > target ? target / current : 1
        func adjusted(_ component: Double) -> Double {
            let light = Self.linear(component) * scale
            return Self.encoded(light + (1 - light) * white)
        }
        return SRGB(red: adjusted(red), green: adjusted(green), blue: adjusted(blue)).quantized
    }
}
