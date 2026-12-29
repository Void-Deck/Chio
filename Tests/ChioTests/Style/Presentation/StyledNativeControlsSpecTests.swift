import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

/// `.style(_:)` gives each native control the matching public Chio control style, and paints the
/// default text colour, tint and canvas. The nearest style wins, and so does an application's own control style.
@MainActor
struct StyledNativeControlsSpecTests {
    @Test("Each native control looks as if its public Chio style were applied by hand",
          arguments: NativeControl.allCases, SpecTheme.allCases)
    func look(control: NativeControl, theme: SpecTheme) throws {
        let styled = try frame(of: control.view().style(theme.style))

        try #expect(styled == frame(of: painted(control.view(styledBy: theme.style), by: theme.style)))
        // Without its Chio style the control looks different, so the comparison can fail.
        try #expect(styled != frame(of: painted(control.view(), by: theme.style)))
    }

    @Test("Inside two styles, each native control follows the nearest one completely", arguments: NativeControl.allCases)
    func nestedStyle(control: NativeControl) throws {
        let nearest = control.view().style(.opencode)

        try #expect(frame(of: nearest.style(.light)) == frame(of: nearest))
    }

    @Test("A control style that the application sets inside the subtree replaces Chio's",
          arguments: NativeControl.allCases.filter { ![.list, .slider, .stepper].contains($0) })
    func applicationStyle(control: NativeControl) throws {
        let own = ChioStyle.default.replacing(
            colors: ChioStyle.Colors(
                accent: .red, heading: .green, foreground: .blue, secondaryText: .cyan, mutedText: .magenta,
                surface: .black, selectedSurface: .yellow, border: .white, success: .green, warning: .yellow, error: .red
            ),
            treatments: ChioStyle.Treatments(borderStyle: .double, progressFilledGlyph: "#", progressEmptyGlyph: ".")
        )
        let styled = try frame(of: control.view(styledBy: own).style(.default))

        try #expect(styled == frame(of: painted(control.view(styledBy: own), by: .default)))
        try #expect(styled != frame(of: control.view().style(.default)))
    }

    // Chio's styles for these controls have no colours of their own, so the application picks a native style.
    @Test("A native list, slider or stepper style inside the subtree replaces Chio's")
    func applicationNativeStyle() throws {
        let list = NativeControl.list.view().listStyle(InsetGroupedListStyle())
        let slider = NativeControl.slider.view().sliderStyle(LinearSliderStyle())
        let stepper = NativeControl.stepper.view().stepperStyle(CompactStepperStyle())

        try #expect(frame(of: list.style(.default)) == frame(of: painted(list, by: .default)))
        try #expect(frame(of: slider.style(.default)) == frame(of: painted(slider, by: .default)))
        try #expect(frame(of: stepper.style(.default)) == frame(of: painted(stepper, by: .default)))
        try #expect(frame(of: list.style(.default)) != frame(of: NativeControl.list.view().style(.default)))
        try #expect(frame(of: slider.style(.default)) != frame(of: NativeControl.slider.view().style(.default)))
        try #expect(frame(of: stepper.style(.default)) != frame(of: NativeControl.stepper.view().style(.default)))
    }

