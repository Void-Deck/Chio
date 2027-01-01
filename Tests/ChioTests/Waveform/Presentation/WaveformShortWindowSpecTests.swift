import Chio
import SwiftTUIRuntime
import Testing

/// Spec tests for joining lines when the window is so short that its dot columns are hard to tell apart.
///
/// The signal is 3 at 0 s, 7 at 1 s and 11 at 2 s. On a scale of -1 to 11, four dots high, it is filled from
/// the bottom to a height of two, three and four dots.
@MainActor
struct WaveformShortWindowSpecTests {
    @Test("A column without a sample is joined only when both of its neighbours are inside the window")
    func joiningLines() throws {
        let justBeforeOneSecond = Duration(secondsComponent: 0, attosecondsComponent: 999_999_999_999_999_999)
        let cases: [(name: String, start: Duration, end: Duration, width: Int, plot: String)] = [
            // Half a second to a column. The second one has no sample, and joins 3 to 7.
            ("the whole signal", .zero, .seconds(2), 2, "⣴⣾"),
            // Only 7 is inside, at the very end. The first column has nothing to join it to, so it stays empty.
            ("one attosecond, ending at 7", justBeforeOneSecond, .seconds(1), 1, "⢰"),
        ]
        let samples = try WaveformSamples(start: .zero, rate: 1, values: [3, 7, 11])
        for (name, start, end, width, plot) in cases {
            let waveform = Waveform(samples, window: try HistoryInterval(start: start, end: end),
                                    scale: try .fixed(lower: -1, upper: 11), mode: .magnitude)
            let frame = DefaultRenderer().render(waveform.frame(width: width, height: 1),
                                                 proposal: ProposedSize(width: width, height: 1))
            #expect(frame.rasterSurface.lines == [plot], "\(name)")
        }
    }
}
