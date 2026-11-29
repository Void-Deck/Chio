@testable import WaveformExample
import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for the Waveform example glide (EXAMPLE-MOTION-SPEC.md,
// "Waveform example" and observable checks 1, 2, 4, 5 and 6). They drive the
// example with real keys on the run-loop harness's virtual clock and read only
// presented output: the header text, the event-count line, the overview
// highlight brackets and the braille cells of the flow plot.

/// One presented frame and its instant after the key press.
private struct NightFrame {
    let offset: Duration
    let lines: [String]
    let cells: [[RasterCell]]
}

/// The frames of one key-driven change, from the key frame to rest.
private struct NightRecording {
    let beforeLines: [String]
    let beforeCells: [[RasterCell]]
    /// The key frame first, then every further frame the harness presented.
    let frames: [NightFrame]
    let restedBeforeKey: Bool
    let cameToRest: Bool
    let nextWakeAfterRest: MonotonicInstant?
    let idleFrames: Int

    var keyFrame: NightFrame { frames[0] }
    var final: NightFrame { frames[frames.count - 1] }
    var furtherFrames: ArraySlice<NightFrame> { frames.dropFirst() }
}

/// A Waveform example key and the window the example's own navigation gives for it.
private enum NightKey: String, CaseIterable, CustomTestStringConvertible {
    case panRight = "→", panLeft = "←", zoomIn = "+", zoomOut = "−", event = "e"

    var press: KeyPress {
        switch self {
        case .panRight: KeyPress(.arrowRight)
        case .panLeft: KeyPress(.arrowLeft)
        case .zoomIn: KeyPress(.character("+"))
        case .zoomOut: KeyPress(.character("-"))
        case .event: KeyPress(.character("e"))
        }
    }

    func target(from window: NightWindow, night: SyntheticNight) -> NightWindow {
        switch self {
        case .panRight: window.panned(1)
        case .panLeft: window.panned(-1)
        case .zoomIn: window.zoomed(1)
        case .zoomOut: window.zoomed(-1)
        case .event: night.nextEventWindow(after: window)
        }
    }

    var testDescription: String { rawValue }
}

@MainActor
private enum NightMotion {
    static let size = CellSize(width: 120, height: 34)
    static let glide = Duration.milliseconds(264)
    static let tolerance = Duration.milliseconds(33)
    static let stepBound = 120
    /// 00:30, one hour: pans move the overview highlight by several columns.
    static let start = NightWindow(start: 7140, length: .hour)

    static func root(_ night: SyntheticNight, _ window: NightWindow, appearance: NightCommand.Appearance = .default,
                     compare: Bool = false, reduceMotion: Bool) -> AnyView {
        let view = NightExampleView(night: night, window: window, appearance: appearance, compare: compare)
        return reduceMotion ? AnyView(view.environment(\.accessibilityReduceMotion, true)) : AnyView(view)
    }

    static func runToRest<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        for _ in 0..<stepBound {
            guard try harness.advanceToNextWake() else { return }
        }
        Issue.record("The scene did not come to rest within \(stepBound) frames")
    }

    static func frame<Content: View>(_ harness: RunLoopTestHarness<Content>, since start: MonotonicInstant) -> NightFrame {
        NightFrame(offset: start.duration(to: harness.now), lines: harness.lines, cells: harness.frame.cells)
    }

    /// Records `key` from `window`, at rest, through to rest again.
    static func record(_ night: SyntheticNight, from window: NightWindow, key: KeyPress,
                       reduceMotion: Bool = false) throws -> NightRecording {
        let harness = try RunLoopTestHarness(size: size) { root(night, window, reduceMotion: reduceMotion) }
        defer { harness.shutdown() }
        try runToRest(harness)
        let restedBeforeKey = harness.nextWake == nil
        let beforeLines = harness.lines
        let beforeCells = harness.frame.cells
        try harness.press(key)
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
        return NightRecording(beforeLines: beforeLines, beforeCells: beforeCells, frames: frames,
                              restedBeforeKey: restedBeforeKey, cameToRest: cameToRest,
                              nextWakeAfterRest: nextWake, idleFrames: idleFrames)
    }

    /// Today's static rendering: the example built fresh in `window` and run to rest.
    static func reference(_ night: SyntheticNight, _ window: NightWindow, appearance: NightCommand.Appearance = .default,
                          compare: Bool = false, reduceMotion: Bool = false) throws -> NightFrame {
        let harness = try RunLoopTestHarness(size: size) {
            root(night, window, appearance: appearance, compare: compare, reduceMotion: reduceMotion)
        }
        defer { harness.shutdown() }
        try runToRest(harness)
        return NightFrame(offset: .zero, lines: harness.lines, cells: harness.frame.cells)
    }

    // MARK: Reading public output

    /// The header row: clock range, window length and theme.
    static let headerRow = 1

    /// The overview highlight row, directly above the whole-night axis caption.
    static func overviewRow(_ lines: [String]) -> Int? {
        lines.firstIndex { $0.contains("whole night") }.map { $0 - 1 }
    }

    /// The column of the overview highlight's left bracket, which follows the
    /// displayed window start.
    static func highlightStart(_ lines: [String]) -> Int? {
        guard let row = overviewRow(lines), row >= 0, row < lines.count else { return nil }
        let characters = Array(lines[row])
        return characters.firstIndex(of: "[") ?? characters.firstIndex(of: "│")
    }

    /// The event-count line at the top of the flow box.
    static func eventRow(_ lines: [String]) -> Int? {
        lines.firstIndex { $0.contains("Events ·") || $0.contains("no events") }
    }

    /// The flow plot's rows: below the event-count line, above the flow box's bottom border.
    static func flowRows(_ lines: [String]) -> Range<Int>? {
        guard let events = eventRow(lines) else { return nil }
        guard let bottom = lines.indices.first(where: { $0 > events && lines[$0].hasPrefix("╰") }) else { return nil }
        return (events + 1)..<bottom
    }

    static func cells(in frame: NightFrame, rows: Range<Int>) -> [[RasterCell]] {
        rows.filter { $0 < frame.cells.count }.map { frame.cells[$0] }
    }

    static func cells(in frame: NightFrame, rows: ClosedRange<Int>) -> [[RasterCell]] {
        cells(in: frame, rows: rows.lowerBound..<(rows.upperBound + 1))
    }

    /// 22:31, one hour: a pan changes the automatic pressure range.
    static let nightStart = NightWindow(start: 0, length: .hour)

    static func differingCells(_ first: [[RasterCell]], _ second: [[RasterCell]]) -> Int {
        var count = abs(first.count - second.count)
        for (left, right) in zip(first, second) {
            count += abs(left.count - right.count) + zip(left, right).filter { $0 != $1 }.count
        }
        return count
    }

    /// A plot row's axis label column: four cells after the box border and inset.
    nonisolated static let labelColumns = 2..<6
    /// The first plot column: border, inset, four label cells and one space.
    nonisolated static let plotStart = 7

    static func label(_ line: String) -> String {
        let characters = Array(line)
        guard characters.count >= labelColumns.upperBound else { return "" }
        return String(characters[labelColumns]).trimmingCharacters(in: .whitespaces)
    }

    static func axisLabels(_ frame: NightFrame, rows: Range<Int>) -> [String] {
        rows.filter { $0 < frame.lines.count }.map { label(frame.lines[$0]) }
    }

    /// The pressure box: its title row through its bottom border.
    static func pressureBoxRows(_ lines: [String]) -> Range<Int>? {
        guard let title = lines.firstIndex(where: { $0.contains("Pressure ·") }),
              let bottom = lines.indices.first(where: { $0 > title && lines[$0].hasPrefix("╰") }) else { return nil }
        return title..<bottom
    }

    /// The printed pressure range and the plot rows it labels (upper label on the
    /// first plot row, lower label on the last).
    static func pressureAxis(_ lines: [String]) -> PressureAxis? {
        guard let box = pressureBoxRows(lines) else { return nil }
        let labelled = box.dropFirst().compactMap { row in Int(label(lines[row])).map { (row, $0) } }
        guard let top = labelled.first, let bottom = labelled.last, top.0 < bottom.0 else { return nil }
        return PressureAxis(upper: top.1, lower: bottom.1, rows: top.0...bottom.0)
    }

    /// The plot's width in cells: from the first plot column to the inset before the right border.
    static func plotWidth(_ frame: NightFrame) -> Int {
        max(0, (frame.cells.first?.count ?? 0) - 2 - plotStart)
    }

    /// The pressure plot's glyphs, row by row, under its printed axis.
    static func pressurePlot(_ frame: NightFrame, axis: PressureAxis) -> [String] {
        let width = plotWidth(frame)
        return axis.rows.map { row in
            guard row < frame.cells.count else { return "" }
            return String(frame.cells[row].dropFirst(plotStart).prefix(width).map(\.character))
        }
    }

    /// Today's public `Waveform` rendering of the pressure samples in `window`,
    /// on the fixed scale that `axis` prints.
    static func staticPressure(_ night: SyntheticNight, _ window: NightWindow, axis: PressureAxis,
                               width: Int) throws -> [String] {
        let samples = try night.waveformPressure.get()
        let interval = try HistoryInterval(start: .seconds(window.start), end: .seconds(window.end))
        let scale = try WaveformScale.fixed(lower: Double(axis.lower), upper: Double(axis.upper))
        let rendered = DefaultRenderer().render(
            Waveform(samples, window: interval, scale: scale, mode: .magnitude).style(.default),
            proposal: ProposedSize(width: width, height: axis.rows.count))
        let lines = rendered.rasterSurface.cells.map { String($0.prefix(width).map(\.character)) }
        return Array(lines.prefix(axis.rows.count))
    }

    static func pressureBox(_ frame: NightFrame) -> (hasNotice: Bool, hasTrace: Bool) {
        guard let rows = pressureBoxRows(frame.lines) else { return (false, false) }
        let text = rows.map { frame.lines[$0] }
        let hasNotice = text.contains { $0.contains("no known pressure samples") }
        let hasTrace = rows.contains { row in
            row < frame.cells.count && frame.cells[row].contains { cell in
                cell.character.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
            }
        }
        return (hasNotice, hasTrace)
    }
}