    /// What `.style` does besides the control styles: environment value, text colour, tint and canvas.
    private func painted(_ view: some View, by style: ChioStyle) -> some View {
        view.environment(\.chioStyle, style)
            .foregroundStyle(style.colors.foreground)
            .tint(style.colors.accent)
            .background(style.surfaces.canvas.resolve(base: style.colors.surface))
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

enum NativeControl: String, CaseIterable, Sendable {
    case groupBox, disclosureGroup, list, table, tabView, scrollView, alert, palette
    case textField, textEditor, picker, toggle, slider, stepper, button, link, progressView, spinner

    /// The control on its own, or with its Chio control style applied by hand.
    @MainActor
    func view(styledBy style: ChioStyle? = nil) -> AnyView {
        switch self {
        case .groupBox:
            let box = GroupBox("Night") { Text("Seven hours") }
            return style.map {
                AnyView(box.groupBoxStyle(ChioGroupBoxStyle(theme: $0, titlePlacement: $0.treatments.groupBoxTitlePlacement)))
            } ?? AnyView(box)
        case .disclosureGroup:
            let group = DisclosureGroup("Details", isExpanded: .constant(true)) { Text("Seven hours") }
            return style.map { AnyView(group.disclosureGroupStyle(ChioDisclosureGroupStyle(theme: $0))) } ?? AnyView(group)
        case .list:
            let list = List(["Monday", "Tuesday"], id: \.self, selection: .constant("Monday")) { Text($0) }
            return style.map { AnyView(list.listStyle(ChioListStyle(theme: $0))) } ?? AnyView(list)
        case .table:
            let table = Table(columns: [TableColumn("Night"), TableColumn("Hours")]) {
                TableRow {
                    Text("Monday")
                    Text("Seven")
                }
            }
            return style.map { AnyView(table.tableStyle(ChioTableStyle(theme: $0))) } ?? AnyView(table)
        case .tabView:
            let tabs = TabView(selection: .constant(0)) {
                Tab("Night", value: 0) { Text("Seven hours") }
                Tab("Week", value: 1) { Text("Fifty hours") }
            }
            return style.map { AnyView(tabs.tabViewStyle(ChioTabViewStyle(theme: $0))) } ?? AnyView(tabs)
        case .scrollView:
            let scrollView = ScrollView { Text("Seven hours").frame(height: 40) }
            return style.map { AnyView(scrollView.scrollViewStyle(ChioScrollViewStyle(theme: $0))) } ?? AnyView(scrollView)
        case .alert:
            let alert = Text("Night").alert("Delete the night?", isPresented: .constant(true))
            // The alert's own button follows the button style.
            return style.map {
                AnyView(alert.promptStyle(ChioPromptStyle(theme: $0)).buttonStyle(ChioButtonStyle(theme: $0)))
            } ?? AnyView(alert)
        case .palette:
            let palette = Text("Night").panel(id: "night").paletteCommand(name: "Delete") {}
                .paletteSheet("Commands", isPresented: .constant(true))
            return style.map { AnyView(palette.paletteStyle(ChioPaletteStyle(theme: $0))) } ?? AnyView(palette)
        case .textField:
            let field = TextField("Name", text: .constant("Ada"))
            return style.map { AnyView(field.textFieldStyle(ChioTextFieldStyle(theme: $0))) } ?? AnyView(field)
        case .textEditor:
            let editor = TextEditor(text: .constant("Slept well")).frame(height: 5)
            return style.map { AnyView(editor.textEditorStyle(ChioTextEditorStyle(theme: $0))) } ?? AnyView(editor)
        case .picker:
            let picker = Picker("Unit", selection: .constant(0)) {
                Text("Hours").tag(0)
                Text("Minutes").tag(1)
            }
            return style.map { AnyView(picker.pickerStyle(ChioPickerStyle(theme: $0))) } ?? AnyView(picker)
        case .toggle:
            let toggle = Toggle("Weekly summary", isOn: .constant(true))
            return style.map { AnyView(toggle.toggleStyle(ChioToggleStyle(theme: $0))) } ?? AnyView(toggle)
        // Slider and stepper styles take no theme. They read it from the environment.
        case .slider:
            let slider = Slider("Goal", value: .constant(3), in: 0...7)
            return style.map { AnyView(slider.sliderStyle(ChioSliderStyle()).environment(\.chioStyle, $0)) } ?? AnyView(slider)
        case .stepper:
            let stepper = Stepper("Goal", value: .constant(3), in: 0...7)
            return style.map { AnyView(stepper.stepperStyle(ChioStepperStyle()).environment(\.chioStyle, $0)) } ?? AnyView(stepper)
        case .button:
            let button = Button("Save") {}
            return style.map { AnyView(button.buttonStyle(ChioButtonStyle(theme: $0))) } ?? AnyView(button)
        case .link:
            let link = Link("Guide", destination: "guide.md")
            return style.map { AnyView(link.linkStyle(ChioLinkStyle(theme: $0))) } ?? AnyView(link)
        case .progressView:
            let progress = ProgressView(value: 0.5)
            return style.map { AnyView(progress.progressViewStyle(ChioProgressViewStyle(theme: $0))) } ?? AnyView(progress)
        case .spinner:
            let spinner = Spinner()
            return style.map { AnyView(spinner.spinnerStyle(ChioSpinnerStyle(theme: $0))) } ?? AnyView(spinner)
        }
    }
}
