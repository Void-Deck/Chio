import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioTextFieldStyle` (`focusActive`, `isEnabled`).
@MainActor
@Suite(.serialized)
struct ChioTextFieldStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("text field focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { TextFieldFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { TextFieldFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("text field isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { TextFieldEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { TextFieldEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases text field colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Text field motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the text field end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled text field arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Text field glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct TextFieldFocusScene: View {
    @State private var name = ""
    @State private var email = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            TextField("Name", text: $name)
            TextField("Email", text: $email)
        }
    }
}

private struct TextFieldEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            TextField("Name", text: .constant(""))
                .disabled(!isEnabled)
        }
    }
}
