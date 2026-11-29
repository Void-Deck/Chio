import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addInstruments() throws {
        let sampleCounts = [3_000, 720_000, 2_097_152]
        let waveformWidths = [100, 512]
        #if CHIO_PERF_MISSING_Waveform
        skip("Waveform", scenarioIDs: sampleCounts.flatMap { count in
            waveformWidths.map { "waveform-\(count)x\($0)" }
        })
        #else
        for count in sampleCounts {
            let samples = try WaveformSamples(start: .zero, rate: 25, values: readings(count))
            let window = try HistoryInterval(start: .zero, end: .milliseconds(Int64(count) * 40))
            let scale = try WaveformScale.fixed(lower: -1, upper: 1)
            for width in waveformWidths {
                scenarios.append(PerfScenario("waveform-\(count)x\(width)", covers: ["Waveform"], width: width,
                                              initialContent: containsBrailleDrawing) {
                    Waveform(samples, window: window, scale: scale, mode: .bipolar)
                        .frame(width: width, height: 12)
                        .style(.btop)
                })
            }
        }
        #endif
        let historyWorkloads = [120, 2_048, 16_384].map { (id: "history-chart-\($0)", count: $0) }
        #if CHIO_PERF_MISSING_HistoryChart
        skip("HistoryChart", scenarioIDs: historyWorkloads.map(\.id))
        #else
        for (id, count) in historyWorkloads {
            let samples = try readings(count).enumerated().map {
                try HistorySeries.Sample(offset: .milliseconds(Int64($0.offset) * 40), value: $0.element)
            }
            let history = try HistorySeries(samples: samples)
            let window = try HistoryInterval(start: .zero, end: .milliseconds(Int64(count) * 40))
            scenarios.append(PerfScenario(id, covers: ["HistoryChart"],
                                          initialContent: containsBrailleDrawing) {
                HistoryChart(history, window: window, scale: .fixed(-1...1))
                    .frame(width: 100, height: 12)
                    .style(.btop)
            })
        }
        #endif
        let sparklineWorkloads = [120, 4_096, 65_536].map { (id: "sparkline-\($0)", count: $0) }
        #if CHIO_PERF_MISSING_Sparkline
        skip("Sparkline", scenarioIDs: sparklineWorkloads.map(\.id))
        #else
        for (id, count) in sparklineWorkloads {
            let samples = readings(count)
            scenarios.append(PerfScenario(id, covers: ["Sparkline"],
                                          initialContent: containsBrailleDrawing) {
                Sparkline(samples).frame(width: 80, height: 4).style(.btop)
            })
        }
        #endif
        try addDisplays()
    }

    private mutating func addDisplays() throws {
        let matrixWorkloads = [(16, 8), (96, 32), (512, 512)].map { (id: "dot-matrix-\($0)x\($1)", columns: $0, rows: $1) }
        #if CHIO_PERF_MISSING_DotMatrix
        skip("DotMatrix and DotMatrixStyle", scenarioIDs: matrixWorkloads.map(\.id))
        #else
        for (id, columns, rows) in matrixWorkloads {
            let image = (0..<rows).map { y in
                (0..<columns).map { x in
                    SIMD4<Float>(0.25, 0.75, 1, Float((x + y) % 13) / 12)
                }
            }
            let frame = try DotMatrixFrame(matrix: image)
            let dotStyle = try DotMatrixStyle(shape: .square, horizontalGap: 0, verticalGap: 0)
            scenarios.append(PerfScenario(id,
                                          covers: ["DotMatrix", "DotMatrixStyle"],
                                          width: max(80, columns), height: max(24, rows),
                                          initialContent: { lines in lines.contains { $0.contains("■") } }) {
                DotMatrix(frame: frame, label: "Synthetic matrix").dotMatrixStyle(dotStyle).style(.btop)
            })
        }
        #endif
        let gaugeBars = [20, 100, 512].map { (id: "gauge-bar-\($0)", width: $0) }
        #if CHIO_PERF_MISSING_MeasurementGauge
        skip("MeasurementGauge", scenarioIDs: gaugeBars.map(\.id) + ["gauge-dial"])
        #else
        let target = try MeasurementGauge.TargetBand(lowerBound: 0.45, upperBound: 0.6)
        let marks = try MeasurementGauge.ReferenceMarks([
            MeasurementGauge.ReferenceMark(id: "low", label: "Low reference", position: 0.2),
            MeasurementGauge.ReferenceMark(id: "high", label: "High reference", position: 0.8),
        ])
        for (id, width) in gaugeBars {
            scenarios.append(PerfScenario(id, covers: ["MeasurementGauge"], width: width) {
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
        let readouts = [4, 12, 32].map { (id: "instrument-readout-\($0)", count: $0) }
        #if CHIO_PERF_MISSING_InstrumentReadout
        skip("InstrumentReadout and ChioInstrumentLabeledContentStyle", scenarioIDs: readouts.map(\.id) + ["instrument-readout-plain"])
        #else
        for (id, count) in readouts {
            let text = String(repeating: "8", count: count)
            scenarios.append(PerfScenario(id,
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
