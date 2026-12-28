nonisolated enum LightnessFit {
    typealias Score = (Double) -> Double

    static func lightness(nearest start: Double, meeting goals: [Score]) -> Double {
        guard let score = goals.first else { return start }
        let fitted =
            nearest(to: start, step: coarseStep, scoring: score)
            ?? nearest(to: start, step: fineStep, scoring: score) ?? best(near: start, scoring: score)
        guard let fallback = goals.dropFirst().first, fallback(fitted) < 1 else { return fitted }
        return lightness(nearest: start, meeting: Array(goals.dropFirst()))
    }

    private static func nearest(to start: Double, step: Double, scoring score: Score) -> Double? {
        guard score(start) < 1 else { return start }
        for index in 1...Int((1 / step).rounded(.up)) {
            for direction in [-1.0, 1] {
                let previous = start + direction * step * Double(index - 1)
                guard previous > 0 && direction < 0 || previous < 1 && direction > 0 else { continue }
                let candidate = min(max(previous + direction * step, 0), 1)
                if score(candidate) >= 1 { return refine(failing: previous, passing: candidate, scoring: score) }
            }
        }
        return nil
    }

    private static func refine(failing: Double, passing: Double, scoring score: Score) -> Double {
        (0..<refinements).reduce(into: (failing: failing, passing: passing)) { range, _ in
            let middle = (range.failing + range.passing) / 2
            if score(middle) >= 1 { range.passing = middle } else { range.failing = middle }
        }.passing
    }

    private static func best(near start: Double, scoring score: Score) -> Double {
        let candidates = [start] + stride(from: 0, through: 1, by: fineStep)
        return candidates.map { (lightness: $0, score: score($0)) }
            .max { ($0.score, -abs($0.lightness - start)) < ($1.score, -abs($1.lightness - start)) }?
            .lightness ?? start
    }

    private static let coarseStep = 0.02
    private static let fineStep = 0.004
    private static let refinements = 5
}
