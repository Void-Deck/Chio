import SwiftTUIViews

/// A compact action with an accent focus outline over its enclosing surface.
/// An enabled press fills the padded label area immediately.
public struct ChioButtonStyle {
    public let theme: ChioStyle

    public init(theme: ChioStyle = .default) {
        self.theme = theme
    }
}

extension ChioButtonStyle: ButtonStyle {
    @MainActor
    public func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        let showsPressedFill = configuration.isEnabled && configuration.isPressed
        let isActive = showsPressedFill || (configuration.isEnabled && configuration.focusActive)
        let tone = configuration.role == .destructive ? theme.colors.error : theme.colors.accent
        let border = isActive ? tone : theme.colors.border
        let chromeOpacity = configuration.isEnabled ? 1.0 : 0.6
        configuration.label
            .padding(.horizontal, theme.spacing.horizontalInset)
            .foregroundStyle(configuration.isEnabled ? theme.colors.foreground : theme.colors.mutedText)
            .opacity(chromeOpacity)
            .background {
                Group {
                    if showsPressedFill {
                        Rectangle().fill(theme.colors.selectedSurface)
                    }
                }
                .transaction { $0.disablesAnimations = true }
            }
            .border(border.opacity(chromeOpacity), style: theme.treatments.borderStyle, placement: .outset)
            .animation(ChioMotion.standard, value: ChioMotion.ControlState(
                focusActive: configuration.focusActive, isEnabled: configuration.isEnabled
            ))
    }
}

extension ChioButtonStyle: Equatable {}
