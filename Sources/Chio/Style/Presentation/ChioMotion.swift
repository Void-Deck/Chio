import SwiftTUIViews

enum ChioMotion {
    static let standard = Animation.easeOut(duration: .milliseconds(165))

    struct ControlState {
        let focusActive: Bool
        let isEnabled: Bool
    }
}

extension ChioMotion.ControlState: Equatable {}
