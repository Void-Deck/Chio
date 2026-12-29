import SwiftTUIViews

/// A themed native stepper retaining its label, value and both pointer actions.
public struct ChioStepperStyle {
    public let theme: ChioStyle

    public init(theme: ChioStyle) {
        self.theme = theme
    }
}

extension ChioStepperStyle: StepperStyle {
    @MainActor
    public func makeBody(configuration: StepperStyleConfiguration) -> some View {
        StepperBody(theme: theme, configuration: configuration)
    }
}

extension ChioStepperStyle: Equatable {}

@MainActor
private struct StepperBody {
    let theme: ChioStyle
    let configuration: StepperStyleConfiguration
}

extension StepperBody: View {
    var body: some View {
        let isActive = configuration.isEnabled && (configuration.focusActive || configuration.isPressed)
        return HStack(spacing: theme.spacing.horizontalInset) {
            Text(configuration.focusActive && configuration.isEnabled ? "▌" : " ")
                .foregroundStyle(theme.colors.accent)
                .contentTransition(.opacity)
            configuration.label.foregroundStyle(theme.colors.secondaryText)
            configuration.decrement {
                Text(configuration.canDecrement ? "◀" : "◁")
                    .foregroundStyle(configuration.canDecrement ? theme.colors.accent : theme.colors.mutedText)
            }
            configuration.valueLabel.foregroundStyle(theme.colors.foreground)
            configuration.increment {
                Text(configuration.canIncrement ? "▶" : "▷")
                    .foregroundStyle(configuration.canIncrement ? theme.colors.accent : theme.colors.mutedText)
            }
            Spacer(minLength: 0)
        }
        .background(isActive ? theme.colors.selectedSurface : theme.colors.surface)
        .opacity(configuration.isEnabled ? 1 : 0.6)
        .animation(ChioMotion.standard, value: ChioMotion.ControlState(
            focusActive: configuration.focusActive, isEnabled: configuration.isEnabled
        ))
    }
}
