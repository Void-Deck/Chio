import Chio
import Foundation
import SwiftTUIRuntime
import Testing

// Spec-derived tests for PRESSED-DISABLED-SPEC.md, observable checks 1, 2 and 5 (button).
// Pressed state: a real pointer press through HostedSceneSession.send(.mouse(.down)); the
// pointer is held (no .up) so the button stays pressed while the frame is read.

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

/// Resolves colours as the terminal writer does: an OKLab mix over the backdrop weighted by alpha.
enum SpecColor {
    static func resolved(_ color: Color, over backdrop: Color) -> Color {
        let alpha = color.alpha
        if alpha >= 1 { return color }
        if alpha <= 0 { return backdrop }
        let under = oklab(backdrop), over = oklab(color)
        let mixed = (under.0 + (over.0 - under.0) * alpha,
                     under.1 + (over.1 - under.1) * alpha,
                     under.2 + (over.2 - under.2) * alpha)
        let rgb = fromOKLab(mixed)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }

    /// The colour `color` would have at `opacity` over `backdrop` (both opaque).
    static func mixed(_ color: Color, over backdrop: Color, opacity: Double) -> Color {
        var translucent = color
        translucent.alpha = opacity
        return resolved(translucent, over: backdrop)
    }

    static func isClose(_ lhs: Color, _ rhs: Color, tolerance: Double = 0.012) -> Bool {
        abs(lhs.red - rhs.red) <= tolerance && abs(lhs.green - rhs.green) <= tolerance
            && abs(lhs.blue - rhs.blue) <= tolerance
    }

    private static func toLinear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func fromLinear(_ value: Double) -> Double {
        let clamped = max(0, min(1, value))
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
    }

