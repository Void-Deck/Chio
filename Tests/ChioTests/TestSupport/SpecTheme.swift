import Chio

/// Themes named by the spec.
enum SpecTheme: String, CaseIterable, Sendable {
    case standard, light, btop, opencode

    var style: ChioStyle {
        switch self {
        case .standard: .default
        case .light: .light
        case .btop: .btop
        case .opencode: .opencode
        }
    }
}
