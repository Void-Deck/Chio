import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioTextEditorStyle` (`focusActive`).
@MainActor
@Suite(.serialized)
struct ChioTextEditorStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("text editor focusActive (Shift-Tab)", setupKeys: [KeyPress(.tab)], key: KeyPress(.tab, modifiers: .shift),
                            scene: { TextEditorFocusScene().motionSpecRoot(reduceMotion: $0) },
                            endScene: { TextEditorFocusScene().motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases text editor colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Text editor motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the text editor end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled text editor arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Text editor glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct TextEditorFocusScene: View {
    @State private var notes = "Draft"

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Before") {}
            TextEditor(text: $notes)
                .frame(height: 4)
        }
    }
}
