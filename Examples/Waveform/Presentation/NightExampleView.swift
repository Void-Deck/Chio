import Chio
import SwiftTUI

@MainActor
struct NightExampleView {
    let night: SyntheticNight
    private let presentedViewport: AnimatablePair<Double, Double>?
    @State private var window: NightWindow
    @State private var appearance: NightCommand.Appearance
    @State private var isComparing: Bool
    @FocusState private var isFocused: Bool
    @Environment(\.requestTermination) private var requestTermination

    init(night: SyntheticNight, window: NightWindow,
         appearance: NightCommand.Appearance, compare: Bool,
         presentedViewport: AnimatablePair<Double, Double>? = nil) {
        self.night = night
        self.presentedViewport = presentedViewport
        _window = State(wrappedValue: window)
        _appearance = State(wrappedValue: appearance)
        _isComparing = State(wrappedValue: compare)
    }

    private var style: ChioStyle { appearance.style }

    private func glide<Content: View>(
        @ViewBuilder _ content: @escaping @MainActor (HistoryInterval) -> Content
    ) -> some View {
        var viewport = GlidingNightViewport(window: window, content: content)
        if let presentedViewport {
            viewport.animatableData = presentedViewport
        }
        return viewport.animation(.easeOut(duration: .milliseconds(264)), value: window.start..<window.end)
    }

