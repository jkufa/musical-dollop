import SwiftUI

struct Landscape: View {
    let story: Story
    let sky: Sky

    var body: some View {
        Canvas { context, size in
            let scene = SceneDrawing(size: size, story: story, sky: sky)
            scene.paint(in: &context)
        }
        .accessibilityLabel("Illustration of a mountain sunrise")
    }
}

private struct SceneDrawing {
    let size: CGSize
    let story: Story
    let sky: Sky

    private var colors: [Color] {
        switch story {
        case .ridge: [.dusk, .dawn, .horizon, .sunlit]
        case .dusk: [.deepBlue, .twilight, .dawn, .horizon]
        case .forest: [.dusk, .teal, .mint, .sunlit]
        }
    }

    private func point(_ xCoord: CGFloat, _ yCoord: CGFloat) -> CGPoint {
        CGPoint(x: xCoord * size.width, y: yCoord * size.height)
    }

    func paint(in context: inout GraphicsContext) {
        let bounds = CGRect(origin: .zero, size: size)
        let center = point(sky.sun.x, sky.sun.y)
        let radius = sky.radius * min(size.height, size.width)
        context.fill(
            Path(bounds),
            with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: point(0, 0.76)))
        context.fill(
            Path(bounds),
            with: .radialGradient(
                Gradient(colors: [.sunlit.opacity(0.85), .horizon.opacity(0.34), .clear]), center: center,
                startRadius: 0, endRadius: size.height * 0.68))
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
            with: .color(.sunlit))
        for index in 0..<15 {
            let yCoord = 0.07 + 0.4 * noise(index)
            let xCoord = 1.2 * noise(index + 19) - 0.1
            let streak = CGRect(
                origin: point(xCoord, yCoord),
                size: CGSize(width: size.width * (0.05 + 0.2 * noise(index + 67)), height: 0.006 * size.height))
            context.fill(Path(ellipseIn: streak), with: .color(.sunlit.opacity(0.32)))
        }
        if sky.birds { birds(in: &context) }
        if sky.layers >= 1 {
            ridge(
                [0.38, 0.43, 0.54, 0.47, 0.39, 0.55, 0.48, 0.42, 0.31, 0.49, 0.32], seed: 1,
                from: colors[1], to: .sunlit, in: &context)
        }
        if sky.layers >= 2 {
            ridge(
                [0.48, 0.4, 0.25, 0.44, 0.49, 0.58, 0.61, 0.51, 0.48, 0.38, 0.45], seed: 2,
                from: .twilight, to: colors[2], in: &context)
        }
        if sky.layers >= 3 {
            ridge(
                [0.43, 0.55, 0.62, 0.58, 0.65, 0.72, 0.69, 0.64, 0.57, 0.55, 0.49], seed: 3,
                from: .deepBlue, to: colors[1], in: &context)
        }
        if sky.layers >= 4 {
            ridge(
                [0.64, 0.71, 0.79, 0.82, 0.87, 0.9, 0.86, 0.8, 0.74, 0.7, 0.57], seed: 4,
                from: .deepBlue, to: .deepBlue, in: &context)
        }
    }

    private func noise(_ seed: Int) -> CGFloat {
        let value = sin(CGFloat(seed + 17) * 78.233) * 43758.5453
        return value - floor(value)
    }

    private func ridge(
        _ heights: [CGFloat], seed: Int, from top: Color, to bottom: Color, in context: inout GraphicsContext
    ) {
        let steps = 30
        let count = (heights.count - 1) * steps
        var path = Path()
        path.move(to: point(0, 1))
        for index in 0...count {
            let segment = min(index / steps, heights.count - 2)
            let fraction = CGFloat(index - segment * steps) / CGFloat(steps)
            let base = heights[segment] * (1 - fraction) + heights[segment + 1] * fraction
            let crag = (noise(index + seed) + noise(index / 5 + 31 * seed) - 1) * 0.04
            let location = point(CGFloat(index) / CGFloat(count), base + crag)
            path.addLine(to: location)
            if seed == 4 {
                let edge = abs(CGFloat(index) / CGFloat(count) - 0.5)
                let variation = noise(index + 81)
                let height = size.height * (0.025 + 0.09 * variation + pow(edge, 4) * 7 * pow(variation, 4))
                pine(at: location, height: height, in: &path)
            }
        }
        path.addLine(to: point(1, 1))
        path.closeSubpath()
        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: [top, bottom]), startPoint: point(0, 0.2), endPoint: point(0, 0.96)),
            style: FillStyle(antialiased: true))
    }

    private func pine(at base: CGPoint, height: CGFloat, in path: inout Path) {
        let width = height * 0.16
        let top = base.y - height
        for tier in (1...5).reversed() {
            let depth = CGFloat(tier) / 5
            path.addLine(to: CGPoint(x: base.x - width * depth, y: top + height * depth))
            path.addLine(to: CGPoint(x: base.x - width * depth * 0.45, y: top + height * (depth - 0.07)))
        }
        path.addLine(to: CGPoint(x: base.x, y: top))
        for tier in 1...5 {
            let depth = CGFloat(tier) / 5
            path.addLine(to: CGPoint(x: base.x + width * depth, y: top + height * depth))
            path.addLine(to: CGPoint(x: base.x + width * depth * 0.45, y: top + height * (depth - 0.07)))
        }
        path.addLine(to: base)
    }

    private func birds(in context: inout GraphicsContext) {
        var flock = Path()
        for location in [point(0.37, 0.22), point(0.42, 0.16), point(0.45, 0.26)] {
            let wing = min(size.width, size.height) * 0.026
            for direction in [-wing, wing] {
                flock.move(to: location)
                flock.addQuadCurve(
                    to: CGPoint(x: location.x + direction, y: location.y - wing * 0.45),
                    control: CGPoint(x: location.x + direction * 0.35, y: location.y - wing * 0.65))
            }
        }
        context.stroke(flock, with: .color(.deepBlue.opacity(0.8)), lineWidth: 1.25)
    }
}
