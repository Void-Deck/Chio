import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioSliderStyle` (`focusActive`, `isEnabled`).
@MainActor
@Suite(.serialized)
struct ChioSliderStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("slider focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { SliderFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { SliderFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("slider isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { SliderEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { SliderEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases slider colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Slider motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the slider end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled slider arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Slider glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct SliderFocusScene: View {
    @State private var first = 2
    @State private var second = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Slider("First", value: $first, in: 0...7)
            Slider("Second", value: $second, in: 0...7)
        }
    }
}

private struct SliderEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            Slider("Target", value: .constant(3), in: 0...7)
                .disabled(!isEnabled)
        }
    }
}
