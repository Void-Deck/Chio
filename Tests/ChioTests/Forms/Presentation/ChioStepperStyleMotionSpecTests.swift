import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioStepperStyle` (`focusActive`, `isEnabled`).
@MainActor
@Suite(.serialized)
struct ChioStepperStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("stepper focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { StepperFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { StepperFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("stepper isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { StepperEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { StepperEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases stepper colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Stepper motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the stepper end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled stepper arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Stepper glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct StepperFocusScene: View {
    @State private var first = 2
    @State private var second = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Stepper("First", value: $first, in: 1...4)
            Stepper("Second", value: $second, in: 1...4)
        }
    }
}

private struct StepperEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            Stepper("Target", value: .constant(2), in: 1...4)
                .disabled(!isEnabled)
        }
    }
}
