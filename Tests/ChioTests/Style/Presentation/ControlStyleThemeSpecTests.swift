import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// A Chio control style draws with the theme it is given, whatever `.style(_:)` surrounds it.
/// Here every control is given the opencode theme inside a light view.
@MainActor
struct ControlStyleThemeSpecTests {
    // The slider, the stepper and the toast have their own tests below.
    @Test("A control given a theme looks as it does where that theme surrounds it",
          arguments: NativeControl.allCases.filter { ![.slider, .stepper].contains($0) })
    func nativeControl(control: NativeControl) throws {
        let expected = try frame(of: control.view().style(.opencode))

        try #expect(frame(of: insideLight(control.view(styledBy: .opencode))) == expected)
        // Without its own theme the control turns light, so the comparison can fail.
        try #expect(frame(of: insideLight(control.view())) != expected)
    }

    @Test("A slider given a theme looks as it does where that theme surrounds it")
    func slider() throws {
        let slider = NativeControl.slider.view()
        let expected = try frame(of: slider.style(.opencode))

        try #expect(frame(of: insideLight(slider.sliderStyle(ChioSliderStyle(theme: .opencode)))) == expected)
        try #expect(frame(of: insideLight(slider)) != expected)
        #expect(ChioSliderStyle(theme: .opencode).theme == .opencode)
    }

    @Test("A stepper given a theme looks as it does where that theme surrounds it")
    func stepper() throws {
        let stepper = NativeControl.stepper.view()
        let expected = try frame(of: stepper.style(.opencode))

        try #expect(frame(of: insideLight(stepper.stepperStyle(ChioStepperStyle(theme: .opencode)))) == expected)
        try #expect(frame(of: insideLight(stepper)) != expected)
        #expect(ChioStepperStyle(theme: .opencode).theme == .opencode)
    }

    // `.style(_:)` does not reach toasts, so both sides name the toast's theme.
    @Test("A toast given a theme looks as it does where that theme surrounds it")
    func toast() throws {
        let night = Text("Night")
        let toast = night.toast("Saved", isPresented: .constant(true), style: ChioToastStyle(theme: .opencode))
        let lightToast = night.toast("Saved", isPresented: .constant(true), style: ChioToastStyle(theme: .light))
        let expected = try frame(of: toast.style(.opencode))

        try #expect(frame(of: insideLight(toast)) == expected)
        try #expect(frame(of: insideLight(lightToast)) != expected)
    }

    @Test("The instrument style takes no theme and follows the surrounding one", arguments: SpecTheme.allCases)
    func instrumentLabeledContent(theme: SpecTheme) throws {
        let reading = LabeledContent("Temperature", value: "21.4").labeledContentStyle(.instrument)
        let textCells = try frame(of: reading.style(theme.style)).cells.joined().filter { $0.character != " " }
        let label = textCells.prefix("Temperature".count)
        let value = textCells.dropFirst("Temperature".count)

        #expect(String(label.map(\.character)) == "Temperature")
        #expect(label.allSatisfy { $0.style?.foregroundColor == theme.style.colors.mutedText })
        #expect(String(value.map(\.character)) == "21.4")
        #expect(value.allSatisfy { $0.style?.foregroundColor == theme.style.colors.accent })
    }

    /// A light view around the control. The text colour, tint and canvas next to the control are opencode's,
    /// because those belong to the surroundings and not to the control style.
    private func insideLight(_ control: some View) -> some View {
        let opencode = ChioStyle.opencode
        return control
            .foregroundStyle(opencode.colors.foreground)
            .tint(opencode.colors.accent)
            .background(opencode.surfaces.canvas.resolve(base: opencode.colors.surface))
            .style(.light)
    }

    /// The screen one second after Tab, so that a focused control shows its focus colours.
    private func frame(of view: some View) throws -> RasterSurface {
        let harness = try RunLoopTestHarness(size: CellSize(width: 40, height: 20)) { view }
        defer { harness.shutdown() }
        try harness.press(KeyPress(.tab))
        try harness.advance(by: .seconds(1))
        return harness.frame
    }
}
