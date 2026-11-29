@testable import WaveformExample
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

    static func flowCells(_ frame: NightFrame, rows: Range<Int>) -> [[RasterCell]] {
        rows.filter { $0 < frame.cells.count }.map { frame.cells[$0] }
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
        let start = NightMotion.flowCells(before, rows: rows)
        let end = NightMotion.flowCells(recording.final, rows: rows)
        let intermediate = recording.frames.dropLast().contains { frame in
            let cells = NightMotion.flowCells(frame, rows: rows)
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
        let start = NightMotion.flowCells(before, rows: rows)
        let end = NightMotion.flowCells(recording.final, rows: rows)
        #expect(recording.frames.dropLast().contains { frame in
            let cells = NightMotion.flowCells(frame, rows: rows)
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
}

private extension String {
    var trimmingTrailingSpaces: String {
        var result = self
        while result.last == " " { result.removeLast() }
        return result
    }
}
