import SwiftTUIViews

/// Passive, time-proportional history in an explicit application-owned window.
///
/// Connections are linear only within a supplied segment and between adjacent
/// known readings. Equal timestamps can connect vertically. Missing readings
/// and segment boundaries prohibit connections; neither implies outage duration.
/// Window and fixed-scale clipping intersect real lines, without extrapolation.
/// Automatic scale includes visible connections and centers constant geometry.
///
/// Dense runs retain first/last/minimum/maximum per braille drawing column in
/// source order. Subcolumn interruptions may not be visually distinguishable.
/// Canvas allocation is limited to 512 columns by 64 rows; native line work is
/// limited to 262,144 grid samples per drawing. Exceeding either bound replaces
/// the entire chart with an unavailable message. Sampling, retention, navigation,
/// captions, units and interpretation remain application responsibilities.
@MainActor
public struct HistoryChart {
    @Environment(\.chioStyle) private var theme
    private let series: HistorySeries
    private let window: HistoryInterval
    private let scale: Sparkline.Scale

    public init(_ series: HistorySeries, window: HistoryInterval, scale: Sparkline.Scale = .automatic) {
        switch scale {
        case .automatic: break
        case .fixed(let range):
            let hasFiniteLowerBound = range.lowerBound.isFinite
            let hasFiniteUpperBound = range.upperBound.isFinite
            let hasIncreasingBounds = range.lowerBound < range.upperBound
            precondition(hasFiniteLowerBound && hasFiniteUpperBound && hasIncreasingBounds,
                         "HistoryChart fixed bounds must be finite and strictly increasing.")
        }
        self.series = series
        self.window = window
        self.scale = scale
    }

    private var summary: String {
        let observations = series.segments.flatMap { $0 }.filter { window.range.contains($0.offset) }
        let readings = observations.compactMap(\.value)
        let counts = "History in window: \(readings.count) readings, \(observations.count - readings.count) missing observations."
        guard let minimum = readings.min(), let maximum = readings.max() else { return counts }
        return "\(counts) Minimum: \(minimum). Maximum: \(maximum)."
    }
}

extension HistoryChart: View {
    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let isWithinColumnLimit = size.width <= HistoryPlot.maximumColumns
            let isWithinRowLimit = size.height <= HistoryPlot.maximumRows
            if isWithinColumnLimit && isWithinRowLimit {
                let plot = HistoryPlot(series: series, window: window, scale: scale, size: size)
                switch plot.content {
                case .drawing(let strokes):
                    Canvas(HistoryDrawing(strokes: strokes), grid: .braille2x4)
                        .frame(width: size.width, height: size.height)
                        .accessibilityLabel(summary)
                case .unavailable:
                    Text("History unavailable: drawing limit exceeded.")
                        .accessibilityLabel("History unavailable: drawing limit exceeded.")
                }
            } else {
                Text("History unavailable: allocation limit exceeded.")
                    .accessibilityLabel("History unavailable: allocation limit exceeded.")
            }
        }
        .foregroundStyle(theme.colors.accent)
    }
}

/// Prepare the whole plot before painting so a history over the work limit draws no partial lines.
private struct HistoryPlot {
    static let maximumColumns = 512
    static let maximumRows = 64
    static let maximumDrawingWork = 262_144

    enum Content {
        case drawing([HistoryDrawing.Stroke])
        case unavailable
    }

    let content: Content

