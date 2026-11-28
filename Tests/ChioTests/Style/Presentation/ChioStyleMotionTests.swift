import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// Supplementary implementer checks through native input and the virtual clock.
@MainActor
struct ChioStyleMotionTests {
    @Test(arguments: StyleMotionControl.allCases)
    fileprivate func motionSettles(_ control: StyleMotionControl) throws {
        let normal = try captureMotion(control, reduced: false)
        let reduced = try captureMotion(control, reduced: true)
        let before = try #require(normal.frames.first)
        let after = try #require(reduced.frames.last)

        #expect(before.cells != after.cells)
        #expect(normal.frames.last?.cells == after.cells)
        #expect(reduced.frames.count == 2)
        #expect(reduced.elapsed == .zero)
        #expect(normal.elapsed == .milliseconds(165) || normal.elapsed == .milliseconds(198))
        #expect(normal.frames.dropFirst(2).dropLast().contains {
            $0.cells != before.cells && $0.cells != after.cells
        })
    }
}

private enum StyleMotionControl: String, CaseIterable {
    case button, textField, textEditor, toggle, picker, slider, stepper, disclosure, tabs, palette

    var key: KeyPress {
        switch self {
        case .toggle: KeyPress(.space)
        case .picker, .tabs: KeyPress(.arrowRight)
        case .palette: KeyPress(.arrowDown)
        default: KeyPress(.tab)
        }
    }
}

@MainActor
private func captureMotion(_ control: StyleMotionControl, reduced: Bool) throws -> (
    frames: [RasterSurface], elapsed: Duration
) {
    let harness = try RunLoopTestHarness(size: CellSize(width: 44, height: 16)) {
        StyleMotionFixture(control: control)
            .style(.default)
            .environment(\.accessibilityReduceMotion, reduced)
    }
    defer { harness.shutdown() }
    let startupFrames = try harness.advance(by: .milliseconds(198))
    try #require(startupFrames <= 6)
    let start = harness.now
    var frames = [harness.frame]
    try harness.press(control.key)
    frames.append(harness.frame)
    for _ in 0..<6 {
        guard try harness.advanceToNextWake() else { break }
        frames.append(harness.frame)
    }
    #expect(harness.nextWake == nil)
    return (frames, start.duration(to: harness.now))
}

@MainActor
private struct StyleMotionFixture: View {
    let control: StyleMotionControl
    @State private var text = "Draft"
    @State private var flag = false
    @State private var choice = 0
    @State private var amount = 50.0
    @State private var count = 5
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch control {
            case .button:
                Button("Publish") {}
                Button("Discard", role: .destructive) {}
            case .textField:
                TextField("Name", text: $text).frame(width: 24)
                unfocusedAction
            case .textEditor:
                TextEditor(text: $text).frame(width: 24, height: 4)
                unfocusedAction
            case .toggle:
                Toggle("Automatic runs", isOn: $flag)
            case .picker:
                Picker("Runner size", selection: $choice) {
                    Text("Small").tag(0)
                    Text("Medium").tag(1)
                }
            case .slider:
                Slider("Volume", value: $amount, in: 0...100, step: 5).frame(width: 30)
                unfocusedAction
            case .stepper:
                Stepper("Copies", value: $count, in: 0...10)
                unfocusedAction
            case .disclosure:
                DisclosureGroup("Logs", isExpanded: $expanded) { Text("Build log") }
                unfocusedAction
            case .tabs:
                TabView(selection: $choice) {
                    Tab("Overview", value: 0) { Text("Overview content") }
                    Tab("History", value: 1) { Text("History content") }
                }
            case .palette:
                Text("Workspace")
                    .panel(id: "style-motion-palette")
                    .paletteCommand(name: "Run planner") {}
                    .paletteCommand(name: "Open report") {}
                    .paletteSheet("Commands", isPresented: .constant(true))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var unfocusedAction: some View {
        Button("Continue") {}.buttonStyle(.plain)
    }
}
