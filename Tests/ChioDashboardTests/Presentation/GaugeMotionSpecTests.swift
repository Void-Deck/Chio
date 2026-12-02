@testable import ChioDashboard
import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for gauge travel in the Instruments and Metrics examples
// (EXAMPLE-MOTION-SPEC.md, "Gauges in the AgentDashboard examples" and
// observable checks 3–6). Real keys drive the examples on the run-loop
// harness's virtual clock. The needle or bar position is read back from the
// presented bar glyphs or the dial's braille dots; the readout is read as text.

/// One presented frame and its instant after the key press.
private struct GaugeFrame {
    let offset: Duration
    let lines: [String]
    let cells: [[RasterCell]]
}

/// The frames of one key-driven change, from the key frame to rest.
private struct GaugeRecording {
    let before: GaugeFrame
    /// The key frame first, then every further frame the harness presented.
    let frames: [GaugeFrame]
    let restedBeforeKey: Bool
    let cameToRest: Bool
    let nextWakeAfterRest: MonotonicInstant?
    let idleFrames: Int

    var keyFrame: GaugeFrame { frames[0] }
    var final: GaugeFrame { frames[frames.count - 1] }
    var furtherFrames: ArraySlice<GaugeFrame> { frames.dropFirst() }
}

/// How the scenario's gauges are drawn.
private enum GaugeLayout: Sendable {
    /// Bars on one row, left to right in reading order.
    case bars
    /// 20 × 5 dials under each reading's "<label> current" caption.
    case dials
}

/// One gauge's reading change, as the scenario's key makes it.
private struct GaugeReading: Sendable {
    /// The caption that names the gauge, such as "CPU".
    let label: String
    /// The normalized gauge positions before and after the key.
    let from: Double
    let to: Double
    /// The readout text before and after the key.
    let fromText: String
    let toText: String
}

/// One example scene and the key sequence that changes its reading.
///
/// `name` is for diagnostics only; the layout and readings drive the checks.
private struct GaugeScenario: Sendable, CustomTestStringConvertible {
    let name: String
    let size: CellSize
    let layout: GaugeLayout
    /// Every gauge the key changes, left to right.
    let readings: [GaugeReading]
    let setupKeys: [KeyPress]
    let key: KeyPress
    let scene: @MainActor @Sendable () -> AnyView

    var testDescription: String { name }
}

@MainActor
private enum GaugeMotion {
    static let travel = Duration.milliseconds(330)
    static let tolerance = Duration.milliseconds(33)
    /// SwiftTUI's animation frame cadence.
    static let cadence = Duration.milliseconds(33)

