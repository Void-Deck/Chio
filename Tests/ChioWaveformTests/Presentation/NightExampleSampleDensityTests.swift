@testable import WaveformExample
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

@MainActor
@Suite(.serialized)
struct NightExampleSampleDensityTests {
    private static let maximumSampleColumns = 30 * 25 + 1

    @Test("The shortest window stays within its sample count during a pan")
    func shortestWindowDoesNotExceedSampleCount() throws {
        let night = SyntheticNight.synthetic()
        let window = NightWindow(start: 7140, length: .thirtySeconds)
        // This viewport can fit more braille dot columns than the window has samples.
        let harness = try RunLoopTestHarness(size: CellSize(width: 480, height: 34)) {
            NightExampleView(night: night, window: window, appearance: .default, compare: false)
        }
        defer { harness.shutdown() }

        for _ in 0..<120 {
            guard try harness.advanceToNextWake() else { break }
        }
        try #require(harness.nextWake == nil, "The scene did not come to rest before the pan")
        let before = try checkedFlowRaster(lines: harness.lines, cells: harness.frame.cells, frame: "before the pan")

        try harness.press(KeyPress(.arrowRight))
        _ = try checkedFlowRaster(lines: harness.lines, cells: harness.frame.cells, frame: "on the key frame")

        var flowRasters: [[[Character]]] = []
        for wake in 1...120 {
            guard try harness.advanceToNextWake() else { break }
            let raster = try checkedFlowRaster(lines: harness.lines, cells: harness.frame.cells, frame: "at wake \(wake)")
            flowRasters.append(raster)
        }

        try #require(harness.nextWake == nil, "The scene did not come to rest after the pan")
        let after = try #require(flowRasters.last, "The pan scheduled no frames")
        #expect(after != before, "The pan must change the flow trace")
        #expect(flowRasters.dropLast().contains { $0 != before && $0 != after },
                "The pan must draw an intermediate flow trace distinct from both endpoints")
    }

    private func checkedFlowRaster(lines: [String], cells: [[RasterCell]], frame: String) throws -> [[Character]] {
        let events = try #require(lines.firstIndex { $0.contains("Events ·") || $0.contains("no events") })
        let pressureTitle = try #require(lines.firstIndex { $0.contains("Pressure ·") })
        let flow = try plotRaster(after: events, lines: lines, cells: cells)
        let pressure = try plotRaster(after: pressureTitle, lines: lines, cells: cells)
        try checkSampleColumns(flow, plot: "Flow", frame: frame)
        try checkSampleColumns(pressure, plot: "Pressure", frame: frame)
        return flow
    }

    private func plotRaster(after heading: Int, lines: [String], cells: [[RasterCell]]) throws -> [[Character]] {
        let bottom = try #require(lines.indices.first { $0 > heading && lines[$0].hasPrefix("╰") })
        try #require(bottom <= cells.count)
        // Exclude the left border, inset, axis labels and separator, and the right inset and border.
        return cells[(heading + 1)..<bottom].map { row in
            row.dropFirst(7).dropLast(2).map(\.character)
        }
    }

    private func checkSampleColumns(_ raster: [[Character]], plot: String, frame: String) throws {
        var columns: Set<Int> = []
        for row in raster {
            for (column, character) in row.enumerated() {
                guard let scalar = character.unicodeScalars.first,
                      (0x2801...0x28FF).contains(scalar.value) else { continue }
                let dots = scalar.value - 0x2800
                // Unicode braille dots 1, 2, 3 and 7 are left of dots 4, 5, 6 and 8.
                if dots & 0x47 != 0 { columns.insert(2 * column) }
                if dots & 0xB8 != 0 { columns.insert(2 * column + 1) }
            }
        }
        let first = try #require(columns.min(), "\(plot) has no trace \(frame)")
        let last = try #require(columns.max())
        let span = last - first + 1
        #expect(span <= Self.maximumSampleColumns, "\(plot) spans \(span) dot columns \(frame)")
    }
}
