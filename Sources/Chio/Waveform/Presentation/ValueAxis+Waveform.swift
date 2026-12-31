/// Resolves the scale from the samples visible in the window.
extension ValueAxis {
    init(scale: WaveformScale, mode: WaveformMode, columns: WaveformColumns) {
        switch scale.rule {
        case .fixed(let lower, let upper):
            self.init(lower: lower, upper: upper)
        case .automatic(let padding):
            // Padding stops at the finite edges so the axis stays in sample units.
            let minimum = ((columns.minimum ?? 0) - padding).rounded(.down)
            let maximum = ((columns.maximum ?? 0) + padding).rounded(.up)
            let lower = max(-Double.greatestFiniteMagnitude, minimum)
            let upper = min(Double.greatestFiniteMagnitude, maximum)
            let bounds = switch mode {
            case .bipolar: min(0, lower)...max(0, upper)
            case .magnitude: lower...upper
            }

            // Give a constant window room on both sides when those steps fit.
            if bounds.lowerBound == bounds.upperBound {
                self.init(lower: bounds.lowerBound - 1, upper: bounds.upperBound + 1)
            } else {
                self.init(lower: bounds.lowerBound, upper: bounds.upperBound)
            }
        }
    }
}
