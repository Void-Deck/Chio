import SwiftTUIViews

/// A compact action with an accent focus outline over its enclosing surface.
public struct ChioButtonStyle {
    public let theme: ChioStyle

    public init(theme: ChioStyle = .default) {
        self.theme = theme
    }
}

extension ChioButtonStyle: ButtonStyle {
    @MainActor
    public func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        let isActive = configuration.isEnabled && (configuration.focusActive || configuration.isPressed)
        let tone = configuration.role == .destructive ? theme.colors.error : theme.colors.accent
        configuration.label
            .padding(.horizontal, theme.spacing.horizontalInset)
            .foregroundStyle(configuration.isEnabled ? theme.colors.foreground : theme.colors.mutedText)
            .border(isActive ? tone : theme.colors.border,
                    style: theme.treatments.borderStyle, placement: .outset)
            .opacity(configuration.isEnabled ? 1 : 0.6)
            .animation(ChioMotion.standard, value: ChioMotion.ControlState(
                focusActive: configuration.focusActive, isEnabled: configuration.isEnabled
            ))
    }
}

extension ChioButtonStyle: Equatable {}