/// A pressure axis as printed: whole cmH₂O labels at the top and bottom plot rows.
private struct PressureAxis {
    let upper: Int
    let lower: Int
    let rows: ClosedRange<Int>

    func shifted(by amount: Int) -> Self { Self(upper: upper + amount, lower: lower + amount, rows: rows) }
}

/// Checks that printed pressure labels are the scale the drawn trace uses.
///
/// Magnitude mode fills each braille dot column up from the bottom to the
/// column's maximum, placed on the labelled scale. For each candidate window
/// start this predicts every column's top dot from the supplied samples under
/// the printed labels, and returns the closest mean distance in dots. A trace
/// drawn on a different scale than its labels cannot match any window.
private struct PressureScaleReader {
    static let threshold = 0.5
    /// The highest supplied pressure in each second of the night; `nil` inside gaps.
    let secondMaxima: [Double?]
    let length: Int
    let starts: [Int]

    init(night: SyntheticNight, length: Int, starts: ClosedRange<Int>) {
        let rate = SyntheticNight.sampleRate
        secondMaxima = (0..<SyntheticNight.seconds).map { second in
            night.pressure[(second * rate)..<((second + 1) * rate)].compactMap { $0 }.max().map(Double.init)
        }
        self.length = length
        let lower = max(0, starts.lowerBound - 120)
        let upper = min(SyntheticNight.seconds - length, starts.upperBound + 120)
        self.starts = Array(lower...upper)
    }

