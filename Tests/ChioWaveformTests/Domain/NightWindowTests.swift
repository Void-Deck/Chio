@testable import WaveformExample
import Testing

/// Supplementary implementer checks for application-owned navigation.
struct NightWindowTests {
    @Test func fittingAndPan() {
        #expect(NightWindow(start: -100, length: .twoMinutes).start == 0)
        let end = NightWindow(start: 28_800, length: .twoMinutes)
        #expect(end.start == 28_680)
        #expect(end.end == 28_800)
        #expect(end.panned(1).start == 28_680)
        let window = NightWindow(start: 600, length: .twoMinutes)
        #expect(window.panned(1).start == 630)
        #expect(window.panned(-1).start == 570)
        #expect(window.start == 600)
        #expect(window.indices == 15_000..<18_000)
    }

    @Test func zoomRetainsCenterAtEdges() {
        let night = NightWindow(start: 0, length: .night, zoomCenterSecond: 7140)
        let hour = night.zoomed(1)
        let ten = hour.zoomed(1)
        let two = ten.zoomed(1)
        #expect(hour.start == 5340)
        #expect(ten.start == 6840)
        #expect(two.start == 7080)
        #expect(two.clockRange == "00:29:00–00:31:00")
        #expect(two.zoomed(-1).start == 6840)
        #expect(night.zoomed(-1).length == .night)
        #expect(NightWindow(start: 0, length: .thirtySeconds).zoomed(1).length == .thirtySeconds)
    }

    @Test func displayedIntervalRetainsSubsecondPositionAndLength() throws {
        let interval = try NightWindow.displayInterval(start: 600.125, length: 65.0625)
        #expect(interval.range.lowerBound == .microseconds(600_125_000))
        #expect(interval.range.upperBound == .microseconds(665_187_500))
    }

    @Test func displayedIntervalFitsBothNightEdges() throws {
        let night = try NightWindow.displayInterval(start: -0.5, length: 28_801)
        #expect(night.range.lowerBound == .zero)
        #expect(night.range.upperBound == .seconds(28_800))

        let end = try NightWindow.displayInterval(start: 28_799.5, length: 30.5)
        #expect(end.range.lowerBound == .milliseconds(28_769_500))
        #expect(end.range.upperBound == .seconds(28_800))
    }
}
