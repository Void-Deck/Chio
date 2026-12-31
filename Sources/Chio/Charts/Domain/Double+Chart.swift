extension Double {
    /// How far this value lies on the way from start to end: 0 at the start and 1 at the end.
    func position(from start: Double, to end: Double) -> Double {
        let span = end - start
        if span.isFinite { return (self - start) / span }
        // Halve only to avoid overflow. The smallest finite steps round to zero when halved.
        return (self / 2 - start / 2) / (end / 2 - start / 2)
    }

    /// The value part of the way to another, never outside the pair.
    func interpolated(to end: Double, fraction: Double) -> Double {
        // Rounding can carry the blend just past either value, so hold it between them.
        let blend = self * (1 - fraction) + end * fraction
        return min(max(self, end), max(min(self, end), blend))
    }
}