    /// The top lit dot of each dot column in the pressure plot, or `nil` for an empty column.
    static func topDots(_ frame: NightFrame, rows: ClosedRange<Int>) -> [Int?] {
        guard let width = frame.cells.first?.count else { return [] }
        let plotColumns = NightMotion.plotStart..<(width - 2)
        var tops = [Int?](repeating: nil, count: plotColumns.count * 2)
        let bits: [(dx: Int, dy: Int)] = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]
        for (cellY, row) in rows.enumerated() where row < frame.cells.count {
            for (cellX, column) in plotColumns.enumerated() where column < frame.cells[row].count {
                guard let scalar = frame.cells[row][column].character.unicodeScalars.first,
                      (0x2800...0x28FF).contains(scalar.value) else { continue }
                let pattern = scalar.value - 0x2800
                for (bit, dot) in bits.enumerated() where pattern & (1 << UInt32(bit)) != 0 {
                    let index = cellX * 2 + dot.dx
                    let y = cellY * 4 + dot.dy
                    tops[index] = min(tops[index] ?? y, y)
                }
            }
        }
        return tops
    }

    func bestMismatch(_ frame: NightFrame, axis: PressureAxis) -> Double {
        bestMatch(frame, axis: axis).mismatch
    }

    /// The window start, in whole seconds, whose samples best explain the drawn
    /// trace under the printed labels, with its mean mismatch in dots.
    func bestMatch(_ frame: NightFrame, axis: PressureAxis) -> (start: Int?, mismatch: Double) {
        let observed = Self.topDots(frame, rows: axis.rows)
        let height = axis.rows.count * 4
        let upper = Double(axis.upper), lower = Double(axis.lower)
        guard !observed.isEmpty, upper > lower else { return (nil, .infinity) }
        var best = Double.infinity
        var bestStart: Int?
        let columns = observed.count
        for start in starts {
            var total = 0.0
            var compared = 0
            for column in 0..<columns {
                guard let top = observed[column] else { continue }
                let from = Double(start) + Double(column * length) / Double(columns)
                let to = Double(start) + Double((column + 1) * length) / Double(columns)
                let seconds = Int(from.rounded(.down))..<min(SyntheticNight.seconds, Int(to.rounded(.up)))
                guard let maximum = seconds.compactMap({ secondMaxima[$0] }).max() else { continue }
                let predicted: Int
                if maximum <= lower { predicted = height - 1 }
                else if maximum >= upper { predicted = 0 }
                else { predicted = Int(((upper - maximum) / (upper - lower) * Double(height - 1)).rounded()) }
                total += Double(abs(predicted - top))
                compared += 1
            }
            if compared > 0, total / Double(compared) < best {
                best = total / Double(compared)
                bestStart = start
            }
        }
        return (bestStart, best)
    }
}

@MainActor
@Suite(.serialized)
struct NightExampleMotionSpecTests {
    private let night = SyntheticNight.synthetic()

    // MARK: Check 1: pan glides

    @Test("Pan glides the displayed window for 264 ms through a start strictly between the old and new starts")
    func panGlides() throws {
        let recording = try NightMotion.record(night, from: NightMotion.start, key: NightKey.panRight.press)
        #expect(recording.cameToRest, "the glide never came to rest")
        #expect(!recording.furtherFrames.isEmpty, "no frame was scheduled after the key frame; the window did not glide")
        let last = recording.final.offset
        #expect(last >= NightMotion.glide - NightMotion.tolerance && last <= NightMotion.glide + NightMotion.tolerance,
                "the last frame is at \(last), not 264 ms ± 33 ms")

