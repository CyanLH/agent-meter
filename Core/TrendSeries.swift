import CoreGraphics

/// Normalized samples for one line. Preserve a flat zero baseline and avoid
/// overshooting a day's total when the slope changes sign.
struct TrendSeries {
    let levels: [CGFloat]

    init(_ counts: [Int]) {
        let values = counts.map { CGFloat(max(0, $0)) }
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let base = low * 0.65
        let range = high * 1.07 - base
        levels = values.map { high == low ? (high == 0 ? 0 : 0.5) : ($0 - base) / range }
    }

    func slope(at index: Int) -> CGFloat {
        guard levels.count > 1 else { return 0 }
        if index == 0 { return levels[1] - levels[0] }
        if index == levels.count - 1 { return levels[index] - levels[index - 1] }
        let left = levels[index] - levels[index - 1]
        let right = levels[index + 1] - levels[index]
        guard left * right > 0 else { return 0 }
        return 2 * left * right / (left + right)
    }
}