    /// SwiftTUI's `.easeOut` progress, the cubic Bézier (0, 0, 0.58, 1), at `offset` into `duration`.
    static func easeOut(_ offset: Duration, over duration: Duration) -> Double {
        let time = min(1, max(0, offset / duration))
        func x(_ s: Double) -> Double { 3 * (1 - s) * s * s * 0.58 + s * s * s }
        func y(_ s: Double) -> Double { 3 * (1 - s) * s * s + s * s * s }
        var low = 0.0, high = 1.0
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if x(middle) < time { low = middle } else { high = middle }
        }
        return y((low + high) / 2)
    }
    static let stepBound = 120
    nonisolated static let expanded = CellSize(width: 100, height: 30)

    static func root(_ view: some View, size: CellSize, reduceMotion: Bool) -> AnyView {
        let sized = view.environment(\.terminalSize, size)
        return reduceMotion ? AnyView(sized.environment(\.accessibilityReduceMotion, true)) : AnyView(sized)
    }

    static func runToRest<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        for _ in 0..<stepBound {
            guard try harness.advanceToNextWake() else { return }
        }
        Issue.record("The scene did not come to rest within \(stepBound) frames")
    }

    static func frame<Content: View>(_ harness: RunLoopTestHarness<Content>, since start: MonotonicInstant) -> GaugeFrame {
        GaugeFrame(offset: start.duration(to: harness.now), lines: harness.lines, cells: harness.frame.cells)
    }

    static func record(_ scenario: GaugeScenario, reduceMotion: Bool = false) throws -> GaugeRecording {
        let harness = try RunLoopTestHarness(size: scenario.size) {
            root(scenario.scene(), size: scenario.size, reduceMotion: reduceMotion)
        }
        defer { harness.shutdown() }
        try runToRest(harness)
        for key in scenario.setupKeys {
            try harness.press(key)
            try runToRest(harness)
        }
        let restedBeforeKey = harness.nextWake == nil
        let before = frame(harness, since: harness.now)
        try harness.press(scenario.key)
        let start = harness.now
        var frames = [frame(harness, since: start)]
        var cameToRest = false
        for _ in 0..<stepBound {
            guard try harness.advanceToNextWake() else {
                cameToRest = true
                break
            }
            frames.append(frame(harness, since: start))
        }
        let nextWake = harness.nextWake
        let idleFrames = cameToRest ? try harness.advance(by: .seconds(2)) : -1
        return GaugeRecording(before: before, frames: frames, restedBeforeKey: restedBeforeKey, cameToRest: cameToRest,
                              nextWakeAfterRest: nextWake, idleFrames: idleFrames)
    }

    // MARK: Reading bars

    /// The first row that draws a bar gauge.
    static func barRow(_ lines: [String]) -> Int? {
        lines.firstIndex { $0.contains("▰") || $0.contains("▱") || $0.contains("····") }
    }

    /// Each contiguous bar in `line`, as its glyphs, left to right.
    static func bars(_ line: String) -> [String] {
        var runs: [String] = []
        var current = ""
        for character in line {
            if character == "▰" || character == "▱" || character == "·" {
                current.append(character)
            } else if !current.isEmpty {
                runs.append(current)
                current = ""
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs.filter { $0.count > 3 }
    }

    /// The filled cells of each bar in the frame's bar row.
    static func fills(_ frame: GaugeFrame, row: Int) -> [Int] {
        guard row < frame.lines.count else { return [] }
        return bars(frame.lines[row]).map { bar in bar.filter { $0 == "▰" }.count }
    }

    /// Today's static rendering of a bar gauge's reading row at `width`.
    static func staticBar(position: Double?, width: Int) -> String {
        let rendered = DefaultRenderer().render(MeasurementGauge(position: position).style(.btop),
                                                proposal: ProposedSize(width: width, height: 1))
        return String((rendered.rasterSurface.lines.first ?? "").prefix(width))
    }

    // MARK: Reading the dial

    /// The braille dots of a dial plot, in plot pixels (two across and four down per cell).
    static func dialPixels(_ lines: [String], originRow: Int, originColumn: Int) -> [(x: Int, y: Int)] {
        var pixels: [(x: Int, y: Int)] = []
        // Braille bit order: dots 1–3 and 7 in the left column, 4–6 and 8 in the right.
        let bits: [(dx: Int, dy: Int)] = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]
        for cellY in 0..<5 {
            let row = originRow + cellY
            guard row < lines.count else { continue }
            let characters = Array(lines[row])
            for cellX in 0..<20 {
                let column = originColumn + cellX
                guard column < characters.count,
                      let scalar = characters[column].unicodeScalars.first,
                      (0x2800...0x28FF).contains(scalar.value) else { continue }
                let pattern = scalar.value - 0x2800
                for (bit, dot) in bits.enumerated() where pattern & (1 << UInt32(bit)) != 0 {
                    pixels.append((cellX * 2 + dot.dx, cellY * 4 + dot.dy))
                }
            }
        }
        return pixels
    }

    /// The needle's reading on a 20 × 5 dial, from the angle of its dots.
    ///
    /// The dial's semicircle is centred at the bottom middle of the plot. Dots well
    /// inside the arc belong to the needle; their mean angle gives its position.
    static func needlePosition(_ lines: [String], originRow: Int, originColumn: Int) -> Double? {
        let centre = (x: 20.0, y: 19.5)
        let radius = (x: 19.5, y: 19.0)
        let angles = dialPixels(lines, originRow: originRow, originColumn: originColumn).compactMap { pixel -> Double? in
            let dx = (Double(pixel.x) + 0.5 - centre.x)
            let dy = centre.y - (Double(pixel.y) + 0.5)
            let distance = ((dx / radius.x) * (dx / radius.x) + (dy / radius.y) * (dy / radius.y)).squareRoot()
            guard distance > 0.3, distance < 0.88 else { return nil }
            return atan2(dy, dx)
        }
        guard !angles.isEmpty else { return nil }
        let mean = angles.reduce(0, +) / Double(angles.count)
        return 1 - mean / Double.pi
    }

    /// A dial's origin: the row under its "<label> current" caption and the
    /// leftmost braille column of the dial rows within that caption's panel.
    static func dialOrigin(_ lines: [String], label caption: String) -> (row: Int, column: Int)? {
        let caption = caption + " current"
        guard let label = lines.firstIndex(where: { $0.contains(caption) }),
              let range = lines[label].range(of: caption) else { return nil }
        let captionColumn = lines[label].distance(from: lines[label].startIndex, to: range.lowerBound)
        // The caption sits one inset inside its panel; the dial centres within the panel's width.
        let panel = max(0, captionColumn - 1)..<(captionColumn + 45)
        let rows = (label + 1)...(label + 5)
        var leftmost: Int?
        for row in rows where row < lines.count {
            for (column, character) in lines[row].enumerated() where panel.contains(column) {
                if let scalar = character.unicodeScalars.first, (0x2801...0x28FF).contains(scalar.value) {
                    leftmost = min(leftmost ?? column, column)
                }
            }
        }
        return leftmost.map { (label + 1, $0) }
    }

    /// Today's static rendering of a target dial, as five rows of text.
    static func staticDial(position: Double, targetBand: MeasurementGauge.TargetBand) -> [String] {
        let rendered = DefaultRenderer().render(
            MeasurementGauge(position: position, targetBand: targetBand, style: .dial).style(.btop),
            proposal: ProposedSize(width: 20, height: 5))
        return rendered.rasterSurface.lines.prefix(5).map { String($0.prefix(20)) }
    }

    static func dialRows(_ lines: [String], origin: (row: Int, column: Int)) -> [String] {
        (origin.row..<(origin.row + 5)).map { row in
            guard row < lines.count else { return "" }
            return String(Array(lines[row]).dropFirst(origin.column).prefix(20))
        }
    }

    static func within(_ offset: Duration, of duration: Duration) -> Bool {
        offset >= duration - tolerance && offset <= duration + tolerance
    }
}

