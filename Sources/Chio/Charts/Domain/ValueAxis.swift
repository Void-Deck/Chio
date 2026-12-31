/// The vertical scale a chart draws on.
struct ValueAxis {
    let lower: Double
    let upper: Double

    /// The dot row for a value, counting down from the top.
    func row(_ value: Double, rows: Int) -> Int {
        let position = if lower == upper {
            // A flat line has no height to compare, so it sits in the middle.
            0.5
        } else {
            min(upper, max(lower, value)).position(from: upper, to: lower)
        }
        return Int((position * Double(rows - 1)).rounded())
    }
}

extension ValueAxis: Equatable {}
extension ValueAxis: Sendable {}
