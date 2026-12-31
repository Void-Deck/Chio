extension ValueAxis {
    /// The fixed scale, or one that just fits the readings. Nothing to fit means no axis.
    init?(scale: Sparkline.Scale, readings: some Collection<Double>) {
        switch scale {
        case .fixed(let bounds):
            self.init(lower: bounds.lowerBound, upper: bounds.upperBound)
        case .automatic:
            guard let minimum = readings.min(), let maximum = readings.max() else { return nil }
            self.init(lower: minimum, upper: maximum)
        }
    }
}