// MARK: Scenarios

private let next = KeyPress(.character("n"))

/// The Metrics key's change: CPU from 62% to 12%, RAM from 71% to 15%.
private let metricsReadings = [
    GaugeReading(label: "CPU", from: 0.62, to: 0.12, fromText: "62%", toText: "12%"),
    GaugeReading(label: "RAM", from: 0.71, to: 0.15, fromText: "71%", toText: "15%"),
]
/// The Metrics dials' target band.
private let metricsTargetBand = (lower: 0.45, upper: 0.60)

/// Instruments, expanded: two `n` presses reach 10.0 °C, and the key moves to 36.0 °C.
private let instruments = GaugeScenario(
    name: "Instruments bar 10.0 → 36.0 °C", size: GaugeMotion.expanded, layout: .bars,
    readings: [GaugeReading(label: "Temperature", from: 0.25, to: 0.9,
                            fromText: "10.0 °C", toText: "36.0 °C")],
    setupKeys: [next, next], key: next) { AnyView(InstrumentsExampleView()) }
/// Metrics bars: `n` moves both bars.
private let metricsBars = GaugeScenario(
    name: "Metrics bars CPU 62 → 12%, RAM 71 → 15%", size: GaugeMotion.expanded, layout: .bars,
    readings: metricsReadings, setupKeys: [], key: next) { AnyView(MetricsExampleView()) }
/// Metrics dials: the same reading change on target dials.
private let metricsDials = GaugeScenario(
    name: "Metrics dials CPU 62 → 12%, RAM 71 → 15%", size: GaugeMotion.expanded, layout: .dials,
    readings: metricsReadings, setupKeys: [], key: next) { AnyView(MetricsExampleView(gaugeStyle: .dial)) }

@MainActor
@Suite(.serialized)
struct GaugeMotionSpecTests {
    // MARK: Check 3: travel

