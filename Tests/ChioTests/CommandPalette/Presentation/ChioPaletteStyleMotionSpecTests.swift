import Chio
import SwiftTUIRuntime
import Testing

/// Spec: STYLE-MOTION-SPEC.md, row `ChioPaletteStyle` (the selected row ID).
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
