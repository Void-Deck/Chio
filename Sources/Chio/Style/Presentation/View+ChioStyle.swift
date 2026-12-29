import SwiftTUIViews

extension View {
    /// Scopes a style and installs Chio's native control styles.
    public func style(_ style: ChioStyle) -> some View {
        // Short modifier bodies limit stack use while SwiftTUI resolves a styled view.
        modifier(NativeContainers(style: style))
            .modifier(NativeControls(style: style))
            .modifier(BasePaint(style: style))
    }
}

private struct NativeContainers {
    let style: ChioStyle
}

extension NativeContainers: ViewModifier {
    func body(content: Content) -> some View {
        content
            .groupBoxStyle(ChioGroupBoxStyle(theme: style, titlePlacement: style.treatments.groupBoxTitlePlacement))
            .disclosureGroupStyle(ChioDisclosureGroupStyle(theme: style))
            .listStyle(ChioListStyle(theme: style))
            .tableStyle(ChioTableStyle(theme: style))
            .tabViewStyle(ChioTabViewStyle(theme: style))
            .scrollViewStyle(ChioScrollViewStyle(theme: style))
            .paletteStyle(ChioPaletteStyle(theme: style))
            .promptStyle(ChioPromptStyle(theme: style))
    }
}

private struct NativeControls {
    let style: ChioStyle
}

extension NativeControls: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(ChioTextFieldStyle(theme: style))
            .textEditorStyle(ChioTextEditorStyle(theme: style))
            .progressViewStyle(ChioProgressViewStyle(theme: style))
            .spinnerStyle(ChioSpinnerStyle(theme: style))
            .buttonStyle(ChioButtonStyle(theme: style))
            .linkStyle(ChioLinkStyle(theme: style))
            .pickerStyle(ChioPickerStyle(theme: style))
            .toggleStyle(ChioToggleStyle(theme: style))
            .sliderStyle(ChioSliderStyle(theme: style))
            .stepperStyle(ChioStepperStyle(theme: style))
    }
}

private struct BasePaint {
    let style: ChioStyle
}

extension BasePaint: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.chioStyle, style)
            .foregroundStyle(style.colors.foreground)
            .tint(style.colors.accent)
            .background(style.surfaces.canvas.resolve(base: style.colors.surface))
    }
}
