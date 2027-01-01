import Foundation

/// The samples in a window, squeezed into dot columns, with a summary of the whole window.
struct WaveformColumns {
    /// The lowest and highest values that one column draws.
    struct Span {
        let minimum: Double
        let maximum: Double
    }
    /// A column with nothing to draw is `nil`.
    let columns: [Span?]
    let minimum: Double?
    let maximum: Double?
    let knownCount: Int
    let gapCount: Int

    init(samples: WaveformSamples, window: HistoryInterval, count: Int) {
        let values = samples.values
        let start = (window.range.lowerBound - samples.start).seconds
        let end = (window.range.upperBound - samples.start).seconds
        let duration = (window.range.upperBound - window.range.lowerBound).seconds

        // A place across the window, counted in samples: 2.5 is halfway between samples 2 and 3.
        func position(_ fraction: Double) -> Double { (start + fraction * duration) * samples.rate }
        // The first sample at or after a position. A window can lie far outside the recording.
        func sampleIndex(from position: Double) -> Int {
            if position <= 0 { return 0 }
            if position >= Double(values.count) { return values.count }
            return Int(position.rounded(.up))
        }

        // The window includes a sample exactly on its end, so look from just past the end for
        // the first sample that is outside.
        let firstVisible = sampleIndex(from: position(0))
        let firstOutside = sampleIndex(from: (end * samples.rate).nextUp)
        let visible = firstVisible..<max(firstVisible, firstOutside)

        columns = (0..<max(0, count)).map { column in
            // A column has the samples from its left edge up to its right edge, so each sample
            // is in one column. The last column also has the one on the window's end.
            let left = position(Double(column) / Double(count))
            let right = position(Double(column + 1) / Double(count))
            let first = max(visible.lowerBound, sampleIndex(from: left))
            let limit = column == count - 1 ? visible.upperBound : min(visible.upperBound, sampleIndex(from: right))
            if first < limit { return Span(values[first..<limit]) }

            // No sample falls in this column. Between two visible samples, draw the part of
            // the line that joins them.
            let lastVisible = Double(visible.upperBound - 1)
            guard left >= Double(visible.lowerBound), left < lastVisible, right <= lastVisible else { return nil }
            let index = Int(left)
            guard let sample = values[index], let nextSample = values[index + 1] else { return nil }
            let leftValue = sample.interpolated(to: nextSample, fraction: left - Double(index))
            let rightValue = sample.interpolated(to: nextSample, fraction: right - Double(index))
            return Span(minimum: min(leftValue, rightValue), maximum: max(leftValue, rightValue))
        }

        // Joined lines stay between their samples, so the columns hold the lowest and highest
        // sample. With no columns, look at the samples themselves.
        let spans = columns.isEmpty ? [Span(values[visible])] : columns
        minimum = spans.compactMap { $0?.minimum }.min()
        maximum = spans.compactMap { $0?.maximum }.max()
        knownCount = values[visible].count { $0 != nil }
        // A gap can be many samples long. Count the sample that starts each one.
        gapCount = visible.count { values[$0] == nil && ($0 == visible.lowerBound || values[$0 - 1] != nil) }
    }
}

extension WaveformColumns.Span {
    /// The span of the known samples, or `nil` when they are all gaps.
    init?(_ samples: ArraySlice<Double?>) {
        let extremes = samples.reduce(into: (lowest: Double.infinity, highest: -Double.infinity)) { extremes, sample in
            guard let sample else { return }
            extremes.lowest = min(extremes.lowest, sample)
            extremes.highest = max(extremes.highest, sample)
        }
        // Samples are finite, so infinity means that there were none.
        guard extremes.lowest.isFinite else { return nil }
        minimum = extremes.lowest
        maximum = extremes.highest
    }
}

extension WaveformColumns.Span: Equatable {}
extension WaveformColumns.Span: Sendable {}