    private var flow: some View {
        let eventCaption = eventTitle
        let scaleBounds = -40...40
        let scale: Result<WaveformScale, any Error> = Result {
            try WaveformScale.fixed(lower: Double(scaleBounds.lowerBound), upper: Double(scaleBounds.upperBound))
        }
        return GroupBox("Flow · L/min") {
            VStack(spacing: 0) {
                Text(eventCaption).foregroundStyle(style.colors.heading).lineLimit(1)
                HStack(spacing: 1) {
                    // The first row lines up with the view's event row, so axis labels match plot rows.
                    VStack(spacing: 0) {
                        Text("evt")
                        Text("+\(scaleBounds.upperBound)")
                        Spacer()
                        Text("0 ┤")
                        Spacer()
                        Text("−\(scaleBounds.lowerBound.magnitude)")
                    }
                    .foregroundStyle(style.colors.mutedText).frame(width: 4)
                    .accessibilityHidden(true)
                    glide { viewport in
                        publicPlot(samples: night.waveformFlow, mode: .bipolar, scale: scale,
                                   events: night.waveformEvents, viewport: viewport)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityRepresentation {
                    destinationWaveform(samples: night.waveformFlow, mode: .bipolar, scale: scale,
                                        events: night.waveformEvents)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(
                            "Flow, \(window.clockRange) · \(window.length.rawValue). \(eventCaption). "
                                + "Scale: \(scaleBounds.lowerBound) to \(scaleBounds.upperBound) L/min."
                        )
                }
            }
        }
    }

    private var pressureBounds: ClosedRange<Double>? {
        let pressureIndices = window.indices.lowerBound..<min(night.pressure.count, window.indices.upperBound + 1)
        return night.pressureBounds(in: pressureIndices)
    }

    private func pressure(in viewport: HistoryInterval, destinationBounds: ClosedRange<Double>?) -> some View {
        let target = Duration.seconds(window.start)...Duration.seconds(window.end)
        // Scale and captions switch together, independently of the presented window.
        let scaleBounds = destinationBounds ?? SyntheticNight.pressureLimits
        let scale: Result<WaveformScale, any Error> = Result {
            try WaveformScale.fixed(lower: scaleBounds.lowerBound, upper: scaleBounds.upperBound)
        }
        let maskOffNotice = "Mask off · no known pressure samples"
        let maskOffDescription = destinationBounds == nil ? "\(maskOffNotice). " : ""
        let scaleDescription = "Scale: \(Int(scaleBounds.lowerBound)) to \(Int(scaleBounds.upperBound)) cmH₂O."
        return GroupBox("Pressure · cmH₂O · automatic") {
            Group {
                if destinationBounds == nil, viewport.range == target {
                    Text(maskOffNotice)
                        .foregroundStyle(style.colors.mutedText)
                        .accessibilityHidden(true)
                } else {
                    HStack(spacing: 1) {
                        VStack {
                            Text(String(Int(scaleBounds.upperBound)))
                            Spacer()
                            Text(String(Int(scaleBounds.lowerBound)))
                        }
                        .foregroundStyle(style.colors.mutedText).frame(width: 4)
                        .accessibilityHidden(true)
                        publicPlot(samples: night.waveformPressure, mode: .magnitude, scale: scale, viewport: viewport)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityRepresentation {
                destinationWaveform(samples: night.waveformPressure, mode: .magnitude, scale: scale)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Pressure, \(window.clockRange). \(maskOffDescription)\(scaleDescription)")
            }
        }
    }

    @ViewBuilder
    private func destinationWaveform(samples: Result<WaveformSamples, any Error>, mode: WaveformMode,
                                     scale: Result<WaveformScale, any Error>,
                                     events: Result<[WaveformEvent], any Error> = .success([])) -> some View {
        switch Result(catching: { try HistoryInterval(start: .seconds(window.start), end: .seconds(window.end)) }) {
        case .success(let viewport):
            // Retained animation frames can reuse the painted trace. Its semantics stay hidden
            // while this one-cell Waveform supplies the destination summary.
            publicPlot(samples: samples, mode: mode, scale: scale, events: events, viewport: viewport)
                .frame(width: 1, height: 1)
        case .failure(let error): Text("Waveform example unavailable: \(error)")
        }
    }

    private var eventTitle: String {
        let visible = night.events.filter { $0.seconds.overlaps(window.start..<window.end) }
        let kinds: [SyntheticNight.Event.Kind] = [.obstructive, .central, .hypopnea, .limitation]
        let counts = visible.isEmpty ? "no events" : "Events" + kinds.map { kind in
            " · \(kind.rawValue) \(visible.filter { $0.kind == kind }.count)"
        }.joined()
        return night.gap.overlaps(window.start..<window.end) ? counts + " · mask off" : counts
    }

    @ViewBuilder
    private func publicPlot(samples: Result<WaveformSamples, any Error>, mode: WaveformMode,
                            scale: Result<WaveformScale, any Error>, events: Result<[WaveformEvent], any Error> = .success([]),
                            viewport: HistoryInterval) -> some View {
        switch Result(catching: { try (samples.get(), scale.get(), events.get()) }) {
        case .success(let (samples, scale, events)):
            // The synthetic signal spans the night. Leave one interval of
            // headroom so rounding at column edges cannot skip a sample.
            let duration = viewport.range.upperBound - viewport.range.lowerBound
            let sampleIntervals = Int((duration / .seconds(1) * samples.rate).rounded(.down))
            Waveform(samples, window: viewport, scale: scale, mode: mode, events: events)
                .frame(maxWidth: .finite((sampleIntervals - 1) / 2), alignment: .leading)
        case .failure(let error): Text("Waveform example unavailable: \(error)")
        }
    }

    @ViewBuilder
    private var overview: some View {
        let nightEnd = Duration.seconds(SyntheticNight.seconds)
        VStack(spacing: 0) {
            if let wholeNight = try? HistoryInterval(start: .zero, end: nightEnd) {
                publicPlot(samples: night.waveformMagnitude, mode: .magnitude,
                           scale: Result { try WaveformScale.fixed(lower: 0, upper: 40) },
                           events: night.waveformEvents, viewport: wholeNight)
                    .overlay {
                        glide { viewport in
                            overviewHighlight(viewport, nightEnd: nightEnd).accessibilityHidden(true)
                        }
                    }
                    .frame(height: 2)
            } else {
                Text("Waveform example unavailable: invalid night interval")
            }
        }.frame(height: 2)
    }

    private func overviewHighlight(_ viewport: HistoryInterval, nightEnd: Duration) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let lastColumn = max(0, width - 1)
            let start = viewport.range.lowerBound * width
            let end = viewport.range.upperBound * width - .seconds(1)
            let left = min(lastColumn, Int(start / nightEnd))
            let right = min(lastColumn, max(left, Int(end / nightEnd)))
            ZStack(alignment: .topLeading) {
                if left == right {
                    Text("│").offset(x: left, y: 1)
                } else {
                    Text("[").offset(x: left, y: 1)
                    Text("]").offset(x: right, y: 1)
                }
            }
            .foregroundStyle(style.colors.warning)
        }
    }
}

extension NightExampleView: View {
    var body: some View {
        let destinationBounds = pressureBounds
        VStack(alignment: .leading, spacing: 0) {
            Text("chio waveform · synthetic CPAP night").foregroundStyle(style.colors.accent)
            Text("\(window.clockRange) · \(window.length.rawValue) · \(appearance.rawValue)")
                .foregroundStyle(style.colors.secondaryText)
            HStack(spacing: 1) {
                flow
                if isComparing { HistoryChartComparison(night: night, window: window) }
            }.frame(maxHeight: .infinity)
            glide { viewport in
                pressure(in: viewport, destinationBounds: destinationBounds)
            }.frame(height: 7)
            overview
            Text("22:31                       whole night                       06:31")
                .foregroundStyle(style.colors.mutedText).lineLimit(1)
            StatusBar {
                KeyHints {
                    KeyHint("←→", "Pan")
                    KeyHint("+/−", "Zoom")
                    KeyHint("t", "Theme")
                    KeyHint("c", "Compare")
                    KeyHint("e", "Events")
                    KeyHint("q", "Quit")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(style.colors.surface)
        .style(style)
        .focusable()
        .focused($isFocused)
        .defaultFocus($isFocused, true)
        .focusEffectDisabled()
        .onKeyPress { press in
            guard press.modifiers.isEmpty else { return .ignored }
            switch press.key {
            case .arrowLeft: window = window.panned(-1)
            case .arrowRight: window = window.panned(1)
            case .character("+"): window = window.zoomed(1)
            case .character("-"): window = window.zoomed(-1)
            case .character("t"): appearance = appearance.next
            case .character("c"): isComparing.toggle()
            case .character("e"): window = night.nextEventWindow(after: window)
            case .character("q"): _ = requestTermination()
            default: return .ignored
            }
            return .handled
        }
    }
}
