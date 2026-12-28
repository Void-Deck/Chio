@testable import Chio
import SwiftTUIRuntime
import Testing

/// Supplementary implementer tests; independent contract tests are authored separately.
@MainActor
struct WaveformRenderingTests {
    @Test func arithmeticReductionPreservesExtremaAndGaps() throws {
        let samples = try WaveformSamples(start: .zero, rate: 1, values: [1, 9, nil, nil, -3, 2])
        let window = try HistoryInterval(start: .zero, end: .seconds(5))
        let reduced = WaveformColumns(samples: samples, window: window, count: 3)
        #expect(reduced.columns == [WaveformColumns.Span(minimum: 1, maximum: 9), nil, WaveformColumns.Span(minimum: -3, maximum: 2)])
        #expect(reduced.knownCount == 4)
        #expect(reduced.gapCount == 1)
    }

    @Test func interpolationDoesNotCrossGapsOrWindowEdges() throws {
        let samples = try WaveformSamples(start: .zero, rate: 1, values: [0, 8, nil, 4])
        let window = try HistoryInterval(start: .zero, end: .seconds(3))
        let reduced = WaveformColumns(samples: samples, window: window, count: 12)
        #expect(reduced.columns[1] == WaveformColumns.Span(minimum: 2, maximum: 4))
        #expect(reduced.columns[5] == nil)
        let cropped = try HistoryInterval(start: .milliseconds(250), end: .milliseconds(750))
        #expect(WaveformColumns(samples: samples, window: cropped, count: 2).columns.allSatisfy { $0 == nil })
    }

    @Test func eventMarkersMergeSeverity() throws {
        let events = try WaveformEvent.Tone.allCases.map {
            try WaveformEvent(start: .seconds(1), duration: .seconds(1), label: "long", tone: $0)
        }
        let window = try HistoryInterval(start: .zero, end: .seconds(10))
        let row = WaveformEventRow(events: events, window: window, width: 3)
        #expect(row.glyphs[0].character == "▾")
        #expect(row.glyphs[0].tone == .error)
    }

    @Test func wideEventLabelLeavesItsNeighborOneCell() throws {
        let samples = try WaveformSamples(start: .zero, rate: 1, values: [0])
        let window = try HistoryInterval(start: .zero, end: .seconds(14))
        let scale = try WaveformScale.fixed(lower: -1, upper: 1)
        let events = [
            try WaveformEvent(start: .zero, duration: .seconds(1), label: "睡眠時無呼吸", tone: .warning),
            try WaveformEvent(start: .seconds(13), duration: .seconds(1), label: "X", tone: .error)
        ]
        let raster = DefaultRenderer().render(
            Waveform(samples, window: window, scale: scale, mode: .bipolar, events: events)
                .frame(width: 14, height: 2),
            proposal: ProposedSize(width: 14, height: 2)
        ).rasterSurface
        let row = try #require(raster.cells.first)
        #expect(row.enumerated().filter { $0.element.spanWidth == 2 }.map(\.offset) == [0, 2, 4, 6, 8, 10])
        #expect(row.filter { $0.spanWidth == 2 }.map(\.character) == Array("睡眠時無呼吸"))
        #expect(row[12].character == " ")
        #expect(row[13].character == "X")
    }

