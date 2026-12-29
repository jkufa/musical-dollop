nonisolated struct SolidSelection {
    let fill: SRGB
    let ink: SRGB
    let detailOpacity: Double

    init(accent: SRGB, dark: Bool, increased: Bool) {
        let takesWhite = accent.contrast(with: Self.white) >= Self.contrastNeededForWhite
        let standard = takesWhite ? (dark ? Self.luminanceOverWallpaperTint : 0.145) : 0.29
        let target = increased ? (takesWhite ? 0.095 : 0.32) : standard
        ink = takesWhite ? Self.white : Self.black
        detailOpacity = increased ? 1 : takesWhite && dark ? 0.96 : 0.9
        fill = accent.with(
            luminance: !dark ? min(accent.luminance, target) : takesWhite ? target : max(accent.luminance, target))
    }

    private static let white = SRGB(gray: 255)
    private static let black = SRGB(gray: 0)
    private static let contrastNeededForWhite = 3.0
    private static let luminanceOverWallpaperTint = 0.165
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