    @Test("The bar travels through a fill strictly between the old and new readings and settles in 330 ms",
          arguments: [instruments, metricsBars])
    fileprivate func barTravels(_ scenario: GaugeScenario) throws {
        let recording = try GaugeMotion.record(scenario)
        let row = try #require(GaugeMotion.barRow(recording.final.lines))
        let old = GaugeMotion.fills(recording.before, row: row)
        let new = GaugeMotion.fills(recording.final, row: row)
        #expect(old.count == scenario.readings.count && new.count == scenario.readings.count,
                "\(scenario.name): found \(old.count) bar(s) before and \(new.count) after, expected \(scenario.readings.count)")
        // Every gauge the key changes must travel, not only the first.
        for (index, reading) in scenario.readings.enumerated() where index < old.count && index < new.count {
            let first = old[index], last = new[index]
            #expect(abs(last - first) >= 2,
                    "\(scenario.name) \(reading.label): the scenario must move the bar by two cells (\(first) to \(last))")
            let passes = recording.frames.compactMap { frame -> Int? in
                let fills = GaugeMotion.fills(frame, row: row)
                return index < fills.count ? fills[index] : nil
            }
            #expect(passes.contains { $0 > min(first, last) && $0 < max(first, last) },
                    "\(scenario.name) \(reading.label): no frame drew a fill strictly between \(first) and \(last): \(passes)")
        }
        #expect(recording.cameToRest, "\(scenario.name): the travel never came to rest")
        // A bar moves in whole cells, so with ease-out its last visible change can
        // come before the travel ends (spec check 3). The visible settle is the
        // frame after the last one that differs from the end fill: it must follow
        // the key frame and come no later than 363 ms.
        let lastChange = recording.frames.lastIndex { GaugeMotion.fills($0, row: row) != new }
            .flatMap { index in index + 1 < recording.frames.count ? recording.frames[index + 1].offset : nil }
        let settledAt = lastChange ?? .zero
        #expect(settledAt > .zero && settledAt <= GaugeMotion.travel + GaugeMotion.tolerance,
                "\(scenario.name): the bar settled visibly at \(settledAt), not after the key frame and by 363 ms")
        // The travel's end is measured from the scheduled frames.
        #expect(GaugeMotion.within(recording.final.offset, of: GaugeMotion.travel),
                "\(scenario.name): the last frame is at \(recording.final.offset), not 330 ms ± 33 ms")
    }

    @Test("The dial needle travels through an angle strictly between the old and new readings and settles in 330 ms")
    func needleTravels() throws {
        let scenario = metricsDials
        let recording = try GaugeMotion.record(scenario)
        let margin = 0.05
        var endRows: [[String]] = []
        var origins: [(row: Int, column: Int)] = []
        // Every dial the key changes must travel, not only the first.
        for reading in scenario.readings {
            let origin = try #require(GaugeMotion.dialOrigin(recording.final.lines, label: reading.label),
                                      "\(reading.label): no dial found")
            origins.append(origin)
            endRows.append(GaugeMotion.dialRows(recording.final.lines, origin: origin))
            let old = try #require(GaugeMotion.needlePosition(recording.before.lines, originRow: origin.row, originColumn: origin.column))
            let new = try #require(GaugeMotion.needlePosition(recording.final.lines, originRow: origin.row, originColumn: origin.column))
            // The reader itself must find the supplied endpoints.
            #expect(abs(old - reading.from) < 0.06, "\(reading.label): the needle reader found \(old) for \(reading.from)")
            #expect(abs(new - reading.to) < 0.06, "\(reading.label): the needle reader found \(new) for \(reading.to)")
            let passes = recording.frames.compactMap {
                GaugeMotion.needlePosition($0.lines, originRow: origin.row, originColumn: origin.column)
            }
            #expect(passes.contains { $0 > min(old, new) + margin && $0 < max(old, new) - margin },
                    "\(reading.label): no frame drew the needle strictly between \(old) and \(new): \(passes)")
        }
        // Scheduled end: the dial scenario's frames run for 330 ms ± 33 ms.
        #expect(GaugeMotion.within(recording.final.offset, of: GaugeMotion.travel),
                "the last dial frame is at \(recording.final.offset), not 330 ms ± 33 ms")

        // Timing per dial, so that a shortened dial fails even while the other
        // dial keeps the frames scheduled to 330 ms.
        //
        // The spec's curve is SwiftTUI's `.easeOut`, the cubic Bézier
        // (0, 0, 0.58, 1), and frames come at a 33 ms cadence. For each dial the
        // test finds the latest cadence frame at which a correct 330 ms needle
        // still rasterizes differently from that dial's settled static dial, and
        // requires the presented dial to differ there too. It also requires that
        // a 264 ms and a 280 ms travel would already draw the settled raster at
        // that frame, so the check rejects both. With these fixtures, static
        // renders of the 20 × 5 target dial give:
        //
        //   frame    CPU 62 → 12%                     RAM 71 → 15%
        //            330 ms   280 ms   264 ms         330 ms   280 ms   264 ms
        //   231 ms   0.185 ≠  0.144 ≠  0.133 =        0.223 ≠  0.177 ≠  0.165 ≠
        //   264 ms   0.151 ≠  0.123 =  0.120 =        0.185 ≠  0.153 =  0.150 =
        //   297 ms   0.129 =  0.120 =  0.120 =        0.160 =  0.150 =  0.150 =
        //
        // (position, then ≠ or = the settled dial.) The dial first differs from
        // its settled raster at about 0.137 for CPU and 0.160 for RAM. So both
        // check frames are 264 ms: the 330 ms needle is 0.014 (CPU) and 0.025
        // (RAM) short of settling there, and the 280 ms needle is 0.014 (CPU) and
        // 0.007 (RAM) inside the settled raster. Either guard below fails the test
        // if quantization ever removes that margin, instead of passing vacuously.
        let band = try MeasurementGauge.TargetBand(lowerBound: metricsTargetBand.lower, upperBound: metricsTargetBand.upper)
        for (index, reading) in scenario.readings.enumerated() where index < origins.count {
            let origin = origins[index], settled = endRows[index]
            let staticSettled = GaugeMotion.staticDial(position: reading.to, targetBand: band)
            func modelDial(at offset: Duration, travel: Duration) -> [String] {
                let progress = GaugeMotion.easeOut(offset, over: travel)
                return GaugeMotion.staticDial(position: reading.from + (reading.to - reading.from) * progress, targetBand: band)
            }
            let cadenceFrames = (1..<10).map { GaugeMotion.cadence * $0 }
            let checkFrame = cadenceFrames.last { modelDial(at: $0, travel: GaugeMotion.travel) != staticSettled }
            guard let checkFrame else {
                Issue.record("\(reading.label): no cadence frame separates a 330 ms needle from its settled dial; the check has no margin")
                continue
            }
            for shortened in [Duration.milliseconds(264), .milliseconds(280)] {
                #expect(modelDial(at: checkFrame, travel: shortened) == staticSettled,
                        "\(reading.label): a \(shortened) travel still differs from its settled dial at \(checkFrame); the check cannot reject it")
            }
            if let frame = recording.frames.first(where: { $0.offset == checkFrame }) {
                #expect(GaugeMotion.dialRows(frame.lines, origin: origin) != settled,
                        "\(reading.label): the dial already showed its settled raster at \(checkFrame); its travel is shorter than 330 ms")
            } else {
                Issue.record("\(reading.label): no frame was presented at \(checkFrame): \(recording.frames.map(\.offset))")
            }
            let settledAt = recording.frames.lastIndex { GaugeMotion.dialRows($0.lines, origin: origin) != settled }
                .flatMap { index in index + 1 < recording.frames.count ? recording.frames[index + 1].offset : nil }
            #expect(settledAt.map { $0 > .zero && $0 <= GaugeMotion.travel + GaugeMotion.tolerance } ?? false,
                    "\(reading.label): the dial reached its settled raster at \(String(describing: settledAt)), not after the key frame and by 363 ms")
        }
    }

    @Test("The readout, labels and history show the new reading on the key frame and never an intermediate one",
          arguments: [instruments, metricsBars, metricsDials])
    fileprivate func numbersChangeAtOnce(_ scenario: GaugeScenario) throws {
        let recording = try GaugeMotion.record(scenario)
        // Everything except the gauge plot itself must already be the end state.
        var plotRows: Set<Int> = []
        switch scenario.layout {
        case .dials:
            for reading in scenario.readings {
                if let origin = GaugeMotion.dialOrigin(recording.final.lines, label: reading.label) {
                    plotRows.formUnion(origin.row..<(origin.row + 5))
                }
            }
        case .bars:
            if let row = GaugeMotion.barRow(recording.final.lines) { plotRows = [row] }
        }
        #expect(!plotRows.isEmpty, "\(scenario.name): no gauge found")
        for frame in recording.frames {
            let differing = recording.final.lines.indices.filter { row in
                !plotRows.contains(row) && (row >= frame.lines.count || frame.lines[row] != recording.final.lines[row])
            }
            #expect(differing.isEmpty,
                    "\(scenario.name): at \(frame.offset) rows \(differing) differ from the end state: \(differing.prefix(3).map { frame.lines[$0] })")
        }
        let text = recording.keyFrame.lines.joined(separator: "\n")
        for reading in scenario.readings {
            // The Instruments destination matches its independent maximum reference.
            let readoutText = text.replacingOccurrences(of: "Maximum \(reading.toText)", with: "")
            #expect(readoutText.contains(reading.toText), "\(scenario.name): the key frame does not read \(reading.toText)")
            #expect(!text.contains(reading.fromText), "\(scenario.name): the key frame still reads \(reading.fromText)")
        }
    }

    // MARK: Switches at once

    @Test("A reading that becomes or stops being missing, and a target band change, switch at once")
    func missingAndBandSwitchAtOnce() throws {
        let cases: [(String, [KeyPress], KeyPress)] = [
            ("reading becomes missing", [], KeyPress(.character("m"))),
            ("reading appears from missing", [KeyPress(.character("m"))], KeyPress(.character("m"))),
            ("target band removed", [], KeyPress(.character("b"))),
        ]
        for (name, setup, key) in cases {
            let scenario = GaugeScenario(name: name, size: GaugeMotion.expanded, layout: .bars, readings: [],
                                         setupKeys: setup, key: key) {
                AnyView(InstrumentsExampleView())
            }
            let recording = try GaugeMotion.record(scenario)
            let row = try #require(GaugeMotion.barRow(recording.final.lines))
            // The reading row and the target row beneath it.
            let gaugeRows = [row, row + 1].filter { $0 < recording.final.lines.count }
            #expect(gaugeRows.map { recording.before.lines[$0] } != gaugeRows.map { recording.final.lines[$0] },
                    "\(name): the key changed nothing in the gauge")
            for frame in recording.frames {
                let rows = gaugeRows.map { $0 < frame.lines.count ? frame.lines[$0] : "" }
                #expect(rows == gaugeRows.map { recording.final.lines[$0] },
                        "\(name): at \(frame.offset) the gauge is not yet its end state: \(rows)")
            }
            #expect(recording.final.lines == recording.keyFrame.lines, "\(name): the text changed after the key frame")
        }
    }

    // MARK: Check 4: reduced motion

    @Test("Reduced motion shows the new reading on the key frame with no further frames",
          arguments: [instruments, metricsBars, metricsDials])
    fileprivate func reducedMotionLandsOnKeyFrame(_ scenario: GaugeScenario) throws {
        let reduced = try GaugeMotion.record(scenario, reduceMotion: true)
        let settled = try GaugeMotion.record(scenario)
        #expect(reduced.furtherFrames.isEmpty,
                "\(scenario.name): reduced motion presented \(reduced.furtherFrames.count) further frame(s)")
        #expect(reduced.keyFrame.lines == settled.final.lines,
                "\(scenario.name): the reduced-motion key frame is not the end state")
        #expect(reduced.keyFrame.lines != reduced.before.lines, "\(scenario.name): the key changed nothing on screen")
    }

    // MARK: Check 5: idle

    @Test("Nothing wakes once the gauge has settled", arguments: [instruments, metricsBars, metricsDials])
    fileprivate func noIdleWake(_ scenario: GaugeScenario) throws {
        let recording = try GaugeMotion.record(scenario)
        #expect(recording.restedBeforeKey, "\(scenario.name): a wake was armed at rest before the key")
        #expect(recording.cameToRest, "\(scenario.name): the change never came to rest")
        #expect(recording.nextWakeAfterRest == nil, "\(scenario.name): a wake is still armed after settling")
        #expect(recording.idleFrames == 0, "\(scenario.name): \(recording.idleFrames) frame(s) while idle")
    }

    // MARK: Check 6: settled frame

    @Test("The settled bars equal today's static gauge rendering of the end reading", arguments: [instruments, metricsBars])
    fileprivate func barsSettleToStaticRendering(_ scenario: GaugeScenario) throws {
        let recording = try GaugeMotion.record(scenario)
        let row = try #require(GaugeMotion.barRow(recording.final.lines))
        let bars = GaugeMotion.bars(recording.final.lines[row])
        let positions = scenario.readings.map(\.to)
        #expect(bars.count == positions.count, "\(scenario.name): found \(bars.count) bar(s)")
        for (bar, position) in zip(bars, positions) {
            #expect(bar == GaugeMotion.staticBar(position: position, width: bar.count),
                    "\(scenario.name): the settled bar \(bar) is not the static bar for \(position)")
        }
        let reduced = try GaugeMotion.record(scenario, reduceMotion: true)
        #expect(recording.final.cells == reduced.keyFrame.cells,
                "\(scenario.name): the settled frame differs from the end state applied at once")
    }

    @Test("The settled dial equals today's static dial rendering of the end reading")
    func dialSettlesToStaticRendering() throws {
        let recording = try GaugeMotion.record(metricsDials)
        let band = try MeasurementGauge.TargetBand(lowerBound: metricsTargetBand.lower, upperBound: metricsTargetBand.upper)
        for reading in metricsDials.readings {
            let origin = try #require(GaugeMotion.dialOrigin(recording.final.lines, label: reading.label),
                                      "\(reading.label): no dial found")
            #expect(GaugeMotion.dialRows(recording.final.lines, origin: origin)
                        == GaugeMotion.staticDial(position: reading.to, targetBand: band),
                    "the settled \(reading.label) dial differs from the static dial at \(reading.to)")
        }
        let reduced = try GaugeMotion.record(metricsDials, reduceMotion: true)
        #expect(recording.final.cells == reduced.keyFrame.cells,
                "the settled frame differs from the end state applied at once")
    }

    // MARK: Semantics through a hosted session

    /// Records a hosted reading change and returns the frames presented after the key.
    private func hostedChange(_ app: GaugeExample, setupKeys: Int, until destination: String) async throws -> (before: SemanticHostFrame, frames: [SemanticHostFrame]) {
        let recorder = GaugeHostedFrames()
        let surface = HostedRasterSurface(surfaceSize: GaugeMotion.expanded, appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: GaugeSpecApp(app), sceneID: "gauge-motion-spec", surface: surface)
        let run = Task { try await session.start() }
        do {
            let initial = try await recorder.wait(after: nil, description: "the first frame") { _ in true }
            for _ in 0..<setupKeys {
                await recorder.waitUntilQuiet()
                session.send(.key(.character("n")))
            }
            await recorder.waitUntilQuiet()
            let before = recorder.frames.last ?? initial
            let rested = before.sequence
            session.send(.key(.character("n")))
            _ = try await recorder.wait(after: rested, description: destination) {
                $0.accessibilityText.contains { $0.contains(destination) }
            }
            await recorder.waitUntilQuiet()
            session.stop()
            _ = try? await run.value
            return (before, recorder.frames.filter { $0.sequence > rested })
        } catch {
            session.stop()
            _ = try? await run.value
            throw error
        }
    }

    @Test("Hosted semantics: readouts and gauge values state only the new reading during the travel",
          arguments: [GaugeExample.instruments, .metrics])
    fileprivate func hostedSemanticsShowDestination(_ app: GaugeExample) async throws {
        let hosted: (before: SemanticHostFrame, frames: [SemanticHostFrame])
        let expected: [String]
        let stale: [String]
        switch app {
        case .instruments:
            hosted = try await hostedChange(app, setupKeys: 2, until: "Temperature: 36.0 °C")
            expected = ["36.0 °C", "Temperature: 36.0 °C", "Measurement position: 0.9 of 1."]
            stale = ["10.0 °C"]
        case .metrics:
            hosted = try await hostedChange(app, setupKeys: 0, until: "CPU utilization: 12 percent")
            expected = ["CPU utilization: 12 percent", "RAM utilization: 15 percent",
                        "Measurement position: 0.12 of 1.", "Measurement position: 0.15 of 1."]
            stale = ["CPU utilization: 62", "RAM utilization: 71", "Measurement position: 0.62", "Measurement position: 0.71"]
        }
        let frames = hosted.frames
        #expect(!frames.isEmpty, "\(app): no hosted frame followed the key")
        // A hosted session cannot guarantee a mid-motion frame: one render of
        // these examples can take longer than the whole 330 ms travel, notably in
        // debug builds, so the first frame after the key may already be the
        // destination. Any mid-travel frame is reported here, and the semantics
        // assertions below cover every hosted frame after the key, that one
        // included. The run-loop harness tests cover intermediate frames
        // deterministically; deterministic intermediate-state semantics are
        // covered by supplementary renders of the example wrappers.
        let rasters = frames.map { GaugeFrame(offset: .zero, lines: $0.raster.lines, cells: $0.raster.cells) }
        let before = GaugeFrame(offset: .zero, lines: hosted.before.raster.lines, cells: hosted.before.raster.cells)
        if let last = rasters.last, let row = GaugeMotion.barRow(last.lines),
           let old = GaugeMotion.fills(before, row: row).first, let new = GaugeMotion.fills(last, row: row).first {
            let fills = rasters.compactMap { GaugeMotion.fills($0, row: row).first }
            let intermediate = fills.filter { $0 > min(old, new) && $0 < max(old, new) }
            if intermediate.isEmpty {
                print("hosted \(app): no mid-travel frame observed (fill \(old) → \(new); frames: \(fills))")
            } else {
                print("hosted \(app): \(intermediate.count) mid-travel frame(s) observed and checked (fill \(old) → \(new); frames: \(fills))")
            }
        } else {
            Issue.record("\(app): the hosted frames have no readable bar")
        }
        let final = Set(frames.last?.accessibilityText ?? [])
        for frame in frames {
            let text = frame.accessibilityText
            for value in expected {
                #expect(text.contains { $0.contains(value) }, "\(app): hosted frame \(frame.sequence) does not state \"\(value)\"")
            }
            #expect(!text.contains { line in stale.contains { line.contains($0) } },
                    "\(app): hosted frame \(frame.sequence) still states the old reading")
            let differing = Set(text).symmetricDifference(final)
            #expect(differing.isEmpty,
                    "\(app): hosted frame \(frame.sequence) states text that differs from the settled frame: \(differing.prefix(4))")
        }
    }
}

