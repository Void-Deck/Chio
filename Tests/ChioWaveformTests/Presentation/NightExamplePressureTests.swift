import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing
@testable import WaveformExample

/// Supplementary checks of pressure presentation on SwiftTUI's virtual clock.
@MainActor
@Suite(.serialized)
struct NightExamplePressureTests {
    private let night = SyntheticNight.synthetic()
    private let size = CellSize(width: 120, height: 34)
    private let maskOffNotice = "Mask off · no known pressure samples"

    @Test func pressureScaleMatchesAxisOnPanKeyFrame() throws {
        let start = NightWindow(start: 0, length: .hour)
        let harness = try example(in: start)
        defer { harness.shutdown() }
        let rows = try pressureRows(in: harness.lines)
        // At 120 columns, the plot occupies columns 7 through 117 inside the box.
        let columns = 7..<(size.width - 2)
        let original = harness.frame.cells[rows].map { $0[columns].map(\.character) }
        #expect(harness.lines[rows.upperBound - 1].hasPrefix("│  8 "))

        try harness.press(KeyPress(.arrowRight))
        #expect(harness.lines[1].hasPrefix("22:46–23:46 · 1h"))
        #expect(harness.lines[rows.lowerBound].hasPrefix("│  15 "))
        #expect(harness.lines[rows.upperBound - 1].hasPrefix("│  10 "))

        let plotSize = CellSize(width: columns.count, height: rows.count)
        let samples = try night.waveformPressure.get()
        let initialInterval = try HistoryInterval(start: .zero, end: .seconds(3_600))
        let scale = try WaveformScale.fixed(lower: 10, upper: 15)
        let reference = try RunLoopTestHarness(size: plotSize) {
            Waveform(samples, window: initialInterval, scale: scale, mode: .magnitude)
        }
        defer { reference.shutdown() }
        let expected = reference.frame.cells.map { $0.map(\.character) }
        #expect(expected != original, "The new scale must visibly change the original trace")
        #expect(harness.frame.cells[rows].map { $0[columns].map(\.character) } == expected)
    }

    @Test func maskOffNoticeWaitsForPressureGlide() throws {
        let harness = try example(in: NightWindow(start: 14_370, length: .twoMinutes))
        defer { harness.shutdown() }
        let rows = try pressureRows(in: harness.lines)
        #expect(hasPressureTrace(in: harness.lines[rows]))

        try harness.press(KeyPress(.arrowRight))
        #expect(harness.lines[1].hasPrefix("02:31:00–02:33:00 · 2m"))
        #expect(hasPressureTrace(in: harness.lines[rows]))
        for _ in 0..<16 {
            guard harness.nextWake != nil else { break }
            #expect(!harness.lines.contains { $0.contains(maskOffNotice) })
            try harness.advanceToNextWake()
        }
        #expect(harness.nextWake == nil)
        #expect(!hasPressureTrace(in: harness.lines[rows]))
        #expect(harness.lines.contains { $0.contains(maskOffNotice) })
    }

    private func example(in window: NightWindow) throws -> RunLoopTestHarness<NightExampleView> {
        try RunLoopTestHarness(size: size) {
            NightExampleView(night: night, window: window, appearance: .default, compare: false)
        }
    }

    private func pressureRows(in lines: [String]) throws -> Range<Int> {
        let heading = try #require(lines.firstIndex { $0.contains("Pressure · cmH₂O") })
        let bottom = try #require(lines.indices.first { $0 > heading && lines[$0].hasPrefix("╰") })
        return (heading + 2)..<bottom
    }

    private func hasPressureTrace(in lines: ArraySlice<String>) -> Bool {
        lines.contains { line in
            line.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
        }
    }
}
