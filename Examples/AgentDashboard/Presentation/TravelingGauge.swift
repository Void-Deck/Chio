import Chio
import SwiftTUI

/// The indicator travels while its accessibility label states the destination reading.
@MainActor
struct TravelingGauge {
    private let position: Double?
    private let targetBand: MeasurementGauge.TargetBand?
    private let referenceMarks: MeasurementGauge.ReferenceMarks?
    private let style: MeasurementGauge.Style
    private let presentedPosition: Double?

    init(position: Double?, targetBand: MeasurementGauge.TargetBand?,
         referenceMarks: MeasurementGauge.ReferenceMarks? = nil, style: MeasurementGauge.Style = .bar,
         presentedPosition: Double? = nil) {
        self.position = position
        self.targetBand = targetBand
        self.referenceMarks = referenceMarks
        self.style = style
        self.presentedPosition = presentedPosition
    }

    private func gauge(at position: Double?) -> MeasurementGauge {
        if let referenceMarks {
            return MeasurementGauge(position: position, referenceMarks: referenceMarks, targetBand: targetBand)
        }
        return MeasurementGauge(position: position, targetBand: targetBand, style: style)
    }

    private func accessibilitySummary(at position: Double) -> String {
        // Match the static gauge's normalized reading, target and ordered references.
        var summary = "Measurement position: \(min(1, max(0, position))) of 1."
        if let targetBand {
            summary += " Target band: \(targetBand.range.lowerBound) to \(targetBand.range.upperBound) of 1."
        }
        if let referenceMarks {
            for (index, mark) in referenceMarks.marks.enumerated() {
                summary += " Reference \(index + 1): \(mark.label) (\(mark.position) of 1)."
            }
        }
        return summary
    }
}

extension TravelingGauge: View {
    var body: some View {
        if let position {
            Indicator(animatableData: presentedPosition ?? position,
                      accessibilitySummary: accessibilitySummary(at: position)) {
                gauge(at: $0)
            }
            .animation(.easeOut(duration: .milliseconds(330)), value: position)
        } else {
            gauge(at: nil)
        }
    }
}

extension TravelingGauge {
    private struct Indicator: View, Animatable {
        nonisolated var animatableData: Double
        let accessibilitySummary: String
        let gauge: @MainActor (Double) -> MeasurementGauge

        var body: some View {
            gauge(min(1, max(0, animatableData)))
                .accessibilityLabel(accessibilitySummary)
                .transaction { $0.disablesAnimations = true }
        }
    }
}
