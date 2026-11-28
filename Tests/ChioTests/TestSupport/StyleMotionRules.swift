import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Shared support for the style-motion spec tests (Docs/Decisions/Motion.md#delivered-style-motion).
// Everything here uses public SwiftTUI and Chio API only: real key input on the
// run-loop harness's virtual clock, and colours read back from presented cells.

/// An opaque sRGB colour, after translucency has been resolved.
struct BlendedColor: Equatable, CustomStringConvertible {
    let red: Double
    let green: Double
    let blue: Double

    static let black = BlendedColor(red: 0, green: 0, blue: 0)
    static let white = BlendedColor(red: 1, green: 1, blue: 1)

    var description: String {
        let hex = [red, green, blue].map { channel in
            let value = Int((min(max(channel, 0), 1) * 255).rounded())
            let digits = String(value, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }
        return "#" + hex.joined()
    }

    /// Whether this colour is strictly between `first` and `second`: inside the
    /// component-wise range on every channel and distinct from both ends.
    func isStrictlyBetween(_ first: BlendedColor, _ second: BlendedColor) -> Bool {
        // OKLab mixing is not linear in sRGB, so allow a small excursion past an end.
        let excursion = 2.0 / 255
        let distinct = 0.5 / 255
        let pairs = [(red, first.red, second.red), (green, first.green, second.green), (blue, first.blue, second.blue)]
        let inside = pairs.allSatisfy { value, low, high in
            value >= min(low, high) - excursion && value <= max(low, high) + excursion
        }
        return inside && distance(to: first) > distinct && distance(to: second) > distinct
    }

    func distance(to other: BlendedColor) -> Double {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }
}

/// What a terminal shows in one cell: its glyph, emphasis and opaque colours.
struct ResolvedCell: Equatable, CustomStringConvertible {
    let character: Character
    let isBold: Bool
    let foreground: BlendedColor
    let background: BlendedColor

    var description: String { "'\(character)'\(isBold ? " bold" : "") fg \(foreground) bg \(background)" }
}

/// Resolves translucent cells the way the SwiftTUI terminal writer does, as
/// `Scripts/docs/render-raster.py` documents: the background is mixed in OKLab
/// over the terminal's black paper, and the foreground over that background.
enum TerminalBlend {
    static func resolve(_ surface: RasterSurface) -> [[ResolvedCell]] {
        surface.cells.map { row in
            row.map { cell in
                let background = blend(cell.style?.backgroundColor, over: .black, fallback: .black)
                let foreground = blend(cell.style?.foregroundColor, over: background, fallback: .white)
                return ResolvedCell(character: cell.character,
                                    isBold: cell.style?.emphasis.contains(.bold) ?? false,
                                    foreground: foreground, background: background)
            }
        }
    }

    static func blend(_ color: Color?, over backdrop: BlendedColor, fallback: BlendedColor) -> BlendedColor {
        guard let color else { return fallback }
        let source = BlendedColor(red: clamp(color.red), green: clamp(color.green), blue: clamp(color.blue))
        let alpha = clamp(color.alpha)
        guard alpha < 1 else { return source }
        let back = oklab(backdrop)
        let front = oklab(source)
        return fromOKLab((back.0 + (front.0 - back.0) * alpha,
                          back.1 + (front.1 - back.1) * alpha,
                          back.2 + (front.2 - back.2) * alpha))
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    private static func gamma(_ channel: Double) -> Double {
        let value = clamp(channel)
        return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    private static func oklab(_ color: BlendedColor) -> (Double, Double, Double) {
        let red = linear(color.red), green = linear(color.green), blue = linear(color.blue)
        let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        return (0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
                1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
                0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short)
    }

    private static func fromOKLab(_ lab: (Double, Double, Double)) -> BlendedColor {
        let (lightness, greenRed, blueYellow) = lab
        let long = pow(lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow, 3)
        let medium = pow(lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow, 3)
        let short = pow(lightness - 0.0894841775 * greenRed - 1.2914855480 * blueYellow, 3)
        return BlendedColor(red: gamma(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
                            green: gamma(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
                            blue: gamma(-0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short))
    }
}

/// One row of the spec table, exercised through one real key press.
///
/// `scene(reduceMotion)` builds the starting scene. `setupKeys` bring it to the
/// state just before the change, and `key` makes the listed value change.
/// `endScene(reduceMotion)` builds the same view already in the end state; run
/// to rest, it is the static render the settled frame must equal.
struct StyleMotionScenario: Sendable, CustomTestStringConvertible {
    let name: String
    let size: CellSize
    let setupKeys: [KeyPress]
    let key: KeyPress
    let scene: @MainActor @Sendable (_ reduceMotion: Bool) -> AnyView
    let endScene: @MainActor @Sendable (_ reduceMotion: Bool) -> AnyView
    /// Cells where the listed colour change must be seen easing. `nil` accepts
    /// any cell whose colour differs between the start and the end state.
    let watches: (@Sendable (_ final: ResolvedCell) -> Bool)?
    /// Whether the change is new text fading in: its glyphs switch at once and
    /// their ink eases from the cell's background to its end colour.
    let fadesIn: Bool
    /// When set, the "switches at once" check covers only these glyphs' positions.
    let atOnceMarkers: Set<Character>?

    init(_ name: String, size: CellSize = CellSize(width: 40, height: 12), setupKeys: [KeyPress] = [], key: KeyPress,
         watches: (@Sendable (_ final: ResolvedCell) -> Bool)? = nil, fadesIn: Bool = false,
         atOnceMarkers: Set<Character>? = nil,
         scene: @escaping @MainActor @Sendable (_ reduceMotion: Bool) -> AnyView,
         endScene: @escaping @MainActor @Sendable (_ reduceMotion: Bool) -> AnyView) {
        self.name = name
        self.size = size
        self.setupKeys = setupKeys
        self.key = key
        self.watches = watches
        self.fadesIn = fadesIn
        self.atOnceMarkers = atOnceMarkers
        self.scene = scene
        self.endScene = endScene
    }

    var testDescription: String { name }
}

extension View {
    /// The root every spec scene uses: the public Chio theme and, when asked,
    /// reduced motion set at the root.
    @MainActor
    func motionSpecRoot(_ theme: ChioStyle = .default, reduceMotion: Bool) -> AnyView {
        let themed = style(theme)
        return reduceMotion
            ? AnyView(themed.environment(\.accessibilityReduceMotion, true))
            : AnyView(themed)
    }
}

/// One presented frame and its instant after the key press.
struct MotionFrame {
    let offset: Duration
    let cells: [[ResolvedCell]]
    let lines: [String]
}

/// The frames of one key-driven change, from the key frame to rest.
struct MotionRecording {
    /// The resolved frame just before the key.
    let before: [[ResolvedCell]]
    /// The text of the frame just before the key.
    let beforeLines: [String]
    /// The key frame first, then every further frame the harness scheduled.
    let frames: [MotionFrame]
    /// Whether the scene had no wake armed after the setup came to rest.
    let restedBeforeKey: Bool
    /// Whether the harness ran out of wakes within the step bound.
    let cameToRest: Bool
    /// The wake left armed after the last recorded frame.
    let nextWakeAfterRest: MonotonicInstant?
    /// Frames presented by a further two seconds of virtual time after rest.
    let idleFrames: Int

    var keyFrame: MotionFrame { frames[0] }
    var final: MotionFrame { frames[frames.count - 1] }
    var furtherFrames: ArraySlice<MotionFrame> { frames.dropFirst() }
}

@MainActor
enum StyleMotionDriver {
    /// Upper bound on steps; a 165 ms change needs six at most.
    static let stepBound = 120

    static func record(_ scenario: StyleMotionScenario, reduceMotion: Bool) throws -> MotionRecording {
        let harness = try RunLoopTestHarness(size: scenario.size) { scenario.scene(reduceMotion) }
        defer { harness.shutdown() }
        try runToRest(harness)
        for key in scenario.setupKeys {
            try harness.press(key)
            try runToRest(harness)
        }
        let restedBeforeKey = harness.nextWake == nil
        let before = TerminalBlend.resolve(harness.frame)
        let beforeLines = harness.lines
        try harness.press(scenario.key)
        let start = harness.now
        var frames = [MotionFrame(offset: .zero, cells: TerminalBlend.resolve(harness.frame), lines: harness.lines)]
        var cameToRest = false
        for _ in 0..<stepBound {
            guard try harness.advanceToNextWake() else {
                cameToRest = true
                break
            }
            frames.append(MotionFrame(offset: start.duration(to: harness.now),
                                      cells: TerminalBlend.resolve(harness.frame), lines: harness.lines))
        }
        let nextWake = harness.nextWake
        let idleFrames = cameToRest ? try harness.advance(by: .seconds(2)) : -1
        return MotionRecording(before: before, beforeLines: beforeLines, frames: frames, restedBeforeKey: restedBeforeKey,
                               cameToRest: cameToRest, nextWakeAfterRest: nextWake, idleFrames: idleFrames)
    }

    /// The static render of the end state: the end scene, built fresh and run to rest.
    static func reference(_ scenario: StyleMotionScenario, reduceMotion: Bool) throws -> MotionFrame {
        let harness = try RunLoopTestHarness(size: scenario.size) { scenario.endScene(reduceMotion) }
        defer { harness.shutdown() }
        try runToRest(harness)
        return MotionFrame(offset: .zero, cells: TerminalBlend.resolve(harness.frame), lines: harness.lines)
    }

    static func runToRest<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        for _ in 0..<stepBound {
            guard try harness.advanceToNextWake() else { return }
        }
        Issue.record("The scene did not come to rest within \(stepBound) frames")
    }
}

/// The observable rules 1–4 of the spec, asserted for one scenario.
@MainActor
enum StyleMotionRules {
    static let duration = Duration.milliseconds(165)
    /// One frame of SwiftTUI's animation cadence: the settled frame upstream may add.
    static let cadence = Duration.milliseconds(33)

    /// Rule 1: normal motion eases through a strictly intermediate colour and
    /// settles in 165 ms.
    static func expectEases(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        #expect(recording.cameToRest, "\(scenario.name): the change never came to rest")
        #expect(!recording.furtherFrames.isEmpty,
                "\(scenario.name): no frame was scheduled after the key frame; the change did not ease")
        let final = recording.final
        let lastOffset = final.offset
        #expect(lastOffset == duration || lastOffset == duration + cadence,
                "\(scenario.name): the last frame is at \(lastOffset), not 165 ms (or one settled frame after)")
        if let settled = recording.frames.last(where: { $0.offset == duration }) {
            #expect(settled.cells == final.cells, "\(scenario.name): the frame at 165 ms is not the settled frame")
        } else if !recording.furtherFrames.isEmpty {
            Issue.record("\(scenario.name): no frame was presented at 165 ms")
        }
        let intermediates = intermediateCells(scenario, recording)
        #expect(!intermediates.isEmpty,
                "\(scenario.name): no frame painted an affected cell with a colour strictly between its start and end")
    }

    /// Rule 2: the settled frame equals a static render of the end state.
    static func expectSettlesExactly(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        let reference = try StyleMotionDriver.reference(scenario, reduceMotion: false)
        #expect(recording.cameToRest, "\(scenario.name): the change never came to rest")
        #expect(recording.final.lines == reference.lines, "\(scenario.name): settled text differs from the static end state")
        expectSameCells(recording.final.cells, reference.cells, scenario.name)
        #expect(recording.final.cells != recording.before,
                "\(scenario.name): the key changed nothing on screen; the scenario does not exercise its value")
    }

    /// Rule 3: with reduced motion, the key frame is the end state and nothing follows.
    static func expectReducedMotionIsImmediate(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: true)
        let reference = try StyleMotionDriver.reference(scenario, reduceMotion: true)
        #expect(recording.furtherFrames.isEmpty,
                "\(scenario.name): reduced motion scheduled \(recording.furtherFrames.count) further frame(s)")
        #expect(recording.keyFrame.lines == reference.lines, "\(scenario.name): reduced-motion key frame text")
        expectSameCells(recording.keyFrame.cells, reference.cells, scenario.name + " (reduced motion key frame)")
    }

    /// Rule 4: once settled, the harness has no pending wake and renders nothing more.
    static func expectNoIdleWake(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        #expect(recording.restedBeforeKey, "\(scenario.name): a wake was armed before the key, at rest")
        #expect(recording.cameToRest, "\(scenario.name): the change never came to rest")
        #expect(recording.nextWakeAfterRest == nil, "\(scenario.name): a wake is still armed after settling")
        #expect(recording.idleFrames == 0, "\(scenario.name): \(recording.idleFrames) frame(s) while idle")
    }

    /// The focus rail glyph, which may change under an `.opacity` content transition.
    static let railGlyph: Character = "▌"

    /// Rule 6 and the table's "switches at once" column: from the key frame on,
    /// glyphs and weight already show the end state; only colour moves.
    ///
    /// By default every cell is checked except a rail-glyph cell, which the spec
    /// lets fade with an opacity content transition. A scenario with
    /// `atOnceMarkers` checks only where those glyphs stand.
    static func expectGlyphsSwitchAtOnce(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        let final = recording.final.cells
        for frame in recording.frames {
            var differences: [String] = []
            guard frame.cells.count == final.count else {
                Issue.record("\(scenario.name): frame at \(frame.offset) has \(frame.cells.count) rows, end state \(final.count)")
                continue
            }
            for y in final.indices {
                guard frame.cells[y].count == final[y].count else {
                    differences.append("row \(y) width")
                    continue
                }
                for x in final[y].indices {
                    let now = frame.cells[y][x], end = final[y][x]
                    if let markers = scenario.atOnceMarkers {
                        if markers.contains(now.character) || markers.contains(end.character),
                           now.character != end.character {
                            differences.append("(\(x),\(y)) '\(now.character)' vs '\(end.character)'")
                        }
                        continue
                    }
                    let before = y < recording.before.count && x < recording.before[y].count ? recording.before[y][x] : end
                    if [now.character, end.character, before.character].contains(railGlyph) { continue }
                    if now.character != end.character || now.isBold != end.isBold {
                        differences.append("(\(x),\(y)) \(now) vs \(end)")
                    }
                }
            }
            #expect(differences.isEmpty,
                    "\(scenario.name): at \(frame.offset), \(differences.count) glyph(s) differ from the end state: \(differences.prefix(6))")
        }
    }

    /// Rule 5: an unlisted change applies on its key frame and schedules nothing.
    static func expectAppliesAtOnce(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        let reference = try StyleMotionDriver.reference(scenario, reduceMotion: false)
        #expect(recording.furtherFrames.isEmpty,
                "\(scenario.name): \(recording.furtherFrames.count) further frame(s) at \(recording.furtherFrames.map(\.offset))")
        #expect(recording.keyFrame.lines == reference.lines, "\(scenario.name): key frame text")
        expectSameCells(recording.keyFrame.cells, reference.cells, scenario.name + " (key frame)")
        #expect(recording.keyFrame.cells != recording.before,
                "\(scenario.name): the key changed nothing on screen; the scenario does not exercise its change")
        #expect(recording.nextWakeAfterRest == nil && recording.idleFrames == 0,
                "\(scenario.name): frames continued after the change")
    }

    static func intermediateCells(_ scenario: StyleMotionScenario, _ recording: MotionRecording) -> [String] {
        let final = recording.final.cells
        let before = recording.before
        guard final.count == before.count else { return [] }
        var found: [String] = []
        for frame in recording.frames.dropLast() {
            guard frame.cells.count == final.count else { continue }
            for y in final.indices where final[y].count == before[y].count && frame.cells[y].count == final[y].count {
                for x in final[y].indices {
                    let start = before[y][x], end = final[y][x], now = frame.cells[y][x]
                    if let watches = scenario.watches, !watches(end) { continue }
                    if scenario.fadesIn {
                        if start.character != end.character, end.character != " ",
                           now.foreground.isStrictlyBetween(end.background, end.foreground) {
                            found.append("(\(x),\(y)) fading fg \(now.foreground) at \(frame.offset)")
                        }
                        continue
                    }
                    if start.foreground != end.foreground, now.foreground.isStrictlyBetween(start.foreground, end.foreground) {
                        found.append("(\(x),\(y)) fg \(now.foreground) at \(frame.offset)")
                    }
                    if start.background != end.background, now.background.isStrictlyBetween(start.background, end.background) {
                        found.append("(\(x),\(y)) bg \(now.background) at \(frame.offset)")
                    }
                }
            }
        }
        return found
    }

    static func expectSameCells(_ actual: [[ResolvedCell]], _ expected: [[ResolvedCell]], _ label: String) {
        guard actual.count == expected.count else {
            Issue.record("\(label): \(actual.count) rows, expected \(expected.count)")
            return
        }
        var differences: [String] = []
        for y in actual.indices {
            guard actual[y].count == expected[y].count else {
                differences.append("row \(y) width \(actual[y].count) vs \(expected[y].count)")
                continue
            }
            for x in actual[y].indices where actual[y][x] != expected[y][x] {
                differences.append("(\(x),\(y)) \(actual[y][x]) vs \(expected[y][x])")
            }
        }
        #expect(differences.isEmpty, "\(label): \(differences.count) cell(s) differ: \(differences.prefix(6))")
    }
}
