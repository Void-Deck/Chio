import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, row `ChioTabViewStyle` (strip `selectedIndex` and focus/cursor state).
@MainActor
@Suite(.serialized)
struct ChioTabViewStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("tab strip cursor (Left)", setupKeys: [KeyPress(.arrowRight)], key: KeyPress(.arrowLeft),
                            scene: { TabMotionScene(initial: 0).motionSpecRoot(reduceMotion: $0) },
                            endScene: { TabMotionScene(initial: 0).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("tab strip selectedIndex (Space)", setupKeys: [KeyPress(.arrowRight)], key: KeyPress(.space),
                            scene: { TabMotionScene(initial: 0).motionSpecRoot(reduceMotion: $0) },
                            endScene: { TabMotionScene(initial: 1).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("Normal motion eases tab strip colours through an intermediate frame in 165 ms", arguments: scenarios)
    func eases(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectEases(scenario) }

    @Test("Tab strip motion settles exactly on the static end state", arguments: scenarios)
    func settles(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectSettlesExactly(scenario) }

    @Test("Reduced motion applies the tab strip end state on the key frame", arguments: scenarios)
    func reducedMotion(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectReducedMotionIsImmediate(scenario) }

    @Test("A settled tab strip arms no idle wake", arguments: scenarios)
    func noIdleWake(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectNoIdleWake(scenario) }

    @Test("Tab strip glyphs and weight switch at once", arguments: scenarios)
    func glyphsAtOnce(_ scenario: StyleMotionScenario) throws { try StyleMotionRules.expectGlyphsSwitchAtOnce(scenario) }
}


private struct TabMotionScene: View {
    @State private var selection: Int

    init(initial: Int) {
        _selection = State(wrappedValue: initial)
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", value: 0) { Text("Body 0") }
            Tab("Logs", value: 1) { Text("Body 1") }
            Tab("Settings", value: 2) { Text("Body 2") }
        }
    }
}
