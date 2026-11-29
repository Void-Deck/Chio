import Chio
import SwiftTUIRuntime
import Testing
@testable import WaveformExample

/// Supplementary checks of settled and explicitly positioned glide semantics.
@MainActor
struct NightExampleAccessibilityTests {
    @Test func intermediateViewportAnnouncesTheDestinationWindow() throws {
        let night = SyntheticNight.synthetic()
        let source = NightWindow(start: 0, length: .hour)
        let destination = source.panned(1)
        let midpoint = (source.start + destination.start) / 2
        let viewport = AnimatablePair(Double(midpoint), Double(destination.length.seconds))

        let settled = render(night, window: destination)
        let gliding = render(night, window: destination, presentedViewport: viewport)
        let midpointWindow = NightWindow(start: midpoint, length: destination.length)
        let intermediate = render(night, window: midpointWindow)

        let settledHighlight = try highlight(in: settled)
        let glidingHighlight = try highlight(in: gliding)
        #expect(glidingHighlight == (try highlight(in: intermediate)))
        #expect(glidingHighlight != settledHighlight)

        let destinationFields = accessibilityFields(in: settled)
        let glidingFields = accessibilityFields(in: gliding)
        let statedText = glidingFields.joined().compactMap { $0 }
        #expect(accessibilityFields(in: intermediate) != destinationFields)
        #expect(glidingFields == destinationFields)
        try expectPlots(in: settled, night: night, window: destination, pressureScale: 10...15)
        #expect(statedText.contains("\(destination.clockRange) · 1h · default"))
        #expect(!statedText.contains { $0.contains(midpointWindow.clockRange) || $0.contains(source.clockRange) })
        #expect(!statedText.contains("["))
        #expect(!statedText.contains("]"))
    }

    @Test func intermediateViewportAnnouncesTheMaskOffDestination() throws {
        let night = SyntheticNight.synthetic()
        let source = NightWindow(start: 14_370, length: .twoMinutes)
        let destination = source.panned(1)
        let midpoint = (source.start + destination.start) / 2
        let viewport = AnimatablePair(Double(midpoint), Double(destination.length.seconds))

        #expect(source.clockRange == "02:30:30–02:32:30")
        #expect(destination.clockRange == "02:31:00–02:33:00")

        let settled = render(night, window: destination)
        let gliding = render(night, window: destination, presentedViewport: viewport)
        let notice = "Mask off · no known pressure samples"
        #expect(settled.rasterSurface.lines.contains { $0.contains(notice) })
        #expect(!gliding.rasterSurface.lines.contains { $0.contains(notice) })

        let glidingFields = accessibilityFields(in: gliding)
        #expect(glidingFields == accessibilityFields(in: settled))
        #expect(glidingFields.joined().compactMap { $0 }.contains { $0.hasPrefix("Pressure, \(destination.clockRange). \(notice).") })
        try expectPlots(in: settled, night: night, window: destination, pressureScale: 4...14)

        let midpointWindow = NightWindow(start: midpoint, length: destination.length)
        let midpointPressure = try waveformSummary(night.waveformPressure.get(), window: midpointWindow,
                                                   scale: 4...14, mode: .magnitude)
        #expect(!glidingFields.joined().compactMap { $0 }.contains(midpointPressure))
    }

    private func expectPlots(
        in frame: RenderSnapshot, night: SyntheticNight, window: NightWindow, pressureScale: ClosedRange<Int>
    ) throws {
        let nodes = frame.semanticSnapshot.accessibilityNodes.filter { !$0.hidden }
        let flow = try #require(nodes.first { $0.label?.hasPrefix("Flow, \(window.clockRange)") == true })
        let pressure = try #require(nodes.first { $0.label?.hasPrefix("Pressure, \(window.clockRange)") == true })
        let flowSummary = try waveformSummary(night.waveformFlow.get(), window: window, scale: -40...40,
                                              mode: .bipolar, events: night.waveformEvents.get())
        let pressureSummary = try waveformSummary(night.waveformPressure.get(), window: window, scale: pressureScale,
                                                  mode: .magnitude)

        #expect(descendantLabels(of: flow, in: nodes) == [flowSummary])
        #expect(descendantLabels(of: pressure, in: nodes) == [pressureSummary])
        #expect(flow.label?.hasSuffix("Scale: -40 to 40 L/min.") == true)
        #expect(pressure.label?.hasSuffix("Scale: \(pressureScale.lowerBound) to \(pressureScale.upperBound) cmH₂O.") == true)
        let axisLabels = ["evt", "+40", "0 ┤", "−40", String(pressureScale.lowerBound), String(pressureScale.upperBound)]
        #expect(nodes.compactMap(\.label).allSatisfy { !axisLabels.contains($0) })
    }

    private func descendantLabels(of plot: AccessibilityNode, in nodes: [AccessibilityNode]) -> [String] {
        var descendants = Set([plot.identity])
        return nodes.compactMap { node in
            guard let parent = node.parentIdentity, descendants.contains(parent) else { return nil }
            descendants.insert(node.identity)
            return node.label
        }
    }

    private func waveformSummary(
        _ samples: WaveformSamples, window: NightWindow, scale: ClosedRange<Int>,
        mode: WaveformMode, events: [WaveformEvent] = []
    ) throws -> String {
        let interval = try HistoryInterval(start: .seconds(window.start), end: .seconds(window.end))
        let scale = try WaveformScale.fixed(lower: Double(scale.lowerBound), upper: Double(scale.upperBound))
        let reference = DefaultRenderer().render(
            Waveform(samples, window: interval, scale: scale, mode: mode, events: events),
            proposal: ProposedSize(width: 60, height: 5))
        let labels = reference.semanticSnapshot.accessibilityNodes.filter { !$0.hidden }.compactMap(\.label)
        return try #require(labels.first { $0.hasPrefix("Waveform: ") })
    }

    private func render(
        _ night: SyntheticNight, window: NightWindow, presentedViewport: AnimatablePair<Double, Double>? = nil
    ) -> RenderSnapshot {
        DefaultRenderer().render(
            NightExampleView(night: night, window: window, appearance: .default, compare: false,
                             presentedViewport: presentedViewport),
            proposal: ProposedSize(width: 120, height: 34))
    }

    private func highlight(in frame: RenderSnapshot) throws -> [Int] {
        let lines = frame.rasterSurface.lines
        let caption = try #require(lines.firstIndex { $0.contains("whole night") })
        try #require(caption > 0)
        let columns = lines[caption - 1].enumerated().compactMap { column, character in
            character == "[" || character == "]" ? column : nil
        }
        try #require(columns.count == 2)
        return columns
    }

    private func accessibilityFields(in frame: RenderSnapshot) -> [[String?]] {
        frame.semanticSnapshot.accessibilityNodes.filter { !$0.hidden }.compactMap { node in
            let value = node.properties?.valueDescription
            guard node.label != nil || value != nil else { return nil }
            return [node.label, value]
        }
    }
}
