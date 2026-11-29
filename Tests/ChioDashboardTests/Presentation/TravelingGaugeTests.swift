import Chio
@testable import ChioDashboard
import SwiftTUIRuntime
import Testing

/// Supplementary implementer checks for the indicator's rendering boundary.
@MainActor
struct TravelingGaugeTests {
    @Test(arguments: [MeasurementGauge.Style.bar, .dial])
    func clampedAndMissingPositionsMatchPassiveGauge(style: MeasurementGauge.Style) {
        let size = ProposedSize(width: 30, height: 5)
        let renderer = DefaultRenderer()
        let positions: [(Double?, Double?)] = [(-0.1, 0.0), (1.1, 1.0), (nil, nil)]
        for (position, expected) in positions {
            let traveled = renderer.render(
                TravelingGauge(position: position, targetBand: nil, style: style), proposal: size)
            let passive = renderer.render(MeasurementGauge(position: expected, style: style), proposal: size)
            #expect(traveled.rasterSurface.cells == passive.rasterSurface.cells)
        }
    }

    @Test(arguments: [MeasurementGauge.Style.bar, .dial])
    func intermediateAndMissingPositionsStateTheDestination(style: MeasurementGauge.Style) throws {
        let size = ProposedSize(width: 40, height: 7)
        let band = InstrumentFixture.example.target
        let midpoint = 0.555
        let destination = 0.62
        let renderer = DefaultRenderer()
        let settled = renderer.render(MeasurementGauge(position: destination, targetBand: band, style: style),
                                      proposal: size)
        let intermediate = renderer.render(MeasurementGauge(position: midpoint, targetBand: band, style: style),
                                           proposal: size)
        let traveling = renderer.render(
            TravelingGauge(position: destination, targetBand: band, style: style, presentedPosition: midpoint),
            proposal: size)

        try #require(intermediate.rasterSurface.cells != settled.rasterSurface.cells)
        #expect(traveling.rasterSurface.cells == intermediate.rasterSurface.cells)
        #expect(accessibilityFields(in: intermediate).contains { $0[0]?.contains("0.555") == true })
        #expect(accessibilityFields(in: settled).contains { $0[0]?.contains("Measurement position: 0.62 of 1.") == true })
        #expect(accessibilityFields(in: traveling) == accessibilityFields(in: settled))
        #expect(!accessibilityFields(in: traveling).joined().compactMap { $0 }.contains { $0.contains("0.555") })

        let missing = renderer.render(MeasurementGauge(position: nil, targetBand: band, style: style), proposal: size)
        let travelingToMissing = renderer.render(
            TravelingGauge(position: nil, targetBand: band, style: style, presentedPosition: midpoint), proposal: size)
        #expect(travelingToMissing.rasterSurface.cells == missing.rasterSurface.cells)
        #expect(accessibilityFields(in: missing).contains { $0[0]?.contains("Measurement: missing reading.") == true })
        #expect(accessibilityFields(in: travelingToMissing) == accessibilityFields(in: missing))
    }

    @Test func instrumentsAnnounceTheDestinationTemperatureDuringTravel() {
        // Midway from 19.6 °C to the initial 21.4 °C, on the 0–40 °C scale.
        checkAccessibilityDuringTravel(
            InstrumentsExampleView(presentedGaugePosition: 0.5125), destination: InstrumentsExampleView(),
            reading: "Temperature: 21.4 °C")
    }

    @Test(arguments: [MeasurementGauge.Style.bar, .dial])
    func metricsAnnounceTheDestinationUtilizationDuringTravel(style: MeasurementGauge.Style) {
        checkAccessibilityDuringTravel(
            MetricsExampleView(gaugeStyle: style, presentedProcessorPosition: 0.555),
            destination: MetricsExampleView(gaugeStyle: style), reading: "CPU utilization: 62 percent")
    }

    private func checkAccessibilityDuringTravel(
        _ traveling: some View, destination: some View, reading: String
    ) {
        let size = CellSize(width: 100, height: 30)
        let proposal = ProposedSize(width: size.width, height: size.height)
        let motion = DefaultRenderer().render(traveling.environment(\.terminalSize, size), proposal: proposal)
        let settled = DefaultRenderer().render(destination.environment(\.terminalSize, size), proposal: proposal)

        #expect(motion.rasterSurface.cells != settled.rasterSurface.cells)
        let destinationFields = accessibilityFields(in: settled)
        #expect(destinationFields.joined().compactMap { $0 }.contains { $0.contains(reading) })
        #expect(accessibilityFields(in: motion) == destinationFields)
    }

    private func accessibilityFields(in frame: RenderSnapshot) -> [[String?]] {
        frame.semanticSnapshot.accessibilityNodes.filter { !$0.hidden }.compactMap { node in
            let value = node.properties?.valueDescription
            guard node.label != nil || value != nil else { return nil }
            return [node.label, value]
        }
    }
}
