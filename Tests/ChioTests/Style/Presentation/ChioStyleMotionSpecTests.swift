import Chio
import SwiftTUIRuntime
import Testing

/// Spec: Docs/Decisions/Motion.md#delivered-style-motion, rule 5 and the "not animated" list. Theme changes,
/// `isPressed` activation, disclosure expansion and slider and stepper values
/// apply on their key frame, under normal motion, and schedule no further frame.
@MainActor
@Suite(.serialized)
struct ChioStyleMotionSpecTests {
    nonisolated static let scenarios: [StyleMotionScenario] = [
        StyleMotionScenario("theme switch (Return switches .style)", key: KeyPress(.return),
                            scene: { _ in AnyView(ThemeSwitchScene(initiallyLight: false)) },
                            endScene: { _ in AnyView(ThemeSwitchScene(initiallyLight: true)) }),
        StyleMotionScenario("isPressed activation (Space)", key: KeyPress(.space),
                            scene: { PressScene(initialCount: 0).motionSpecRoot(reduceMotion: $0) },
                            endScene: { PressScene(initialCount: 1).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("disclosure expansion height (Space)", key: KeyPress(.space),
                            scene: { ExpansionScene(initiallyExpanded: false).motionSpecRoot(reduceMotion: $0) },
                            endScene: { ExpansionScene(initiallyExpanded: true).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("slider value (Right)", key: KeyPress(.arrowRight),
                            scene: { SliderValueScene(initial: 2).motionSpecRoot(reduceMotion: $0) },
                            endScene: { SliderValueScene(initial: 3).motionSpecRoot(reduceMotion: $0) }),
        StyleMotionScenario("stepper value (Right)", key: KeyPress(.arrowRight),
                            scene: { StepperValueScene(initial: 2).motionSpecRoot(reduceMotion: $0) },
                            endScene: { StepperValueScene(initial: 3).motionSpecRoot(reduceMotion: $0) }),
    ]

    @Test("An unlisted change applies on its key frame with no further frames", arguments: scenarios)
    func appliesAtOnce(_ scenario: StyleMotionScenario) throws {
        try StyleMotionRules.expectAppliesAtOnce(scenario)
    }
}

/// Every style row on one surface; Return on the focused button switches the theme.
private struct ThemeSwitchScene: View {
    @State private var isLight: Bool
    @State private var isOn = true
    @State private var colour = 0
    @State private var name = "Ada"
    @State private var level = 3
    @State private var count = 2
    @State private var isExpanded = false

    init(initiallyLight: Bool) {
        _isLight = State(wrappedValue: initiallyLight)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("Theme") { isLight.toggle() }
            Toggle("Confirm", isOn: $isOn)
            Picker("Colour", selection: $colour) {
                Text("Red").tag(0)
                Text("Blue").tag(1)
            }
            TextField("Name", text: $name)
            Slider("Level", value: $level, in: 0...7)
            Stepper("Count", value: $count, in: 1...4)
            DisclosureGroup("Details", isExpanded: $isExpanded) { Text("Body") }
        }
        .style(isLight ? .light : .default)
    }
}

private struct PressScene: View {
    @State private var count: Int

    init(initialCount: Int) {
        _count = State(wrappedValue: initialCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Count") { count += 1 }
            Text("Pressed \(count)")
        }
    }
}

private struct ExpansionScene: View {
    @State private var isExpanded: Bool

    init(initiallyExpanded: Bool) {
        _isExpanded = State(wrappedValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup("Details", isExpanded: $isExpanded) {
                Text("First child")
                Text("Second child")
            }
            Text("Below")
        }
    }
}

private struct SliderValueScene: View {
    @State private var value: Int

    init(initial: Int) {
        _value = State(wrappedValue: initial)
    }

    var body: some View {
        Slider("Level", value: $value, in: 0...7)
    }
}

private struct StepperValueScene: View {
    @State private var value: Int

    init(initial: Int) {
        _value = State(wrappedValue: initial)
    }

    var body: some View {
        Stepper("Count", value: $value, in: 1...4)
    }
}
