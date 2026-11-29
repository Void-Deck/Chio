import SwiftTUIRuntime
import Testing
@testable import WaveformExample

/// Supplementary check of the example's semantics at an explicit glide position.
@MainActor
struct NightExampleAccessibilityTests {
    @Test func intermediateViewportAnnouncesTheDestinationWindow() throws {
        let night = SyntheticNight.synthetic()
        let source = NightWindow(start: 7140, length: .hour)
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
        #expect(statedText.contains("\(destination.clockRange) · 1h · default"))
        #expect(statedText.contains {
            $0.hasPrefix("Flow, \(destination.clockRange) · 1h.") && $0.hasSuffix("Scale: -40 to 40 L/min.")
        })
        #expect(statedText.contains { $0.hasPrefix("Pressure, \(destination.clockRange). Scale:") })
        #expect(statedText.contains { $0.hasPrefix("Waveform: ") })
        #expect(!statedText.contains { $0.contains(midpointWindow.clockRange) || $0.contains(source.clockRange) })
        #expect(!statedText.contains("["))
        #expect(!statedText.contains("]"))
    }

    @Test func intermediateViewportAnnouncesTheMaskOffDestination() {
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
        #expect(glidingFields.joined().compactMap { $0 }.contains("Pressure, \(destination.clockRange). \(notice)."))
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