/// The gauge example a hosted test runs.
fileprivate enum GaugeExample: String, Sendable, CustomTestStringConvertible {
    case instruments, metrics
    var testDescription: String { rawValue }
}

/// A hosted scene for one gauge example.
private struct GaugeSpecApp {
    let example: GaugeExample
    nonisolated init() { example = .instruments }
    nonisolated init(_ example: GaugeExample) { self.example = example }
}

extension GaugeSpecApp: App {
    var body: some Scene {
        WindowGroup(id: "gauge-motion-spec") {
            switch example {
            case .instruments: AnyView(InstrumentsExampleView())
            case .metrics: AnyView(MetricsExampleView())
            }
        }.exitOnKeys([])
    }
}

/// Collects every hosted frame a session presents.
@MainActor
private final class GaugeHostedFrames {
    private(set) var frames: [SemanticHostFrame] = []
    var latestSequence: UInt64? { frames.last?.sequence }

    func receive(_ frame: SemanticHostFrame) { frames.append(frame) }

    func wait(after sequence: UInt64?, description: String, timeout: Duration = .seconds(30),
              matching predicate: (SemanticHostFrame) -> Bool) async throws -> SemanticHostFrame {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if let frame = frames.first(where: { frame in (sequence.map { frame.sequence > $0 } ?? true) && predicate(frame) }) {
                return frame
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw GaugeHostedTimeout(description: description)
    }

    /// Waits until no frame has arrived for `quiet`, to let a travel finish presenting.
    func waitUntilQuiet(quiet: Duration = .milliseconds(1_000), limit: Duration = .seconds(30)) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: limit)
        var count = frames.count
        var lastChange = clock.now
        while clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            if frames.count != count {
                count = frames.count
                lastChange = clock.now
            } else if lastChange.duration(to: clock.now) >= quiet {
                return
            }
        }
    }
}

private struct GaugeHostedTimeout: Error, CustomStringConvertible {
    let description: String
}

private extension SemanticHostFrame {
    /// Every accessibility label and value the frame states.
    var accessibilityText: [String] {
        semantics.accessibilityNodes.flatMap { node in
            [node.label, node.properties?.valueDescription].compactMap { $0 }
        }
    }
}
