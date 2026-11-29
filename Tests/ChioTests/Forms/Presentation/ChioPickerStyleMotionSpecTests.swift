import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioPickerStyle` (`focusActive`, `isEnabled`, `selectedIndex`).
@MainActor
@Suite(.serialized)
struct ChioPickerStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("picker focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { PickerFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { PickerFocusScene().motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("picker isEnabled (Return on Lock)", key: KeyPress(.return),
                            scene: { PickerEnabledScene(initiallyEnabled: true).motionSpecRoot(reduceMotion: $0) },
                            endScene: { PickerEnabledScene(initiallyEnabled: false).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("picker selectedIndex (Right)", key: KeyPress(.arrowRight),
                            // The newly selected label fades in; the ▸ marker does not move.
                            fadesIn: true, atOnceMarkers: ["▸", "◂"],
                            scene: { PickerSelectionScene(initial: 0).motionSpecRoot(reduceMotion: $0) },
                            endScene: { PickerSelectionScene(initial: 1).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases picker colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Picker motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the picker end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled picker arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Picker glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct PickerFocusScene: View {
    @State private var first = 0
    @State private var second = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Picker("First", selection: $first) {
                Text("Red").tag(0)
                Text("Blue").tag(1)
            }
            Picker("Second", selection: $second) {
                Text("Red").tag(0)
                Text("Blue").tag(1)
            }
        }
    }
}

private struct PickerEnabledScene: View {
    @State private var isEnabled: Bool

    init(initiallyEnabled: Bool) {
        _isEnabled = State(wrappedValue: initiallyEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Lock") { isEnabled.toggle() }
            Picker("Target", selection: .constant(0)) {
                Text("Red").tag(0)
                Text("Blue").tag(1)
            }
                .disabled(!isEnabled)
        }
    }
}

private struct PickerSelectionScene: View {
    @State private var selection: Int

    init(initial: Int) {
        _selection = State(wrappedValue: initial)
    }

    var body: some View {
        Picker("Colour", selection: $selection) {
            Text("Red").tag(0)
            Text("Blue").tag(1)
            Text("Green").tag(2)
        }
    }
}
