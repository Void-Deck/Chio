import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioDisclosureGroupStyle` (header `focusActive`, `isEnabled`).
@MainActor
@Suite(.serialized)
struct ChioDisclosureGroupStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("disclosure header focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { DisclosureFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { DisclosureFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("disclosure header isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { DisclosureEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { DisclosureEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases disclosure header colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Disclosure header motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the disclosure header end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled disclosure header arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Disclosure header glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct DisclosureFocusScene: View {
    @State private var first = false
    @State private var second = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            DisclosureGroup("Details", isExpanded: $first) { Text("First body") }
            DisclosureGroup("History", isExpanded: $second) { Text("Second body") }
        }
    }
}

private struct DisclosureEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            DisclosureGroup("Target", isExpanded: .constant(false)) { Text("Body") }
                .disabled(!isEnabled)
        }
    }
}