    private static func oklab(_ color: Color) -> (Double, Double, Double) {
        let r = toLinear(color.red), g = toLinear(color.green), b = toLinear(color.blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func fromOKLab(_ lab: (Double, Double, Double)) -> (Double, Double, Double) {
        let l = pow(lab.0 + 0.3963377774 * lab.1 + 0.2158037573 * lab.2, 3)
        let m = pow(lab.0 - 0.1055613458 * lab.1 - 0.0638541728 * lab.2, 3)
        let s = pow(lab.0 - 0.0894841775 * lab.1 - 1.2914855480 * lab.2, 3)
        return (fromLinear(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                fromLinear(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                fromLinear(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}

@MainActor
@Suite(.serialized)
struct ChioButtonPressedSpecTests {
    @Test("Check 1: a held pointer press fills the label area with selectedSurface and keeps the tone border",
          arguments: SpecTheme.allCases, [false, true])
    func pressedFill(theme: SpecTheme, destructive: Bool) async throws {
        let style = theme.style
        let label = destructive ? "Remove" : "Publish"
        let tone = destructive ? style.colors.error : style.colors.accent
        try await withSession(theme: theme) { session, recorder, _ in
            let node = try buttonNode(label, in: try #require(recorder.latest))
            session.send(.mouse(MouseEvent(kind: .down(.primary), location: center(of: node.rect))))
            // The fill is instant; the border change (focus moves to a pressed button) eases, so wait for it to settle.
            let pressed = try await recorder.wait(description: "\(label) shows the pressed fill and settled tone border") {
                Self.interior(of: label, in: $0).allSatisfy { Self.isSelectedSurface($0, style: style) }
                    && Self.border(label, is: tone, in: $0)
            }
            expectPressed(pressed, label: label, style: style, tone: tone)
        }
    }

    @Test("Check 1: released and focused paint is unchanged, with the tone border over the enclosing surface",
          arguments: SpecTheme.allCases)
    func releasedFocused(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme) { _, recorder, _ in
            let frame = try await recorder.wait(description: "Publish focused with settled borders") {
                $0.isFocused("Publish") && Self.border("Publish", is: style.colors.accent, in: $0)
                    && Self.border("Remove", is: style.colors.border, in: $0)
            }
            let interior = Self.interior(of: "Publish", in: frame)
            #expect(!interior.isEmpty)
            #expect(interior.allSatisfy { $0.style?.backgroundColor == style.colors.surface },
                    "focused, released button shows the enclosing surface")
            #expect(Self.corner(of: "Publish", in: frame).style?.foregroundColor == style.colors.accent)
            // Unfocused neighbour keeps the neutral border and the surface.
            #expect(Self.interior(of: "Remove", in: frame).allSatisfy { $0.style?.backgroundColor == style.colors.surface })
            #expect(Self.corner(of: "Remove", in: frame).style?.foregroundColor == style.colors.border)
        }
    }

    @Test("Check 1: releasing the pointer removes the pressed fill",
          arguments: SpecTheme.allCases)
    func releaseRestoresPaint(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme) { session, recorder, _ in
            let node = try buttonNode("Remove", in: try #require(recorder.latest))
            let point = center(of: node.rect)
            session.send(.mouse(MouseEvent(kind: .down(.primary), location: point)))
            let pressed = try await recorder.wait(description: "pressed") {
                Self.interior(of: "Remove", in: $0).allSatisfy { Self.isSelectedSurface($0, style: style) }
            }
            session.send(.mouse(MouseEvent(kind: .up(.primary), location: point)))
            let released = try await recorder.wait(after: pressed.sequence, description: "pressed fill removed, settled") {
                Self.interior(of: "Remove", in: $0).allSatisfy { $0.style?.backgroundColor == style.colors.surface }
                    && Self.border("Remove", is: style.colors.error, in: $0)
            }
            #expect(released.isFocused("Remove"))
            #expect(Self.corner(of: "Remove", in: released).style?.foregroundColor == style.colors.error,
                    "released and focused: tone border over the surface, as today")
        }
    }

    @Test("Check 2: a pointer press on a disabled button changes nothing visible",
          arguments: SpecTheme.allCases)
    func disabledPressedEqualsDisabled(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme) { session, recorder, _ in
            let initial = try #require(recorder.latest)
            let node = try buttonNode("Unavailable", in: initial)
            let before = Self.cells(of: node.rect, in: initial)
            session.send(.mouse(MouseEvent(kind: .down(.primary), location: center(of: node.rect))))
            // Let the runtime process the press; a disabled button must not repaint differently.
            try await Task.sleep(for: .milliseconds(400))
            let after = Self.cells(of: node.rect, in: try #require(recorder.latest))
            #expect(after == before, "disabled and pressed paints identically to disabled")
            #expect(!after.contains { $0.style?.backgroundColor == style.colors.selectedSurface })
            // Dimming stays: the label foreground is translucent or dimmer than the enabled foreground.
            let glyph = try #require(after.first { $0.character == "U" })
            #expect(glyph.style?.foregroundColor != style.colors.foreground)
        }
    }

    @Test("Check 5: under reduced motion the pressed fill and the focus change land on their key frame",
          arguments: SpecTheme.allCases)
    func reducedMotionEndStates(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme, reduceMotion: true) { session, recorder, _ in
            let initial = try #require(recorder.latest)
            let node = try buttonNode("Remove", in: initial)
            session.send(.key(.tab))
            let focused = try await recorder.wait(after: initial.sequence, description: "first frame after Tab") { _ in true }
            #expect(focused.isFocused("Remove"))
            #expect(Self.corner(of: "Remove", in: focused).style?.foregroundColor == style.colors.error,
                    "focus border reaches its end colour on the key frame")
            #expect(Self.corner(of: "Publish", in: focused).style?.foregroundColor == style.colors.border)
            session.send(.mouse(MouseEvent(kind: .down(.primary), location: center(of: node.rect))))
            let pressed = try await recorder.wait(after: focused.sequence, description: "first frame after press") { _ in true }
            expectPressed(pressed, label: "Remove", style: style, tone: style.colors.error)
        }
    }

    // MARK: Helpers

    /// A settled frame: the button's border has finished its 165 ms focus ease and shows exactly `color`.
    private static func border(_ label: String, is color: Color, in frame: SemanticHostFrame) -> Bool {
        corner(of: label, in: frame).style?.foregroundColor == color
    }

    private func expectPressed(_ frame: SemanticHostFrame, label: String, style: ChioStyle, tone: Color) {
        let interior = Self.interior(of: label, in: frame)
        #expect(!interior.isEmpty)
        #expect(interior.allSatisfy { Self.isSelectedSurface($0, style: style) },
                "\(label) label area is selectedSurface")
        #expect(Self.corner(of: label, in: frame).style?.foregroundColor == tone, "\(label) keeps its tone border")
        let glyph = interior.first { $0.character == label.first }
        #expect(glyph?.style?.foregroundColor == style.colors.foreground, "label foreground is kept")
    }

    private static func isSelectedSurface(_ cell: RasterCell, style: ChioStyle) -> Bool {
        guard let background = cell.style?.backgroundColor else { return false }
        return SpecColor.isClose(SpecColor.resolved(background, over: style.colors.surface), style.colors.selectedSurface)
    }

    private func buttonNode(_ label: String, in frame: SemanticHostFrame) throws -> AccessibilityNode {
        try #require(frame.semantics.accessibilityNodes.first { $0.role == .button && $0.label == label })
    }

    private func center(of rect: CellRect) -> Point {
        Point(x: Double(rect.origin.x + rect.size.width / 2), y: Double(rect.origin.y + rect.size.height / 2))
    }

    /// Padded label area: the node rect without its one-cell border.
    private static func interior(of label: String, in frame: SemanticHostFrame) -> [RasterCell] {
        guard let node = frame.semantics.accessibilityNodes.first(where: { $0.role == .button && $0.label == label })
        else { return [] }
        let rect = node.rect
        guard rect.size.height > 2, rect.size.width > 2 else { return [] }
        return ((rect.origin.y + 1)..<(rect.maxY - 1)).flatMap { y in
            ((rect.origin.x + 1)..<(rect.maxX - 1)).map { x in frame.raster.cells[y][x] }
        }
    }

    private static func corner(of label: String, in frame: SemanticHostFrame) -> RasterCell {
        guard let node = frame.semantics.accessibilityNodes.first(where: { $0.role == .button && $0.label == label })
        else { return RasterCell(character: " ") }
        return frame.raster.cells[node.rect.origin.y][node.rect.origin.x]
    }

    private static func cells(of rect: CellRect, in frame: SemanticHostFrame) -> [RasterCell] {
        (rect.origin.y..<rect.maxY).flatMap { y in (rect.origin.x..<rect.maxX).map { x in frame.raster.cells[y][x] } }
    }

    private func withSession(
        theme: SpecTheme,
        reduceMotion: Bool = false,
        _ body: (HostedSceneSession, HostedFrameRecorder, Task<RunLoopExitReason, any Error>) async throws -> Void
    ) async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 14), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: PressedSpecApp(theme: theme, reduceMotion: reduceMotion),
                                             sceneID: "button-pressed-spec", surface: surface)
        let run = Task { try await session.start() }
        do {
            _ = try await recorder.wait(description: "initial settled frame with Publish focused") {
                $0.isFocused("Publish") && $0.semantics.accessibilityNodes.contains { $0.label == "Unavailable" }
                    && Self.border("Publish", is: theme.style.colors.accent, in: $0)
            }
            try await body(session, recorder, run)
            session.stop()
            _ = try await run.value
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }
}

private struct PressedSpecApp {
    let theme: SpecTheme
    let reduceMotion: Bool
    nonisolated init() { theme = .standard; reduceMotion = false }
    nonisolated init(theme: SpecTheme, reduceMotion: Bool) { self.theme = theme; self.reduceMotion = reduceMotion }
}

extension PressedSpecApp: App {
    var body: some Scene {
        WindowGroup(id: "button-pressed-spec") { PressedSpecView(theme: theme, reduceMotion: reduceMotion) }
            .exitOnKeys([])
    }
}

@MainActor
private struct PressedSpecView: View {
    let theme: SpecTheme
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Publish") {}
            Button("Remove", role: .destructive) {}
            Button("Unavailable") {}.disabled(true)
        }
        .buttonStyle(ChioButtonStyle(theme: theme.style))
        .environment(\.accessibilityReduceMotion, reduceMotion)
        .background(theme.style.colors.surface)
    }
}

extension SemanticHostFrame {
    func isFocused(_ label: String) -> Bool {
        semantics.accessibilityNodes.contains { $0.identity == focusedIdentity && $0.label == label }
    }
}
