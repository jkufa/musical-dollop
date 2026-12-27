import SwiftUI

struct SelectionHighlight: View {
    enum Edge: Equatable {
        case ring(grained: Bool)
        case outline(width: CGFloat)

        init(
            _ selection: RowSelection, contrast: ColorSchemeContrast, differentiateWithoutColor: Bool,
            displayScale: CGFloat
        ) {
            self =
                if differentiateWithoutColor {
                    .outline(width: selection == .emphasized ? 2 : 1)
                } else if contrast == .increased {
                    .outline(width: 1)
                } else {
                    .ring(grained: displayScale >= 2)
                }
        }
    }

    let selection: RowSelection
    let colors: InboxRowColors
    let background: ContrastStyle
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.displayScale) private var displayScale

    private let shape = RoundedRectangle(cornerRadius: 8)

    var body: some View {
        switch Edge(
            selection, contrast: contrast, differentiateWithoutColor: differentiateWithoutColor,
            displayScale: displayScale)
        {
        case .outline(let width):
            shape
                .fill(colors.fill)
                .strokeBorder(colors.outline, lineWidth: width)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
        case .ring(let grained):
            shape
                .fill(background)
                .fill(colors.fill)
                .background { shape.inset(by: -0.5).fill(colors.outline).opacity(0.32) }
                .background { feather(grained: grained) }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
        }
    }

    private func feather(grained: Bool) -> some View {
        shape
            .inset(by: -1.5)
            .fill(colors.outline)
            .opacity(0.26)
            .padding(4)
            .mask {
                if grained, let grain = Self.grain {
                    Image(decorative: grain, scale: 2).resizable(resizingMode: .tile)
                } else {
                    Rectangle().opacity(Self.averageGrain)
                }
            }
            .padding(-4)
    }

    private static let grainAlpha: ClosedRange<UInt64> = 110...255
    private static let averageGrain = Double(grainAlpha.lowerBound + grainAlpha.upperBound) / 2 / 255

    private static let grain: CGImage? = {
        let side = 128
        let noise = sequence(first: UInt64(0x9E37_79B9_7F4A_7C15)) { state in
            [13, -7, 17].reduce(state) { $0 ^ ($0 << $1) }
        }
        let pixels = noise.dropFirst().prefix(side * side).flatMap { state -> [UInt8] in
            [0, 0, 0, UInt8(grainAlpha.lowerBound + state % UInt64(grainAlpha.count))]
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}
