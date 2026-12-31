import SwiftTUIViews

/// Passive, single-series history drawn by SwiftTUI's braille canvas.
///
/// Samples run oldest to newest at equally spaced positions. `nil` is a missing
/// reading and breaks the line. Readings must be finite. Empty/all-missing input
/// draws nothing; a constant automatic series sits at the vertical midpoint.
/// A single-entry series is placed at the right edge. Fixed scales clip outliers.
///
/// Set a frame to choose the graph's size. Narrow drawings retain first, last,
/// minimum and maximum readings per drawing column within each uninterrupted
/// run. Gaps smaller than a drawing column may become visually indistinguishable,
/// but never introduce connecting segments. Input is scanned on each drawing;
/// applications own retention, sampling, timing, units and thresholds.
@MainActor
public struct Sparkline {
    @Environment(\.chioStyle) private var theme
    private let samples: [Double?]
    private let scale: Scale

    /// Scale configuration is checked when constructing the view.
    public enum Scale {
        case automatic
        /// Both endpoints must be finite, with the lower strictly below the upper.
        case fixed(ClosedRange<Double>)
    }

    public init(_ samples: [Double?], scale: Scale = .automatic) {
        precondition(samples.allSatisfy { $0?.isFinite ?? true }, "Sparkline readings must be finite; use nil for a gap.")
        switch scale {
        case .automatic: break
        case .fixed(let range):
            let hasFiniteLowerBound = range.lowerBound.isFinite
            let hasFiniteUpperBound = range.upperBound.isFinite
            let hasIncreasingBounds = range.lowerBound < range.upperBound
            precondition(hasFiniteLowerBound && hasFiniteUpperBound && hasIncreasingBounds,
                         "Sparkline fixed bounds must be finite and strictly increasing.")
        }
        self.samples = samples
        self.scale = scale
    }

    private var summary: String {
        let readings = samples.compactMap { $0 }
        guard let minimum = readings.min(), let maximum = readings.max() else {
            return "History: no readings, \(samples.count) missing."
        }
        let latest = samples.last.flatMap { $0 }.map { String($0) } ?? "unavailable"
        return "History: \(readings.count) readings, \(samples.count - readings.count) missing. Latest: \(latest). Minimum: \(minimum). Maximum: \(maximum)."
    }
}

extension Sparkline.Scale: Codable {}
extension Sparkline.Scale: Hashable {}
extension Sparkline.Scale: Sendable {}

extension Sparkline: View {
    public var body: some View {
        Canvas(SparklineDrawing(samples: samples, scale: scale), grid: .braille2x4)
            .foregroundStyle(theme.colors.accent)
            .accessibilityLabel(summary)
    }
}

private struct SparklineDrawing {
    let samples: [Double?]
    let scale: Sparkline.Scale
}

extension SparklineDrawing: CanvasDrawing {
    func draw(into context: inout CanvasContext) {
        let columns = context.gridSize.width
        let rows = context.gridSize.height
        guard columns > 0, rows > 0 else { return }

        guard let axis = ValueAxis(scale: scale, readings: samples.lazy.compactMap({ $0 })) else { return }

        let lastColumn = columns - 1
        let subdivisionsX = Double(context.grid.subdivisionsX)
        let subdivisionsY = Double(context.grid.subdivisionsY)
        // Split at gaps using the original indices so missing samples still take up slots.
        for run in samples.indices.split(whereSeparator: { samples[$0] == nil }) {
            let readings = run.compactMap { index in
                samples[index].map { value in
                    let x = samples.count == 1 ? 1 : Double(index) / Double(samples.count - 1)
                    return PlacedReading(x: x, value: value)
                }
            }.thinned(columns: columns)

            let points = readings.map { reading in
                let column = Int(reading.x * Double(lastColumn))
                let row = axis.row(reading.value, rows: rows)
                return Point(x: Double(column) / subdivisionsX, y: Double(row) / subdivisionsY)
            }
            if points.count == 1, let point = points.first {
                context.setPixel(at: point)
            }
            for (start, end) in zip(points, points.dropFirst()) {
                context.line(from: start, to: end)
            }
        }
    }
}
