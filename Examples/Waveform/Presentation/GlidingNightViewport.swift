import Chio
import SwiftTUI

/// Samples a viewport using the frame clock shared by its plots and highlight.
@MainActor
struct GlidingNightViewport<Content: View> {
    nonisolated var animatableData: AnimatablePair<Double, Double>
    private let content: @MainActor (HistoryInterval) -> Content

    init(window: NightWindow, @ViewBuilder content: @escaping @MainActor (HistoryInterval) -> Content) {
        animatableData = AnimatablePair(Double(window.start), Double(window.length.seconds))
        self.content = content
    }
}

extension GlidingNightViewport: Animatable {}

extension GlidingNightViewport: View {
    var body: some View {
        switch Result(catching: {
            try NightWindow.displayInterval(start: animatableData.first, length: animatableData.second)
        }) {
        case .success(let interval):
            // The viewport supplies the movement, including whole-cell offsets.
            content(interval).transaction { $0.disablesAnimations = true }
        case .failure(let error):
            Text("Waveform example unavailable: \(error)")
        }
    }
}
