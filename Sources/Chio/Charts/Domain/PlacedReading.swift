/// A reading placed across a plot: 0 is its left edge and 1 its right.
struct PlacedReading {
    let x: Double
    let value: Double
}

extension PlacedReading: Equatable {}
extension PlacedReading: Sendable {}
