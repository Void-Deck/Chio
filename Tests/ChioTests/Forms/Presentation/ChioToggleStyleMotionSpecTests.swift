import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioToggleStyle` (`focusActive`, `isEnabled`, `isOn`).
@MainActor
@Suite(.serialized)
struct ChioToggleStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("toggle focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { ToggleFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { ToggleFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("toggle isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { ToggleEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { ToggleEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("toggle isOn (Space)", key: KeyPress(.space),
                            // The on/off indicator colour eases; its [ ] / [✓] glyph switches at once.
                            watches: { "[]✓".contains($0.character) },
                            scene: { ToggleOnScene(initiallyOn: false).motionSpecRoot(reduceMotion: $0) },
                            endScene: { ToggleOnScene(initiallyOn: true).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases toggle colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Toggle motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the toggle end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled toggle arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Toggle glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct ToggleFocusScene: View {
    @State private var first = false
    @State private var second = true

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Toggle("First", isOn: $first)
            Toggle("Second", isOn: $second)
        }
    }
}

private struct ToggleEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            Toggle("Target", isOn: .constant(true))
                .disabled(!isEnabled)
        }
    }
}

private struct ToggleOnScene: View {
    @State private var isOn: Bool

    init(initiallyOn: Bool) {
        _isOn = State(wrappedValue: initiallyOn)
    }

    var body: some View {
        Toggle("Confirm", isOn: $isOn)
    }
}
