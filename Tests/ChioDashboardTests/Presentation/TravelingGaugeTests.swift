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
}
