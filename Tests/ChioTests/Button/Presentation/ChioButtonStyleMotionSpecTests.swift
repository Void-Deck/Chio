import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioButtonStyle` (`focusActive`, `isEnabled`).
@MainActor
@Suite(.serialized)
struct ChioButtonStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("button focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { ButtonFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { ButtonFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("button isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { ButtonEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { ButtonEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases button colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Button motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the button end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled button arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Button glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct ButtonFocusScene: View {

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Publish") {}
            Button("Remove", role: .destructive) {}
        }
    }
}

private struct ButtonEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            Button("Target") {}
                .disabled(!isEnabled)
        }
    }
}