    @Test func rendersFullSyntheticNight() throws {
        let values: [Double?] = (0..<720_000).map { index in index == 360_000 ? 40 : Double(index % 20) - 10 }
        let samples = try WaveformSamples(start: .zero, rate: 25, values: values)
        let window = try HistoryInterval(start: .zero, end: .seconds(28_800))
        let scale = try WaveformScale.fixed(lower: -40, upper: 40)
        let snapshot = DefaultRenderer().render(
            Waveform(samples, window: window, scale: scale, mode: .bipolar).frame(width: 100, height: 10),
            proposal: ProposedSize(width: 100, height: 10))
        #expect(snapshot.rasterSurface.lines.contains { $0.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) } })
        #expect(snapshot.semanticSnapshot.accessibilityNodes.contains {
            $0.label == "Waveform: 720000 known samples, 0 gaps in window. Minimum: -10.0. Maximum: 40.0. Events: 0."
        })
    }

    @Test func extremeRateAndBoundsRemainDrawable() throws {
        let samples = try WaveformSamples(start: .zero, rate: Double.greatestFiniteMagnitude, values: [-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude])
        let window = try HistoryInterval(start: .zero, end: .seconds(1))
        let columns = WaveformColumns(samples: samples, window: window, count: 4)
        #expect(columns.columns[0] == WaveformColumns.Span(minimum: -Double.greatestFiniteMagnitude, maximum: Double.greatestFiniteMagnitude))
        let scale = try WaveformScale.fixed(lower: -Double.greatestFiniteMagnitude, upper: Double.greatestFiniteMagnitude)
        let bounds = WaveformBounds(scale: scale, mode: .bipolar, columns: columns)
        #expect(bounds.row(0, height: 8) == 4)
        #expect(bounds.row(Double.greatestFiniteMagnitude, height: 8) == 0)
        let positive = try WaveformSamples(start: .zero, rate: 1, values: [Double.greatestFiniteMagnitude])
        let constant = WaveformColumns(samples: positive, window: window, count: 4)
        let padded = try WaveformScale.automatic(padding: Double.greatestFiniteMagnitude)
        #expect(WaveformBounds(scale: padded, mode: .magnitude, columns: constant).row(Double.greatestFiniteMagnitude, height: 8) == 4)
        let outside = try HistoryInterval(start: .seconds(1), end: .seconds(2))
        #expect(WaveformColumns(samples: samples, window: outside, count: 4).columns.allSatisfy { $0 == nil })
    }

    @Test func maximumSeriesUsesBoundedColumnStorage() throws {
        let samples = try WaveformSamples(start: .zero, rate: 100, values: Array(repeating: 3, count: WaveformSamples.maximumCount))
        let window = try HistoryInterval(start: .zero, end: .seconds(28_800))
        let reduced = WaveformColumns(samples: samples, window: window, count: 1_024)
        #expect(reduced.columns.count == 1_024)
        #expect(reduced.knownCount == WaveformSamples.maximumCount)
        #expect(reduced.columns[0] == WaveformColumns.Span(minimum: 3, maximum: 3))
    }

    @Test func maximumSeriesRendersExactSummary() throws {
        let samples = try WaveformSamples(start: .zero, rate: 100, values: Array(repeating: 3, count: WaveformSamples.maximumCount))
        let window = try HistoryInterval(start: .zero, end: .seconds(28_800))
        let scale = try WaveformScale.fixed(lower: 0, upper: 4)
        let snapshot = DefaultRenderer().render(
            Waveform(samples, window: window, scale: scale, mode: .magnitude).frame(width: 512, height: 8),
            proposal: ProposedSize(width: 512, height: 8))
        #expect(snapshot.semanticSnapshot.accessibilityNodes.contains {
            $0.label == "Waveform: 2097152 known samples, 0 gaps in window. Minimum: 3.0. Maximum: 3.0. Events: 0."
        })
        #expect(snapshot.rasterSurface.lines.contains { $0.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) } })
    }

    @Test func longEventBeforeNanosecondWindowRendersAtLeftEdge() throws {
        let windowStart = Duration.seconds(10_000_000_000)
        let window = try HistoryInterval(start: windowStart, end: windowStart + .nanoseconds(1))
        let samples = try WaveformSamples(start: windowStart, rate: 1, values: [3])
        let event = try WaveformEvent(start: .zero, duration: .seconds(20_000_000_000), label: "long", tone: .warning)
        let scale = try WaveformScale.fixed(lower: 0, upper: 4)
        let snapshot = DefaultRenderer().render(
            Waveform(samples, window: window, scale: scale, mode: .magnitude, events: [event]).frame(width: 20, height: 4),
            proposal: ProposedSize(width: 20, height: 4))
        #expect(snapshot.rasterSurface.lines.first?.hasPrefix("long") == true)
        #expect(snapshot.semanticSnapshot.accessibilityNodes.contains {
            $0.label == "Waveform: 1 known samples, 0 gaps in window. Minimum: 3.0. Maximum: 3.0. Events: 1 (long)."
        })
    }

}