    init(series: HistorySeries, window: HistoryInterval, scale: Sparkline.Scale, size: CellSize) {
        guard size.width > 0, size.height > 0 else {
            content = .drawing([])
            return
        }

        let windowStart = window.range.lowerBound
        let windowEnd = window.range.upperBound
        let duration = (windowEnd - windowStart).seconds
        func crossing(
            _ edge: Duration, x: Double, in run: ArraySlice<HistorySeries.Sample>, at rightIndex: Int
        ) -> PlacedReading? {
            guard rightIndex > run.startIndex, rightIndex < run.endIndex else { return nil }
            let left = run[rightIndex - 1]
            let right = run[rightIndex]
            guard left.offset < edge, edge < right.offset,
                  let leftValue = left.value, let rightValue = right.value else { return nil }
            let fraction = (edge - left.offset).seconds / (right.offset - left.offset).seconds
            return PlacedReading(x: x, value: leftValue.interpolated(to: rightValue, fraction: fraction))
        }

        let runs = series.segments.flatMap { segment in
            segment.split(whereSeparator: { $0.value == nil }).compactMap { run -> [PlacedReading]? in
                let samples = run.drop(while: { $0.offset < windowStart }).prefix { $0.offset <= windowEnd }
                // A line can cross a window edge even when neither sample is inside.
                let entry = crossing(windowStart, x: 0, in: run, at: samples.startIndex)
                let readings = samples.map { sample in
                    sample.value.map { PlacedReading(x: (sample.offset - windowStart).seconds / duration, value: $0) }
                }
                let exit = crossing(windowEnd, x: 1, in: run, at: samples.endIndex)
                let visible = ([entry] + readings + [exit]).compactMap { $0 }
                return visible.isEmpty ? nil : visible
            }
        }

        guard let axis = ValueAxis(scale: scale, readings: runs.lazy.joined().map(\.value)) else {
            content = .drawing([])
            return
        }

        let columns = size.width * 2
        let rows = size.height * 4
        let lastColumn = columns - 1
        func dot(_ reading: PlacedReading) -> CellPoint {
            let column = min(lastColumn, max(0, Int((reading.x * Double(lastColumn)).rounded())))
            return CellPoint(x: column, y: axis.row(reading.value, rows: rows))
        }

        let strokes = runs.flatMap { run in
            let readings = run.thinned(columns: columns)
            // Each reading joins the next. A lone one joins itself, so it still paints one dot.
            let nextReadings = readings.count == 1 ? readings[...] : readings.dropFirst()
            return zip(readings, nextReadings).compactMap { start, end -> HistoryDrawing.Stroke? in
                let isEntirelyBelow = start.value < axis.lower && end.value < axis.lower
                let isEntirelyAbove = start.value > axis.upper && end.value > axis.upper
                guard !isEntirelyBelow && !isEntirelyAbove else { return nil }

                func clipped(_ reading: PlacedReading) -> PlacedReading {
                    let value = min(axis.upper, max(axis.lower, reading.value))
                    guard value != reading.value else { return reading }
                    // Move along this line to the bound before rounding either coordinate.
                    let fraction = value.position(from: start.value, to: end.value)
                    return PlacedReading(x: start.x + (end.x - start.x) * fraction, value: value)
                }
                return HistoryDrawing.Stroke(start: dot(clipped(start)), end: dot(clipped(end)))
            }
        }
        // SwiftTUI visits one dot for each step along the longer side, plus the first dot.
        let work = strokes.reduce(0) { total, stroke in
            let width = abs(stroke.end.x - stroke.start.x)
            let height = abs(stroke.end.y - stroke.start.y)
            return total + max(width, height) + 1
        }
        content = work <= Self.maximumDrawingWork ? .drawing(strokes) : .unavailable
    }
}

private struct HistoryDrawing {
    struct Stroke {
        let start: CellPoint
        let end: CellPoint
    }

    let strokes: [Stroke]
}

extension HistoryDrawing: CanvasDrawing {
    func draw(into context: inout CanvasContext) {
        for stroke in strokes {
            let start = Point(x: Double(stroke.start.x) / 2, y: Double(stroke.start.y) / 4)
            let end = Point(x: Double(stroke.end.x) / 2, y: Double(stroke.end.y) / 4)
            context.line(from: start, to: end)
        }
    }
}

extension HistoryDrawing.Stroke: Equatable {}
extension HistoryDrawing.Stroke: Sendable {}
