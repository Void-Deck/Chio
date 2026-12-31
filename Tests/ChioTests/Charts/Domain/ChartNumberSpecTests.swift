@testable import Chio
import Testing

/// Spec tests for the number arithmetic the charts share.
struct ChartNumberSpecTests {
    private let largest = Double.greatestFiniteMagnitude
    private let smallest = Double.leastNonzeroMagnitude

    // MARK: Position

    @Test("A position is the part of the way that lies behind a value, whichever end is larger")
    func positions() {
        let cases: [(value: Double, start: Double, end: Double, position: Double)] = [
            (4, 2, 10, 0.25),
            (4, 10, 2, 0.75),
            (-4, -6, 2, 0.25),
            (-4, 2, -6, 0.75),
            (-8, -2, -10, 0.75),
            // Measuring from the other end, as 1 - 9 / 10, gives slightly less.
            (9, 10, 0, 0.1),
            (largest / 2, 0, largest, 0.5),
            (-largest / 4, 0, -largest, 0.25),
            // These pairs are further apart than the largest Double.
            (0, -largest, largest, 0.5),
            (-largest / 2, -largest, largest, 0.25),
            (-largest / 2, largest, -largest, 0.75),
            (-largest / 4, -largest, largest / 2, 0.5),
            // Half of the smallest Double is zero, so these must not be halved.
            (smallest, 0, 2 * smallest, 0.5),
            (smallest, 0, 3 * smallest, 1 / 3),
            (smallest, 3 * smallest, 0, 2 / 3),
            (0, -smallest, smallest, 0.5),
            (4 * smallest, 3 * smallest, 5 * smallest, 0.5),
        ]
        for (value, start, end, position) in cases {
            #expect(value.position(from: start, to: end) == position, "\(value) from \(start) to \(end)")
        }
    }

    @Test("The start is at exactly 0 and the end at exactly 1")
    func positionsOfEnds() {
        let pairs: [(Double, Double)] = [
            (2, 10), (-6, 2), (-10, -2), (0.1, 0.7), (1, 1e16), (1, 1.0.nextUp),
            (0, largest), (-largest, largest), (-largest, largest / 2), (largest.nextDown, largest),
            (0, smallest), (-smallest, smallest), (3 * smallest, 5 * smallest),
        ]
        for (one, other) in pairs {
            for (start, end) in [(one, other), (other, one)] {
                #expect(start.position(from: start, to: end) == 0, "\(start) to \(end)")
                #expect(end.position(from: start, to: end) == 1, "\(start) to \(end)")
            }
        }
    }

    // MARK: Interpolation

    @Test("A value part of the way is that far from the start")
    func partOfTheWay() {
        let cases: [(start: Double, end: Double, fraction: Double, expected: Double)] = [
            (2, 10, 0.25, 4),
            (2, 10, 0.5, 6),
            (2, 10, 0.75, 8),
            (10, 2, 0.25, 8),
            (10, 2, 0.75, 4),
            (-6, 2, 0.25, -4),
            (-2, -10, 0.75, -8),
            (0, 1, 0.1, 0.1),
            (0, largest, 0.5, largest / 2),
            (-largest, largest, 0.5, 0),
            (-largest, largest, 0.25, -largest / 2),
            (largest, -largest, 0.25, largest / 2),
        ]
        for (start, end, fraction, expected) in cases {
            // The specification leaves the last digit open, so allow for it.
            let tolerance = max(abs(start), abs(end)) * 1e-15
            #expect(abs(start.interpolated(to: end, fraction: fraction) - expected) <= tolerance,
                    "\(fraction) of the way from \(start) to \(end)")
        }
    }

    @Test("No way along is exactly the start, and all the way is exactly the end")
    func ends() {
        let pairs: [(Double, Double)] = [
            (2, 10), (10, 2), (-6, 2), (0.1, 0.7), (3, 3),
            // Adding the whole distance to either end of these stops just short of the other.
            (-0.9, 0.3), (0.3, -0.9),
            // 1 is lost when it is added to or taken from a number this large.
            (1, 1e16), (1e16, 1),
            (0, largest), (largest, largest), (-largest, largest), (largest, -largest),
        ]
        for (start, end) in pairs {
            #expect(start.interpolated(to: end, fraction: 0) == start, "\(start) to \(end)")
            #expect(start.interpolated(to: end, fraction: 1) == end, "\(start) to \(end)")
        }
    }

    @Test("A value part of the way is never outside the pair")
    func insidePair() {
        let pairs: [(Double, Double)] = [
            (2, 10), (10, 2), (-6, 2), (0.1, 0.7), (0.7, 0.1), (1, 1e16), (1e16, 1),
            // Equal or neighbouring ends leave no room for a rounding error.
            (0.1, 0.1), (0.7, 0.7), (-0.3, -0.3), (0.1, 0.1.nextUp), (0.7.nextUp, 0.7),
            (largest, largest), (-largest, -largest), (largest.nextDown, largest),
            (0, largest), (-largest, largest), (largest, -largest),
            (smallest, smallest), (smallest, 3 * smallest), (3 * smallest, smallest),
        ]
        for (start, end) in pairs {
            for fraction in [.leastNonzeroMagnitude, 0.1, 0.3, 1 / 3, 0.5, 0.6, 0.7, 0.9, 1.0.nextDown] {
                let value = start.interpolated(to: end, fraction: fraction)
                #expect(min(start, end) <= value && value <= max(start, end),
                        "\(fraction) of the way from \(start) to \(end) gave \(value)")
            }
        }
    }

    // MARK: Seconds

    @Test("A duration in seconds keeps its fraction, however long it is")
    func seconds() {
        let cases: [(duration: Duration, seconds: Double)] = [
            (.zero, 0),
            (.seconds(90), 90),
            (.milliseconds(250), 0.25),
            (.milliseconds(1_500), 1.5),
            (.milliseconds(-1_500), -1.5),
            (.nanoseconds(1), 1e-9),
            (Duration(secondsComponent: 0, attosecondsComponent: 1), 1e-18),
            // A hundred years and half a second.
            (.seconds(3_153_600_000) + .milliseconds(500), 3_153_600_000.5),
            // The largest whole number of seconds a Duration can be made from, to the nearest Double.
            (.seconds(Int64.max), 9_223_372_036_854_775_808),
        ]
        for (duration, seconds) in cases {
            #expect(duration.seconds == seconds, "\(duration)")
        }
    }
}
