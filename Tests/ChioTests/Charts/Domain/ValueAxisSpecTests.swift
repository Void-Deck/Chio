@testable import Chio
import Testing

/// Spec tests for the dot row a value is drawn on. Row 0 is the top of the chart.
struct ValueAxisSpecTests {
    private let largest = Double.greatestFiniteMagnitude

    @Test("A value is drawn as far down as it is below the top of the axis")
    func valuesOnAxis() {
        let cases: [(lower: Double, upper: Double, rows: Int, value: Double, row: Int)] = [
            (0, 10, 11, 10, 0),
            (0, 10, 11, 7, 3),
            (0, 10, 11, 5, 5),
            (0, 10, 11, 0, 10),
            // Two units to a row, so these fall a quarter and three quarters of the way to the next one.
            (0, 8, 5, 7.5, 0),
            (0, 8, 5, 6.5, 1),
            (-10, -2, 5, -2, 0),
            (-10, -2, 5, -4, 1),
            (-10, -2, 5, -8, 3),
            (-10, -2, 5, -10, 4),
            (-4, 12, 5, 12, 0),
            (-4, 12, 5, 8, 1),
            (-4, 12, 5, 0, 3),
            (-4, 12, 5, -4, 4),
        ]
        for (lower, upper, rows, value, row) in cases {
            #expect(ValueAxis(lower: lower, upper: upper).row(value, rows: rows) == row,
                    "\(value) on \(lower) to \(upper), \(rows) rows")
        }
    }

    @Test("A value exactly halfway between two rows is drawn on the lower one")
    func halfwayValues() {
        let cases: [(lower: Double, upper: Double, rows: Int, value: Double, row: Int)] = [
            (0, 8, 5, 7, 1),
            (0, 8, 5, 5, 2),
            (0, 8, 5, 3, 3),
            (0, 8, 5, 1, 4),
            (-8, 0, 5, -1, 1),
            (-8, 0, 5, -5, 3),
            (-4, 4, 5, 3, 1),
            (-4, 4, 2, 0, 1),
            // Measuring 9 from the bottom instead, as 1 - 9 / 10, falls just short of halfway.
            (0, 10, 6, 9, 1),
        ]
        for (lower, upper, rows, value, row) in cases {
            #expect(ValueAxis(lower: lower, upper: upper).row(value, rows: rows) == row,
                    "\(value) on \(lower) to \(upper), \(rows) rows")
        }
    }

    @Test("A value beyond an end of the axis is drawn at that end")
    func valuesBeyondAxis() {
        for (lower, upper) in [(0.0, 10.0), (-10.0, -2.0), (-4.0, 12.0)] {
            let axis = ValueAxis(lower: lower, upper: upper)
            for value in [upper.nextUp, upper + 1, upper + 1_000, largest] {
                #expect(axis.row(value, rows: 6) == 0, "\(value) on \(lower) to \(upper)")
            }
            for value in [lower.nextDown, lower - 1, lower - 1_000, -largest] {
                #expect(axis.row(value, rows: 6) == 5, "\(value) on \(lower) to \(upper)")
            }
        }
    }

    @Test("With one row, everything is drawn on it")
    func oneRow() {
        for (lower, upper) in [(0.0, 10.0), (-4.0, 12.0), (3.0, 3.0), (-largest, largest)] {
            for value in [-largest, -4, 0, 3, 5, 12, largest] {
                #expect(ValueAxis(lower: lower, upper: upper).row(value, rows: 1) == 0,
                        "\(value) on \(lower) to \(upper)")
            }
        }
    }

    @Test("A flat axis draws every value in the middle, or just below it when no row is in the middle")
    func flatAxis() {
        for (rows, middle) in [(3, 1), (5, 2), (2, 1), (4, 2), (6, 3)] {
            for level in [0, 3, -3, largest, -largest] {
                for value in [level, level - 1, level + 1, 0, largest, -largest] {
                    #expect(ValueAxis(lower: level, upper: level).row(value, rows: rows) == middle,
                            "\(value) on a flat axis at \(level), \(rows) rows")
                }
            }
        }
    }

    @Test("The largest Doubles are placed like any others")
    func largestValues() {
        let cases: [(lower: Double, upper: Double, rows: Int, value: Double, row: Int)] = [
            (-largest, largest, 5, largest, 0),
            (-largest, largest, 5, largest / 2, 1),
            (-largest, largest, 5, 0, 2),
            (-largest, largest, 5, -largest / 2, 3),
            (-largest, largest, 5, -largest, 4),
            (-largest, largest, 4, 0, 2),
            (0, largest, 5, largest / 2, 2),
            (0, largest, 5, -largest, 4),
            (-largest, 0, 5, -largest / 4, 1),
            (-largest, 0, 5, largest, 0),
        ]
        for (lower, upper, rows, value, row) in cases {
            #expect(ValueAxis(lower: lower, upper: upper).row(value, rows: rows) == row,
                    "\(value) on \(lower) to \(upper), \(rows) rows")
        }
    }

    @Test("The smallest Doubles are placed like any others")
    func smallestValues() {
        let smallest = Double.leastNonzeroMagnitude
        let cases: [(lower: Double, upper: Double, rows: Int, value: Double, row: Int)] = [
            (0, 2 * smallest, 5, smallest, 2),
            (0, 2 * smallest, 2, smallest, 1),
            (0, 3 * smallest, 4, 2 * smallest, 1),
            (0, 3 * smallest, 4, smallest, 2),
            (-smallest, smallest, 5, 0, 2),
            (3 * smallest, 5 * smallest, 5, 4 * smallest, 2),
        ]
        for (lower, upper, rows, value, row) in cases {
            #expect(ValueAxis(lower: lower, upper: upper).row(value, rows: rows) == row,
                    "\(value) on \(lower) to \(upper), \(rows) rows")
        }
    }

    @Test("The ends of the shortest possible axes are still the top and bottom rows")
    func shortestAxes() {
        let smallest = Double.leastNonzeroMagnitude
        for (lower, upper) in [(0, smallest), (-smallest, 0), (1, 1.0.nextUp), (largest.nextDown, largest)] {
            let axis = ValueAxis(lower: lower, upper: upper)
            #expect(axis.row(upper, rows: 5) == 0, "\(lower) to \(upper)")
            #expect(axis.row(lower, rows: 5) == 4, "\(lower) to \(upper)")
        }
    }

    @Test("A higher value is never drawn on a lower row")
    func higherValues() {
        let values: [Double] = [
            -largest, -largest / 3, -1_000, -10, -9.99, -4, -0.3, -0.1, 0, 0.1, 0.2, 0.3, 1 / 3, 2.5, 6.999, 7, 7.001,
            9.99, 10, 1_000, largest / 3, largest,
        ]
        for (lower, upper) in [(0.0, 10.0), (-10.0, -0.1), (-4.0, 7.0), (0.1, 0.3), (3.0, 3.0), (-largest, largest)] {
            for rows in [1, 2, 7, 40] {
                let drawn = values.map { ValueAxis(lower: lower, upper: upper).row($0, rows: rows) }
                #expect(drawn == drawn.sorted(by: >), "\(lower) to \(upper), \(rows) rows")
                #expect(drawn.allSatisfy((0..<rows).contains), "\(lower) to \(upper), \(rows) rows")
            }
        }
    }
}
