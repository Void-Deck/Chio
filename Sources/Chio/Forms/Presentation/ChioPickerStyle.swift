import SwiftTUIViews

/// A one-row selected value; native arrows and wheel input step through options.
public struct ChioPickerStyle {
    public let theme: ChioStyle
    public let showsLabel: Bool

    public init(theme: ChioStyle = .default, showsLabel: Bool = true) {
        self.theme = theme
        self.showsLabel = showsLabel
    }
}

extension ChioPickerStyle: PickerStyle {
    @MainActor
    public func selectionDelta(for event: KeyEvent) -> Int? {
        switch event {
        case .arrowUp, .arrowLeft: -1
        case .arrowDown, .arrowRight: 1
        default: nil
        }
    }

    @MainActor
    public func makeBody(configuration: PickerStyleConfiguration) -> some View {
        let motionValue = PickerMotionValue(
            controlState: ChioMotion.ControlState(focusActive: configuration.focusActive, isEnabled: configuration.isEnabled),
            selectedIndex: configuration.selectedIndex
        )
        let isActive = configuration.focusActive && configuration.isEnabled
        HStack(spacing: 1) {
            Text(isActive ? "▌" : " ")
                .foregroundStyle(theme.colors.accent)
                .contentTransition(.opacity)
            if showsLabel {
                configuration.label.foregroundStyle(theme.colors.secondaryText)
            }
            Text("◂").foregroundStyle(isActive ? theme.colors.accent : theme.colors.mutedText)
            Text(configuration.selectedIndex.map { configuration.options[$0].label } ?? "Choose…")
                .foregroundStyle(configuration.selectedIndex == nil
                    ? theme.colors.mutedText : theme.colors.foreground)
                .lineLimit(1)
                .contentTransition(.opacity)
            Text("▸").foregroundStyle(isActive ? theme.colors.accent : theme.colors.mutedText)
            Spacer(minLength: 0)
        }
        .background(isActive ? theme.colors.selectedSurface : theme.colors.surface)
        .opacity(configuration.isEnabled ? 1 : 0.6)
        .animation(ChioMotion.standard, value: motionValue)
    }
}

extension ChioPickerStyle: Equatable {}

private struct PickerMotionValue {
    let controlState: ChioMotion.ControlState
    let selectedIndex: Int?
}

extension PickerMotionValue: Equatable {}
