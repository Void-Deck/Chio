import Chio
import SwiftTUIRuntime
import Testing

/// Spec tests for where a constant signal is drawn when its automatic scale runs out of Double precision.
///
/// The plot is one row of two cells, so it is four dots high. The signal is filled from the bottom:
/// `⣿⣿` reaches the top, `⣤⣤` stops in the middle and `⣀⣀` is only the bottom dot.
@MainActor
struct WaveformLargeConstantSpecTests {
    @Test("A constant is drawn in the middle of its automatic scale, or at the top when only the lower bound can move")
    func largeConstants() throws {
        let largest = Double.greatestFiniteMagnitude
        let cases: [(name: String, value: Double, padding: Double, plot: String)] = [
            ("5, between 4 and 6", 5, 0, "⣤⣤"),
            // Doubles are two apart above 2^53, so adding one is lost, but one apart below it.
            ("2^53, between 2^53 - 1 and 2^53", 9_007_199_254_740_992, 0, "⣿⣿"),
            ("2^54, where neither bound can move", 18_014_398_509_481_984, 0, "⣤⣤"),
            ("the largest Double, between 0 and itself", largest, largest, "⣿⣿"),
        ]
        for (name, value, padding, plot) in cases {
            let samples = try WaveformSamples(start: .zero, rate: 1, values: [value, value, value])
            let waveform = Waveform(samples, window: try HistoryInterval(start: .zero, end: .seconds(2)),
                                    scale: try .automatic(padding: padding), mode: .magnitude)
            let frame = DefaultRenderer().render(waveform.frame(width: 2, height: 1),
                                                 proposal: ProposedSize(width: 2, height: 1))
            #expect(frame.rasterSurface.lines == [plot], "\(name)")
        }
    }
}
