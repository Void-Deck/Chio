import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addInstruments() throws {
        #if CHIO_PERF_MISSING_Waveform
        skip("Waveform")
        #else
        for count in [3_000, 720_000, 2_097_152] {
            let samples = try WaveformSamples(start: .zero, rate: 25, values: readings(count))
            let window = try HistoryInterval(start: .zero, end: .milliseconds(Int64(count) * 40))
            let scale = try WaveformScale.fixed(lower: -1, upper: 1)
            for width in [100, 512] {
                scenarios.append(PerfScenario("waveform-\(count)x\(width)", covers: ["Waveform"], width: width,
                                              initialContent: containsBrailleDrawing) {
                    Waveform(samples, window: window, scale: scale, mode: .bipolar)
                        .frame(width: width, height: 12)
                        .style(.btop)
                })
            }
        }
        #endif
        #if CHIO_PERF_MISSING_HistoryChart
        skip("HistoryChart")
        #else
        for count in [120, 2_048, 16_384] {
            let samples = try readings(count).enumerated().map {
                try HistorySeries.Sample(offset: .milliseconds(Int64($0.offset) * 40), value: $0.element)
            }
            let history = try HistorySeries(samples: samples)
            let window = try HistoryInterval(start: .zero, end: .milliseconds(Int64(count) * 40))
            scenarios.append(PerfScenario("history-chart-\(count)", covers: ["HistoryChart"],
                                          initialContent: containsBrailleDrawing) {
                HistoryChart(history, window: window, scale: .fixed(-1...1))
                    .frame(width: 100, height: 12)
                    .style(.btop)
            })
        }
        #endif
        #if CHIO_PERF_MISSING_Sparkline
        skip("Sparkline")
        #else
        for count in [120, 4_096, 65_536] {
            let samples = readings(count)
            scenarios.append(PerfScenario("sparkline-\(count)", covers: ["Sparkline"],
                                          initialContent: containsBrailleDrawing) {
                Sparkline(samples).frame(width: 80, height: 4).style(.btop)
            })
        }
        #endif
        try addDisplays()
    }

    private mutating func addDisplays() throws {
        #if CHIO_PERF_MISSING_DotMatrix
        skip("DotMatrix and DotMatrixStyle")
        #else
        for (columns, rows) in [(16, 8), (96, 32), (512, 512)] {
            let image = (0..<rows).map { y in
                (0..<columns).map { x in
                    SIMD4<Float>(0.25, 0.75, 1, Float((x + y) % 13) / 12)
                }
            }
            let frame = try DotMatrixFrame(matrix: image)
            let dotStyle = try DotMatrixStyle(shape: .square, horizontalGap: 0, verticalGap: 0)
            scenarios.append(PerfScenario("dot-matrix-\(columns)x\(rows)",
                                          covers: ["DotMatrix", "DotMatrixStyle"],
                                          width: max(80, columns), height: max(24, rows),
                                          initialContent: { lines in lines.contains { $0.contains("■") } }) {
                DotMatrix(frame: frame, label: "Synthetic matrix").dotMatrixStyle(dotStyle).style(.btop)
            })
        }
        #endif
        #if CHIO_PERF_MISSING_MeasurementGauge
        skip("MeasurementGauge")
        #else
        let target = try MeasurementGauge.TargetBand(lowerBound: 0.45, upperBound: 0.6)
        let marks = try MeasurementGauge.ReferenceMarks([
            MeasurementGauge.ReferenceMark(id: "low", label: "Low reference", position: 0.2),
            MeasurementGauge.ReferenceMark(id: "high", label: "High reference", position: 0.8),
        ])
        for width in [20, 100, 512] {
            scenarios.append(PerfScenario("gauge-bar-\(width)", covers: ["MeasurementGauge"], width: width) {
                MeasurementGauge(position: 0.53, referenceMarks: marks, targetBand: target)
                    .frame(width: width)
                    .style(.btop)
            })
        }
        scenarios.append(PerfScenario("gauge-dial", covers: ["MeasurementGauge"],
                                      keys: [KeyPress(.return)], interaction: "Return to update reading",
                                      expected: "Reading 0.8", initialContent: containsBrailleDrawing) {
            GaugeScene(target: target).style(.btop)
        })
        #endif
        #if CHIO_PERF_MISSING_InstrumentReadout
        skip("InstrumentReadout and ChioInstrumentLabeledContentStyle")
        #else
        for count in [4, 12, 32] {
            let text = String(repeating: "8", count: count)
            scenarios.append(PerfScenario("instrument-readout-\(count)",
                                          covers: ["InstrumentReadout", "ChioInstrumentLabeledContentStyle"],
                                          width: 180) {
                LabeledContent("Reading") { InstrumentReadout(text) }
                    .labeledContentStyle(.instrument)
                    .style(.btop)
            })
        }
        scenarios.append(PerfScenario("instrument-readout-plain", covers: ["InstrumentReadout"]) {
            InstrumentReadout("Unavailable", style: .plain).style(.btop)
        })
        #endif
    }

    private func readings(_ count: Int) -> [Double?] {
        (0..<count).map { index in
            index.isMultiple(of: 97) ? nil : Double(index % 101 - 50) / 50
        }
    }
}

#if !CHIO_PERF_MISSING_MeasurementGauge
private struct GaugeScene: View {
    let target: MeasurementGauge.TargetBand
    @State private var position = 0.2

    var body: some View {
        VStack {
            Button("Update reading") { position = 0.8 }
            MeasurementGauge(position: position, targetBand: target, style: .dial)
            Text(position > 0.5 ? "Reading 0.8" : "Reading 0.2")
        }
    }
}
#endif
