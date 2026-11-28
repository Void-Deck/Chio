import SwiftTUIViews

enum ChioMotion {
    static let standard = Animation.easeOut(duration: .milliseconds(165))

    struct Focus {
        let isActive: Bool
        let isEnabled: Bool
    }
}

extension ChioMotion.Focus: Equatable {}
