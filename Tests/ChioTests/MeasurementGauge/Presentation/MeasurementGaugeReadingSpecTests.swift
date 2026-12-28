import Chio
import SwiftTUIRuntime
import Testing

/// Spec tests for readings outside `0...1`. Before the fix, building the gauge
/// ends the process, so a failure here stops the whole test run.
@MainActor
struct MeasurementGaugeReadingSpecTests {
    @Test("A reading past either end is drawn and described as that end")
    func outOfRangeReadings() throws {
        // Three tenths of three tenths: a full scale that floating point puts just above 1.
        let roundedFullScale = (0.1 + 0.2) / 0.3
        #expect(roundedFullScale > 1)

        for (reading, end) in [(roundedFullScale, 1.0), (1.7, 1), (.greatestFiniteMagnitude, 1),
                               (-0.02, 0), (-.leastNonzeroMagnitude, 0), (-.greatestFiniteMagnitude, 0)] {
            for (gauge, reference) in zip(try gauges(position: reading), try gauges(position: end)) {
                let drawn = rendered(gauge), expected = rendered(reference)
                #expect(drawn.rasterSurface == expected.rasterSurface, "\(reading)")
                #expect(labels(drawn) == labels(expected), "\(reading)")
                #expect(labels(drawn).contains { $0.hasPrefix("Measurement position: \(end) of 1.") }, "\(reading)")
            }
        }

        let full = rendered(MeasurementGauge(position: roundedFullScale))
        #expect(full.rasterSurface.lines.first == String(repeating: "▰", count: 20))
        let empty = rendered(MeasurementGauge(position: -0.02))
        #expect(empty.rasterSurface.lines.first == String(repeating: "▱", count: 20))
    }

    @Test("A reading that is not a finite number is drawn and described as missing")
    func nonFiniteReadings() throws {
        for reading in [Double.nan, .signalingNaN, .infinity, -.infinity] {
            for (gauge, reference) in zip(try gauges(position: reading), try gauges(position: nil)) {
                let drawn = rendered(gauge), expected = rendered(reference)
                #expect(drawn.rasterSurface == expected.rasterSurface, "\(reading)")
                #expect(labels(drawn) == labels(expected), "\(reading)")
                #expect(labels(drawn).contains { $0.hasPrefix("Measurement: missing reading.") }, "\(reading)")
            }
        }
    }

    /// One gauge from each public initializer, as a bar and as a dial where it allows both.
    private func gauges(position: Double?) throws -> [MeasurementGauge] {
        let comfort = try MeasurementGauge.TargetBand(lowerBound: 0.45, upperBound: 0.6)
        let mean = try MeasurementGauge.ReferenceMarks([
            MeasurementGauge.ReferenceMark(id: "mean", label: "Mean 20.8 °C", position: 0.52),
        ])
        return [
            MeasurementGauge(position: position, style: .bar),
            MeasurementGauge(position: position, style: .dial),
            MeasurementGauge(position: position, targetBand: comfort),
            MeasurementGauge(position: position, targetBand: comfort, style: .bar),
            MeasurementGauge(position: position, targetBand: comfort, style: .dial),
            MeasurementGauge(position: position, referenceMarks: mean, targetBand: comfort),
        ]
    }

    private func rendered(_ gauge: MeasurementGauge) -> RenderSnapshot {
        DefaultRenderer().render(gauge.style(.default), proposal: ProposedSize(width: 20, height: 6))
    }

    private func labels(_ frame: RenderSnapshot) -> [String] {
        frame.semanticSnapshot.accessibilityNodes.compactMap(\.label)
    }
}
