@testable import Chio
import Testing

/// Spec tests for which readings are still drawn when a line has more of them than dot columns.
///
/// Most readings here have their own `x`, so that keeping the wrong one of two equal values is noticed.
struct PlacedReadingSpecTests {
    @Test("A crowded column keeps its first, lowest, highest and last reading, in the order they came")
    func crowdedColumn() {
        let cases: [(name: String, values: [Double], kept: [Int])] = [
            ("trough before peak", [5, 6, 1, 4, 9, 7, 3], [0, 2, 4, 6]),
            ("peak before trough", [5, 6, 9, 4, 1, 2, 3], [0, 2, 4, 6]),
            ("below zero", [-5, -6, -9, -4, -1, -2, -3], [0, 2, 4, 6]),
            ("starts at its lowest", [1, 4, 9, 6, 5], [0, 2, 4]),
            ("starts at its highest", [9, 4, 1, 6, 5], [0, 2, 4]),
            ("ends at its lowest", [5, 6, 9, 4, 1], [0, 2, 4]),
            ("ends at its highest", [5, 4, 1, 6, 9], [0, 2, 4]),
            ("only rises", [1, 2, 3, 4], [0, 3]),
            ("only falls", [4, 3, 2, 1], [0, 3]),
            ("two equal peaks", [5, 9, 6, 9, 1, 4], [0, 1, 4, 5]),
            ("two equal troughs", [5, 1, 4, 1, 9, 6], [0, 1, 4, 5]),
            ("ends level with its peak", [5, 9, 1, 9], [0, 1, 2, 3]),
            ("ends level with its trough", [5, 1, 9, 1], [0, 1, 2, 3]),
            ("comes back to the peak it started at", [9, 1, 9, 5], [0, 1, 3]),
            ("comes back to the trough it started at", [1, 9, 1, 5], [0, 1, 3]),
            ("never changes", [2, 2, 2, 2], [0, 3]),
        ]
        for (name, values, kept) in cases {
            // Every x is below 1/4, so with five columns all of these are in the first one.
            let readings = values.enumerated().map { PlacedReading(x: Double($0.offset) / 32, value: $0.element) }
            #expect(readings.thinned(columns: 5) == kept.map { readings[$0] }, "\(name)")
        }
    }

    @Test("Each column is thinned by itself")
    func severalColumns() {
        let readings = [
            // With five columns, a new one starts at every quarter.
            PlacedReading(x: 0, value: 5),
            PlacedReading(x: 0.0625, value: 6),
            PlacedReading(x: 0.125, value: 8),
            PlacedReading(x: 0.1875, value: 2),
            PlacedReading(x: 0.21875, value: 4),
            PlacedReading(x: 0.25.nextDown, value: 3),
            // The second column has two readings, and the third has none.
            PlacedReading(x: 0.25, value: 7),
            PlacedReading(x: 0.375, value: 7),
            // The fourth column stays above everything before it.
            PlacedReading(x: 0.75, value: 20),
            PlacedReading(x: 0.8125, value: 30),
            PlacedReading(x: 0.875, value: 25),
            PlacedReading(x: 0.9375, value: 10),
            PlacedReading(x: 1.0.nextDown, value: 15),
            // Only the right edge itself is in the last column.
            PlacedReading(x: 1, value: 15),
        ]
        #expect(readings.thinned(columns: 5) == [0, 2, 3, 5, 6, 7, 8, 9, 11, 12, 13].map { readings[$0] })
    }

    @Test("With one column, the whole line is thinned together")
    func oneColumn() {
        let readings = [
            PlacedReading(x: 0, value: 5),
            PlacedReading(x: 0.25, value: 9),
            PlacedReading(x: 0.5, value: 6),
            PlacedReading(x: 0.75, value: 1),
            PlacedReading(x: 0.875, value: 2),
            PlacedReading(x: 1, value: 4),
        ]
        #expect(readings.thinned(columns: 1) == [0, 1, 3, 5].map { readings[$0] })
    }

    @Test("One or two readings are always kept, even when they are the same")
    func fewReadings() {
        let lines = [
            [PlacedReading(x: 0.5, value: 3)],
            [PlacedReading(x: 0, value: 3), PlacedReading(x: 0.125, value: 8)],
            [PlacedReading(x: 0, value: 8), PlacedReading(x: 0.125, value: 3)],
            [PlacedReading(x: 0, value: 3), PlacedReading(x: 1, value: 3)],
            [PlacedReading(x: 0.5, value: 3), PlacedReading(x: 0.5, value: 3)],
        ]
        for readings in lines {
            for columns in [1, 2, 5] {
                #expect(readings.thinned(columns: columns) == readings, "\(readings), \(columns) columns")
            }
        }
    }

    @Test("Nothing stays nothing")
    func noReadings() {
        for columns in [1, 5] {
            #expect([PlacedReading]().thinned(columns: columns).isEmpty, "\(columns) columns")
        }
    }
}