        let starts = recording.frames.compactMap { NightMotion.highlightStart($0.lines) }
        let old = try #require(NightMotion.highlightStart(recording.beforeLines))
        let new = try #require(NightMotion.highlightStart(recording.final.lines))
        #expect(new - old >= 2, "the scenario must move the highlight by at least two columns (\(old) to \(new))")
        #expect(starts.contains { $0 > old && $0 < new },
                "no frame drew the overview highlight strictly between columns \(old) and \(new): \(starts)")

        // The plotted flow window itself: an intermediate raster that is neither endpoint.
        let rows = try #require(NightMotion.flowRows(recording.final.lines))
        let before = NightFrame(offset: .zero, lines: recording.beforeLines, cells: recording.beforeCells)
        let start = NightMotion.cells(in: before, rows: rows)
        let end = NightMotion.cells(in: recording.final, rows: rows)
        let intermediate = recording.frames.dropLast().contains { frame in
            let cells = NightMotion.cells(in: frame, rows: rows)
            return cells != start && cells != end
        }
        #expect(intermediate, "no frame plotted a flow raster different from both the old and the new window")
    }

    @Test("Pan shows the new header, length and event counts on the key frame and never an intermediate time")
    func panNumbersChangeAtOnce() throws {
        let target = NightKey.panRight.target(from: NightMotion.start, night: night)
        let recording = try NightMotion.record(night, from: NightMotion.start, key: NightKey.panRight.press)
        let expectedHeader = "\(target.clockRange) · \(target.length.rawValue) · default"
        #expect(recording.beforeLines[NightMotion.headerRow].hasPrefix(NightMotion.start.clockRange),
                "the scenario does not start from the expected header")
        let reference = try NightMotion.reference(night, target)
        let eventRow = try #require(NightMotion.eventRow(reference.lines))
        for frame in recording.frames {
            #expect(frame.lines[NightMotion.headerRow].trimmingTrailingSpaces == expectedHeader,
                    "at \(frame.offset) the header reads \"\(frame.lines[NightMotion.headerRow])\"")
            #expect(frame.lines[eventRow] == reference.lines[eventRow],
                    "at \(frame.offset) the event counts read \"\(frame.lines[eventRow])\"")
        }
    }

    @Test("Zoom and event jump glide the displayed window for 264 ms", arguments: [NightKey.zoomIn, .zoomOut, .event])
    fileprivate func otherNavigationGlides(_ key: NightKey) throws {
        let window = key == .zoomOut ? NightWindow(start: 7140, length: .tenMinutes) : NightMotion.start
        let recording = try NightMotion.record(night, from: window, key: key.press)
        #expect(recording.cameToRest, "\(key): the glide never came to rest")
        #expect(!recording.furtherFrames.isEmpty, "\(key): no frame was scheduled after the key frame")
        let last = recording.final.offset
        #expect(last >= NightMotion.glide - NightMotion.tolerance && last <= NightMotion.glide + NightMotion.tolerance,
                "\(key): the last frame is at \(last), not 264 ms ± 33 ms")
        let rows = try #require(NightMotion.flowRows(recording.final.lines))
        let before = NightFrame(offset: .zero, lines: recording.beforeLines, cells: recording.beforeCells)
        let start = NightMotion.cells(in: before, rows: rows)
        let end = NightMotion.cells(in: recording.final, rows: rows)
        #expect(recording.frames.dropLast().contains { frame in
            let cells = NightMotion.cells(in: frame, rows: rows)
            return cells != start && cells != end
        }, "\(key): no frame plotted a flow raster different from both endpoints")
        let target = key.target(from: window, night: night)
        let header = "\(target.clockRange) · \(target.length.rawValue) · default"
        for frame in recording.frames {
            #expect(frame.lines[NightMotion.headerRow].trimmingTrailingSpaces == header,
                    "\(key): at \(frame.offset) the header reads \"\(frame.lines[NightMotion.headerRow])\"")
        }
    }

    // MARK: Check 2: retarget

    @Test("A second pan mid-glide continues forward from the displayed window and never moves it backwards")
    func retargetNeverMovesBackwards() throws {
        let first = NightKey.panRight.target(from: NightMotion.start, night: night)
        let second = NightKey.panRight.target(from: first, night: night)
        let harness = try RunLoopTestHarness(size: NightMotion.size) {
            NightMotion.root(night, NightMotion.start, reduceMotion: false)
        }
        defer { harness.shutdown() }
        try NightMotion.runToRest(harness)
        let origin = harness.now
        var frames = [NightMotion.frame(harness, since: origin)]
        try harness.press(NightKey.panRight.press)
        frames.append(NightMotion.frame(harness, since: origin))
        var midGlide = true
        for _ in 0..<3 {
            guard try harness.advanceToNextWake() else {
                midGlide = false
                break
            }
            frames.append(NightMotion.frame(harness, since: origin))
        }
        #expect(midGlide && harness.nextWake != nil,
                "the first pan was not still gliding three frames after its key; nothing to retarget")
        try harness.press(NightKey.panRight.press)
        let secondKey = harness.now
        let secondHeader = "\(second.clockRange) · \(second.length.rawValue) · default"
        #expect(harness.lines[NightMotion.headerRow].trimmingTrailingSpaces == secondHeader,
                "the second key frame's header reads \"\(harness.lines[NightMotion.headerRow])\"")
        frames.append(NightMotion.frame(harness, since: origin))
        var afterSecond = 0
        for _ in 0..<NightMotion.stepBound {
            guard try harness.advanceToNextWake() else { break }
            afterSecond += 1
            frames.append(NightMotion.frame(harness, since: origin))
            #expect(harness.lines[NightMotion.headerRow].trimmingTrailingSpaces == secondHeader)
        }
        #expect(afterSecond > 0, "no frame followed the second key; the retarget did not glide")
        let settledAfter = secondKey.duration(to: harness.now)
        #expect(settledAfter <= NightMotion.glide + NightMotion.tolerance,
                "the retargeted glide settled \(settledAfter) after the second key")

        let starts = frames.map { NightMotion.highlightStart($0.lines) }
        #expect(!starts.contains(nil), "a frame had no overview highlight")
        let columns = starts.compactMap { $0 }
        let backwards = zip(columns, columns.dropFirst()).filter { $0.1 < $0.0 }
        #expect(backwards.isEmpty, "the displayed start moved backwards: \(columns)")

        let reference = try NightMotion.reference(night, second)
        #expect(frames.last?.lines == reference.lines, "the retarget did not settle on the second target")
    }

    @Test("A second pan mid-glide continues from the displayed window instead of snapping to the first target")
    func retargetIsContinuous() throws {
        let first = NightKey.panRight.target(from: NightMotion.start, night: night)
        let firstTarget = try NightMotion.reference(night, first)
        let sourceColumn = try #require(NightMotion.highlightStart(
            try NightMotion.reference(night, NightMotion.start).lines))
        let firstColumn = try #require(NightMotion.highlightStart(firstTarget.lines))
        let rows = try #require(NightMotion.flowRows(firstTarget.lines))

        let harness = try RunLoopTestHarness(size: NightMotion.size) {
            NightMotion.root(night, NightMotion.start, reduceMotion: false)
        }
        defer { harness.shutdown() }
        try NightMotion.runToRest(harness)
        try harness.press(NightKey.panRight.press)
        // Two frames into a 264 ms ease-out, well short of the first target.
        var gliding = true
        for _ in 0..<2 where gliding {
            gliding = try harness.advanceToNextWake()
        }
        let instant = harness.now
        let before = NightFrame(offset: .zero, lines: harness.lines, cells: harness.frame.cells)
        try harness.press(NightKey.panRight.press)
        #expect(harness.now == instant, "the second key moved the clock")
        let after = NightFrame(offset: .zero, lines: harness.lines, cells: harness.frame.cells)

        let beforeColumn = try #require(NightMotion.highlightStart(before.lines))
        let afterColumn = try #require(NightMotion.highlightStart(after.lines))
        #expect(gliding && beforeColumn > sourceColumn && firstColumn - beforeColumn >= 2,
                "the first pan was not mid-glide and distinguishable from its target two frames in: highlight at \(beforeColumn), source \(sourceColumn), first target \(firstColumn)")
        #expect(abs(afterColumn - beforeColumn) <= 1,
                "the overview highlight jumped from \(beforeColumn) to \(afterColumn) on the second key (first target \(firstColumn))")
        #expect(afterColumn != firstColumn || beforeColumn == firstColumn,
                "the overview highlight snapped to the first target on the second key")

        let beforeFlow = NightMotion.cells(in: before, rows: rows)
        let afterFlow = NightMotion.cells(in: after, rows: rows)
        let targetFlow = NightMotion.cells(in: firstTarget, rows: rows)
        let fromBefore = NightMotion.differingCells(afterFlow, beforeFlow)
        let fromTarget = NightMotion.differingCells(afterFlow, targetFlow)
        #expect(NightMotion.differingCells(beforeFlow, targetFlow) > 0,
                "the frame before the second key already shows the first target's flow")
        #expect(fromBefore < fromTarget,
                "the flow plot after the second key is closer to the first target (\(fromTarget) cells differ) than to the frame before it (\(fromBefore))")
    }

    // MARK: Pressure trace and axes

    @Test("The pressure trace glides with intermediate rasters that differ from both endpoints")
    func pressureGlides() throws {
        let recording = try NightMotion.record(night, from: NightMotion.nightStart, key: NightKey.panRight.press)
        let rows = try #require(NightMotion.pressureAxis(recording.final.lines)?.rows)
        let before = NightFrame(offset: .zero, lines: recording.beforeLines, cells: recording.beforeCells)
        let start = NightMotion.cells(in: before, rows: rows)
        let end = NightMotion.cells(in: recording.final, rows: rows)
        #expect(start != end, "the scenario does not change the pressure trace")
        #expect(recording.frames.dropLast().contains { frame in
            let cells = NightMotion.cells(in: frame, rows: rows)
            return cells != start && cells != end
        }, "no frame plotted a pressure raster different from both the old and the new window")

        // A trace held on the source window under the destination's scale is a
        // third raster too, so compare with both endpoints at the destination scale.
        let target = NightKey.panRight.target(from: NightMotion.nightStart, night: night)
        let axis = try #require(NightMotion.pressureAxis(recording.final.lines))
        let width = NightMotion.plotWidth(recording.final)
        let sourceAtDestination = try NightMotion.staticPressure(night, NightMotion.nightStart, axis: axis, width: width)
        let destination = try NightMotion.staticPressure(night, target, axis: axis, width: width)
        #expect(NightMotion.pressurePlot(recording.final, axis: axis) == destination,
                "the destination render at the destination scale is not the settled plot; the comparison is invalid")
        #expect(sourceAtDestination != destination, "the endpoints are indistinguishable at the destination scale")
        let reader = PressureScaleReader(night: night, length: target.length.seconds,
                                         starts: NightMotion.nightStart.start...target.start)
        var decoded: [String] = []
        let intermediate = recording.frames.dropLast().contains { frame in
            guard let frameAxis = NightMotion.pressureAxis(frame.lines) else { return false }
            let plot = NightMotion.pressurePlot(frame, axis: frameAxis)
            let match = reader.bestMatch(frame, axis: frameAxis)
            decoded.append("\(frame.offset): \(match.start.map(String.init) ?? "none") (\(match.mismatch))")
            guard plot != sourceAtDestination, plot != destination,
                  let start = match.start, match.mismatch <= PressureScaleReader.threshold else { return false }
            return start > NightMotion.nightStart.start && start < target.start
        }
        #expect(intermediate,
                "no frame drew the pressure trace for a window strictly between \(NightMotion.nightStart.start) s and \(target.start) s, distinct from both endpoints at the destination scale; decoded starts: \(decoded)")
    }

    @Test("Every frame's pressure and flow axis labels match the scale of the trace drawn in that frame")
    func axesMatchTheTrace() throws {
        let target = NightKey.panRight.target(from: NightMotion.nightStart, night: night)
        let recording = try NightMotion.record(night, from: NightMotion.nightStart, key: NightKey.panRight.press)
        let source = try #require(NightMotion.pressureAxis(recording.beforeLines))
        let destination = try #require(NightMotion.pressureAxis(recording.final.lines))
        #expect(source.lower != destination.lower || source.upper != destination.upper,
                "the scenario must change the pressure range (\(source.lower)…\(source.upper))")
        let reader = PressureScaleReader(night: night, length: target.length.seconds,
                                         starts: min(NightMotion.nightStart.start, target.start)...max(NightMotion.nightStart.start, target.start))

        // The reader must tell a right scale from a wrong one on a known frame.
        let settledAxis = try #require(NightMotion.pressureAxis(recording.final.lines))
        let right = reader.bestMismatch(recording.final, axis: settledAxis)
        let shifted = reader.bestMismatch(recording.final, axis: settledAxis.shifted(by: 1))
        let stale = reader.bestMismatch(recording.final, axis: source)
        #expect(right <= PressureScaleReader.threshold && shifted > PressureScaleReader.threshold
                    && stale > PressureScaleReader.threshold,
                "the scale reader cannot discriminate: right \(right), shifted \(shifted), source labels \(stale)")

        let flowLabels = NightMotion.axisLabels(recording.final, rows: try #require(NightMotion.flowRows(recording.final.lines)))
        for frame in recording.frames {
            guard let axis = NightMotion.pressureAxis(frame.lines) else {
                Issue.record("at \(frame.offset) the pressure axis has no labels")
                continue
            }
            let mismatch = reader.bestMismatch(frame, axis: axis)
            #expect(mismatch <= PressureScaleReader.threshold,
                    "at \(frame.offset) the pressure labels \(axis.lower)…\(axis.upper) do not match the drawn trace (mean mismatch \(mismatch) dots)")
            if let rows = NightMotion.flowRows(frame.lines) {
                #expect(NightMotion.axisLabels(frame, rows: rows) == flowLabels,
                        "at \(frame.offset) the fixed flow axis labels changed")
            }
        }
    }

    @Test("Gliding into the mask-off window never shows the no-samples notice over visible pressure samples")
    func maskOffNoticeNeverOverlaysSamples() throws {
        // 02:30:30, two minutes: one pan reaches 02:31, wholly inside the mask-off gap.
        let start = NightWindow(start: 14_370, length: .twoMinutes)
        let recording = try NightMotion.record(night, from: start, key: NightKey.panRight.press)
        let before = NightFrame(offset: .zero, lines: recording.beforeLines, cells: recording.beforeCells)
        #expect(NightMotion.pressureBox(before).hasTrace && !NightMotion.pressureBox(before).hasNotice,
                "the scenario must start with visible pressure samples")
        #expect(NightMotion.pressureBox(recording.final).hasNotice && !NightMotion.pressureBox(recording.final).hasTrace,
                "the scenario must end on the mask-off notice")
        for frame in recording.frames {
            let box = NightMotion.pressureBox(frame)
            #expect(!(box.hasNotice && box.hasTrace),
                    "at \(frame.offset) the no-samples notice shows over visible pressure samples")
        }
    }

    // MARK: Plotting bound

    @Test("A wide plot of a short window never spans more dot columns than the window has samples, at rest or mid-glide")
    func plotIsBoundedBySampleDensity() throws {
        // 471 plot cells give 942 dot columns; 30 s at 25 Hz supply 751 pressure samples.
        let size = CellSize(width: 480, height: 34)
        let window = NightWindow(start: 7140, length: .thirtySeconds)
        let samples = window.length.seconds * SyntheticNight.sampleRate + 1
        let harness = try RunLoopTestHarness(size: size) { NightMotion.root(night, window, reduceMotion: false) }
        defer { harness.shutdown() }
        try NightMotion.runToRest(harness)
        func occupied() -> Int? {
            let frame = NightFrame(offset: .zero, lines: harness.lines, cells: harness.frame.cells)
            guard let axis = NightMotion.pressureAxis(frame.lines) else { return nil }
            return PressureScaleReader.topDots(frame, rows: axis.rows).compactMap { $0 }.count
        }
        let atRest = try #require(occupied(), "the pressure plot is missing at rest")
        #expect(atRest > 0 && atRest <= samples,
                "at rest the pressure trace spans \(atRest) dot columns for \(samples) samples")
        try harness.press(NightKey.panRight.press)
        let start = harness.now
        var counts = [(Duration.zero, occupied())]
        for _ in 0..<NightMotion.stepBound {
            guard try harness.advanceToNextWake() else { break }
            counts.append((start.duration(to: harness.now), occupied()))
        }
        for (offset, count) in counts {
            guard let count else {
                Issue.record("at \(offset) the pressure plot is missing")
                continue
            }
            #expect(count <= samples, "at \(offset) the pressure trace spans \(count) dot columns for \(samples) samples")
        }
    }

    // MARK: Check 4: reduced motion

    @Test("Reduced motion shows the new window on the key frame with no further frames", arguments: NightKey.allCases)
    fileprivate func reducedMotionLandsOnKeyFrame(_ key: NightKey) throws {
        let target = key.target(from: NightMotion.start, night: night)
        let recording = try NightMotion.record(night, from: NightMotion.start, key: key.press, reduceMotion: true)
        let reference = try NightMotion.reference(night, target, reduceMotion: true)
        #expect(recording.furtherFrames.isEmpty,
                "\(key): reduced motion presented \(recording.furtherFrames.count) further frame(s)")
        #expect(recording.keyFrame.lines == reference.lines, "\(key): reduced-motion key frame text differs from the end state")
        #expect(recording.keyFrame.cells == reference.cells, "\(key): reduced-motion key frame cells differ from the end state")
        #expect(recording.keyFrame.cells != recording.beforeCells, "\(key): the key changed nothing on screen")
    }

    // MARK: Check 5: idle

    @Test("Nothing wakes once the example has settled", arguments: NightKey.allCases)
    fileprivate func noIdleWake(_ key: NightKey) throws {
        let recording = try NightMotion.record(night, from: NightMotion.start, key: key.press)
        #expect(recording.restedBeforeKey, "\(key): a wake was armed at rest before the key")
        #expect(recording.cameToRest, "\(key): the change never came to rest")
        #expect(recording.nextWakeAfterRest == nil, "\(key): a wake is still armed after settling")
        #expect(recording.idleFrames == 0, "\(key): \(recording.idleFrames) frame(s) while idle")
    }

    // MARK: Check 6: settled frame

    @Test("The settled frame equals today's static rendering of the end window", arguments: NightKey.allCases)
    fileprivate func settlesToStaticRendering(_ key: NightKey) throws {
        let target = key.target(from: NightMotion.start, night: night)
        let recording = try NightMotion.record(night, from: NightMotion.start, key: key.press)
        let reference = try NightMotion.reference(night, target)
        #expect(recording.cameToRest, "\(key): the change never came to rest")
        #expect(recording.final.lines == reference.lines, "\(key): settled text differs from the static end window")
        #expect(recording.final.cells == reference.cells, "\(key): settled cells differ from the static end window")
        #expect(recording.final.cells != recording.beforeCells, "\(key): the key changed nothing on screen")
    }

    // MARK: Not animated

    @Test("Theme (t) and comparison (c) apply on the key frame without further frames")
    func themeAndComparisonApplyAtOnce() throws {
        let cases: [(String, NightFrame)] = [
            ("t", try NightMotion.reference(night, NightMotion.start, appearance: .light)),
            ("c", try NightMotion.reference(night, NightMotion.start, compare: true)),
        ]
        for (key, reference) in cases {
            let recording = try NightMotion.record(night, from: NightMotion.start, key: KeyPress(.character(Character(key))))
            #expect(recording.furtherFrames.isEmpty,
                    "\(key): \(recording.furtherFrames.count) further frame(s) at \(recording.furtherFrames.map(\.offset))")
            #expect(recording.keyFrame.lines == reference.lines, "\(key): key frame text differs from the end state")
            #expect(recording.keyFrame.cells == reference.cells, "\(key): key frame cells differ from the end state")
        }
    }

    // MARK: Semantics through a hosted session

    /// Records a hosted pan and returns the frames presented after the key.
    private func hostedPan() async throws -> (target: NightWindow, before: SemanticHostFrame, frames: [SemanticHostFrame]) {
        let target = NightKey.panRight.target(from: NightMotion.start, night: night)
        let recorder = HostedFrames()
        let surface = HostedRasterSurface(surfaceSize: NightMotion.size, appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let view = NightExampleView(night: night, window: NightMotion.start, appearance: .default, compare: false)
        let session = try HostedSceneSession(for: NightApplication(content: view),
                                             sceneID: WindowIdentifier("Waveform example"), surface: surface)
        let run = Task { try await session.start() }
        do {
            let initial = try await recorder.wait(after: nil, description: "the source window") {
                $0.accessibilityText.contains { $0.hasPrefix(NightMotion.start.clockRange) }
            }
            await recorder.waitUntilQuiet()
            let before = recorder.frames.last ?? initial
            let rested = before.sequence
            session.send(.key(.arrowRight))
            _ = try await recorder.wait(after: rested, description: "the destination header") {
                $0.accessibilityText.contains { $0.hasPrefix(target.clockRange) }
            }
            await recorder.waitUntilQuiet()
            session.stop()
            _ = try? await run.value
            return (target, before, recorder.frames.filter { $0.sequence > rested })
        } catch {
            session.stop()
            _ = try? await run.value
            throw error
        }
    }

    /// Reports any hosted frame drawn mid-glide. The destination-semantics
    /// assertions already cover every hosted frame after the key, that one included.
    ///
    /// A hosted session cannot guarantee a mid-motion frame: one render of this
    /// example can take longer than the whole 264 ms glide, notably in debug
    /// builds, so the first frame after the key may already be the destination.
    /// The run-loop harness tests above cover the intermediate frames
    /// deterministically. Deterministic intermediate-state semantics are covered
    /// by supplementary renders of the example wrappers, outside these spec tests.
    private func reportIntermediateViewport(before: SemanticHostFrame, frames: [SemanticHostFrame]) {
        let source = NightMotion.highlightStart(before.raster.lines)
        let destination = frames.last.flatMap { NightMotion.highlightStart($0.raster.lines) }
        let columns = frames.map { NightMotion.highlightStart($0.raster.lines) }
        guard let source, let destination else {
            Issue.record("a hosted frame has no overview highlight")
            return
        }
        let intermediate = frames.filter { frame in
            NightMotion.highlightStart(frame.raster.lines).map { $0 > min(source, destination) && $0 < max(source, destination) } ?? false
        }
        if intermediate.isEmpty {
            print("hosted pan: no mid-glide frame observed (highlight \(source) → \(destination); frames: \(columns))")
        } else {
            print("hosted pan: \(intermediate.count) mid-glide frame(s) observed and checked: \(intermediate.map(\.sequence)); frames: \(columns)")
        }
    }

    @Test("Hosted semantics: the header and event counts state only the destination window during a pan")
    func hostedHeaderSemanticsShowDestination() async throws {
        let (target, before, frames) = try await hostedPan()
        #expect(!frames.isEmpty, "no hosted frame followed the key")
        reportIntermediateViewport(before: before, frames: frames)
        let header = "\(target.clockRange) · \(target.length.rawValue) · default"
        let reference = try NightMotion.reference(night, target)
        let eventRow = try #require(NightMotion.eventRow(reference.lines))
        let events = reference.lines[eventRow].trimmingCharacters(in: CharacterSet(charactersIn: " │"))
        let clockRange = /\d\d:\d\d(:\d\d)?–\d\d:\d\d(:\d\d)?/
        for frame in frames {
            let text = frame.accessibilityText
            #expect(text.contains(header), "hosted frame \(frame.sequence) has no destination header label")
            #expect(text.contains(events), "hosted frame \(frame.sequence) has no destination event counts \"\(events)\"")
            let ranges = text.flatMap { $0.matches(of: clockRange).map { String($0.output.0) } }
            #expect(ranges.allSatisfy { $0 == target.clockRange },
                    "hosted frame \(frame.sequence) states other clock ranges: \(ranges)")
        }
    }

    @Test("Hosted semantics: all accessibility text already describes the destination window during a pan")
    func hostedAccessibilityTextShowsDestination() async throws {
        let (_, before, frames) = try await hostedPan()
        reportIntermediateViewport(before: before, frames: frames)
        let final = try #require(frames.last).accessibilityText
        for frame in frames {
            let differing = Set(frame.accessibilityText).symmetricDifference(final)
            #expect(differing.isEmpty, "hosted frame \(frame.sequence) states text that differs from the settled frame: \(differing.prefix(4))")
        }
    }
}

/// Collects every hosted frame a session presents.
@MainActor
private final class HostedFrames {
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
        throw HostedFramesTimeout(description: description)
    }

    /// Waits until no frame has arrived for `quiet`, to let a glide finish presenting.
    func waitUntilQuiet(quiet: Duration = .milliseconds(1_500), limit: Duration = .seconds(60)) async {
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

private struct HostedFramesTimeout: Error, CustomStringConvertible {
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

private extension String {
    var trimmingTrailingSpaces: String {
        var result = self
        while result.last == " " { result.removeLast() }
        return result
    }
}
