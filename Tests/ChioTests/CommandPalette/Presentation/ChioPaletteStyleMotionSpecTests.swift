import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioPaletteStyle` (the selected row ID).
@MainActor
@Suite(.serialized)
struct ChioPaletteStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("palette selected row (Up)", size: CellSize(width: 36, height: 18), setupKeys: [KeyPress(.arrowDown)], key: KeyPress(.arrowUp),
                            scene: { PaletteMotionScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { PaletteMotionScene().motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases palette row colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Palette row motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the palette row end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled palette row arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Palette row glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct PaletteMotionScene: View {
    @State private var isPresented = true

    var body: some View {
        Text("Palette host")
            .panel(id: "palette-motion")
            .paletteCommand(name: "Alpha") {}
            .paletteCommand(name: "Beta") {}
            .paletteCommand(name: "Gamma") {}
            .paletteSheet("Commands", isPresented: $isPresented)
    }
}

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioPaletteStyle`,
/// with "fade in; never fade out" and "presentation, not data". Only the row
/// highlight may ease. When the result set or the visible window changes, the
/// rows switch on the key frame, and a command that left the shown rows is never
/// drawn again, neither fading out nor fading in.
@MainActor
@Suite(.serialized)
struct ChioPaletteResultMotionSpecTests {
    nonisolated static let size = CellSize(width: 36, height: 18)

    /// (a) Typing "r" filters out the selected Alpha row; Bravo and Charlie remain
    /// and the selection moves to Bravo.
    nonisolated static let queryEdit = StyleMotionScenario(
        "palette query edit filters out the selected row (r)", size: size, key: KeyPress(.character("r")),
        scene: { PaletteResultScene(long: false, initialQuery: "").motionSpecRoot(reduceMotion: $0) },
        endScene: { PaletteResultScene(long: false, initialQuery: "r").motionSpecRoot(reduceMotion: $0) })

    /// (b) More commands than the window shows. Down moves the selection to the
    /// last visible row, and one further Down scrolls the window by a row.
    nonisolated static let windowScroll = StyleMotionScenario(
        "palette window scroll (Down past the window)", size: size,
        setupKeys: Array(repeating: KeyPress(.arrowDown), count: visibleRows - 1), key: KeyPress(.arrowDown),
        scene: { PaletteResultScene(long: true, initialQuery: "").motionSpecRoot(reduceMotion: $0) },
        // No public API starts a palette with a scrolled window; the normal-motion
        // settled frame stands in for the end state (see `expectReducedMotion`).
        endScene: { PaletteResultScene(long: true, initialQuery: "").motionSpecRoot(reduceMotion: $0) })

    nonisolated static let shortList = ["Alpha", "Bravo", "Charlie", "Delta", "Echo"]
    nonisolated static let longList = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel",
                                       "India", "Juliett", "Kilo", "Lima"]
    /// Rows a palette shows at this surface height without descriptions.
    nonisolated static let visibleRows = 7

    nonisolated static let scenarios = [queryEdit, windowScroll]

    @Test("Palette row glyphs switch at once on the key frame", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws {
        try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario)
    }

    @Test("A command that left the shown rows is not drawn in any later frame", arguments: scenarios)
    func departedRowsStayGone(_ scenario: StyleMotionScenario) throws {
        let recording = try StyleMotionDriver.record(scenario, reduceMotion: false)
        let names = scenario.name.contains("scroll") ? Self.longList : Self.shortList
        let before = rowNames(in: recording.beforeLines, names)
        let after = rowNames(in: recording.final.lines, names)
        let departed = before.subtracting(after)
        #expect(!departed.isEmpty, "\(scenario.name): no row left the shown rows; the scenario does not exercise its change")
        for frame in recording.frames {
            let shown = rowNames(in: frame.lines, names)
            #expect(shown.isDisjoint(with: departed),
                    "\(scenario.name): \(shown.intersection(departed).sorted()) still drawn at \(frame.offset)")
            #expect(shown == after, "\(scenario.name): rows at \(frame.offset) are \(shown.sorted()), end state \(after.sorted())")
        }
        if scenario.name.contains("query") {
            #expect(after == ["Bravo", "Charlie"], "\(scenario.name): only matching commands may be shown")
        }
    }

    @Test("Reduced motion shows the palette end state on the key frame and schedules nothing", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws {
        let reduced = try StyleMotionDriver.record(scenario, reduceMotion: true)
        #expect(reduced.furtherFrames.isEmpty,
                "\(scenario.name): reduced motion scheduled \(reduced.furtherFrames.count) further frame(s)")
        let end: MotionFrame
        if scenario.name.contains("scroll") {
            end = try StyleMotionDriver.record(scenario, reduceMotion: false).final
        } else {
            end = try StyleMotionDriver.reference(scenario, reduceMotion: true)
        }
        #expect(reduced.keyFrame.lines == end.lines, "\(scenario.name): reduced-motion key frame text")
        StyleMotionRules.expectSameCells(reduced.keyFrame.cells, end.cells, scenario.name + " (reduced motion key frame)")
    }

    @Test("A query edit settles exactly on a palette opened with that query")
    func querySettles() throws {
        try StyleMotionRules.expectSettlesExactly(Self.queryEdit)
    }

    @Test("A settled palette arms no idle wake after a result change", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws {
        try StyleMotionRules.expectNoIdleWake(scenario)
    }

    /// The command names drawn as rows. Names are chosen so none is part of
    /// another, of the title, the prompt or the footer.
    private func rowNames(in lines: [String], _ names: [String]) -> Set<String> {
        Set(names.filter { name in lines.contains { $0.contains(name) } })
    }
}

/// Commands are attached one by one: `paletteCommand` is a panel modifier.
/// The names match `ChioPaletteResultMotionSpecTests.shortList` and `longList`.
private struct PaletteResultScene: View {
    let long: Bool
    let initialQuery: String
    @State private var isPresented = true

    var body: some View {
        let host = Text("Palette host")
            .panel(id: "palette-results")
            .paletteCommand(name: "Alpha") {}
            .paletteCommand(name: "Bravo") {}
            .paletteCommand(name: "Charlie") {}
            .paletteCommand(name: "Delta") {}
            .paletteCommand(name: "Echo") {}
        if long {
            host
                .paletteCommand(name: "Foxtrot") {}
                .paletteCommand(name: "Golf") {}
                .paletteCommand(name: "Hotel") {}
                .paletteCommand(name: "India") {}
                .paletteCommand(name: "Juliett") {}
                .paletteCommand(name: "Kilo") {}
                .paletteCommand(name: "Lima") {}
                .paletteSheet("Commands", isPresented: $isPresented)
                .paletteStyle(ChioPaletteStyle(theme: .default, initialQuery: initialQuery))
        } else {
            host
                .paletteSheet("Commands", isPresented: $isPresented)
                .paletteStyle(ChioPaletteStyle(theme: .default, initialQuery: initialQuery))
        }
    }
}
