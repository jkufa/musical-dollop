import MailApp
import SwiftUI

extension CGFloat {
    var pointText: String { Double(self).formatted(.number.precision(.fractionLength(0...1))) + " pt" }
}

extension DesignMeasure {
    var valueText: String {
        guard kind == .lines else { return value.pointText }
        return value == 1 ? "1 line" : "\(Int(value)) lines"
    }
}

struct DensityComparison: Identifiable {
    struct Setting: Identifiable {
        let density: Density
        let measure: DesignMeasure

        var id: Density { density }
    }

    let name: String
    let settings: [Setting]

    var id: String { name }

    static var varying: [Self] {
        let settings = Density.allCases.flatMap { density in
            DesignCatalog(density: density).measures.map { Setting(density: density, measure: $0) }
        }
        return DesignCatalog(density: .comfortable).measures.map(\.name)
            .map { name in Self(name: name, settings: settings.filter { $0.measure.name == name }) }
            .filter { Set($0.settings.map(\.measure.value)).count > 1 }
    }
}

struct RulerScale: Equatable {
    let factor: CGFloat

    static let full = Self(factor: 1)

    static func fitting(_ longest: CGFloat, in width: CGFloat) -> Self {
        let factors: [CGFloat] = [1, 0.75, 0.5, 0.25]
        return Self(factor: factors.first { longest * $0 <= width } ?? 0.1)
    }

    var text: String { Double(factor).formatted(.percent) }

    var step: CGFloat {
        let steps: [CGFloat] = [50, 100, 200]
        return steps.first { $0 * factor >= 50 } ?? 500
    }

    func marks(through longest: CGFloat, in width: CGFloat) -> [CGFloat] {
        guard width > 0 else { return [] }
        let needed = Int((longest / step).rounded(.up)) + 1
        return (0..<min(needed, Int(width / (step * factor)))).map { CGFloat($0) * step }
    }
}

struct RulerAxis: View {
    let scale: RulerScale
    let longest: CGFloat
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(scale.marks(through: longest, in: width), id: \.self) { mark in
                Text(mark, format: .number)
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .frame(width: scale.step * scale.factor, alignment: .leading)
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
            }
        }
        .accessibilityHidden(true)
    }
}

struct MeasureBar: View {
    let measure: DesignMeasure
    var scale = RulerScale.full

    var body: some View {
        Group {
            if measure.kind == .lines {
                VStack(spacing: 4) {
                    ForEach(0..<Int(measure.value), id: \.self) { _ in
                        Capsule().fill(.tint.opacity(0.6)).frame(width: 64, height: 3)
                    }
                }
            } else {
                Rectangle()
                    .fill(.tint.opacity(0.25))
                    .overlay(alignment: .leading) { cap }
                    .overlay(alignment: .trailing) { cap }
                    .frame(width: measure.value * scale.factor, height: 12)
            }
        }
        .accessibilityHidden(true)
    }

    private var cap: some View { Rectangle().fill(.tint).frame(width: 1) }
}
