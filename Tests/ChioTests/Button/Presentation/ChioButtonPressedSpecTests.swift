import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for the pressed button treatment. Contracts: Docs/Decisions/Themes.md (button
// paint, disabled dimming) and Docs/Decisions/Motion.md "Delivered style motion" (focus and enabled
// changes ease over 165 ms; a press switches at once; reduced motion applies end states on the key
// frame). Pressed state: a real pointer press, MouseEvent(.down) sent through RunLoopTestHarness.send.
// The harness renders synchronously on its virtual clock, so "the first frame after the press" is the
// frame it presents when send returns. The pointer stays down until the test sends .up.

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
    @Test("A pointer press fills the label area with selectedSurface on the first frame and keeps the tone border",
          arguments: SpecTheme.allCases, ["Publish", "Remove"])
    func pressedFillOnFirstFrame(theme: SpecTheme, label: String) throws {
        let style = theme.style
        let box = ButtonBox.named(label, style: style)
        let tone = label == "Remove" ? style.colors.error : style.colors.accent
        let harness = try makeHarness(theme: theme)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        // Control: before the press the label area shows the enclosing surface.
        #expect(box.interior(in: harness.frame).allSatisfy { Self.isColor($0.background, style.colors.surface) })

        try harness.send(MouseEvent(kind: .down(.primary), location: box.center))
        // The pressed fill is instant: it must be on the very first frame after the press,
        // including when the press also moves focus onto the button (Remove).
        let first = box.interior(in: harness.frame)
        #expect(!first.isEmpty)
        #expect(first.allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) },
                "\(label): fill missing on the first frame after the press")

        // Settled: the fill is held and the border is the tone.
        try StyleMotionDriver.runToRest(harness)
        let settled = TerminalBlend.resolve(harness.frame)
        #expect(box.interior(in: settled).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) })
        #expect(Self.isColor(box.corner(in: settled).foreground, tone), "\(label) keeps its tone border")
        let glyph = box.interior(in: settled).first { $0.character == label.first }
        #expect(glyph.map { Self.isColor($0.foreground, style.colors.foreground) } == true, "label foreground is kept")
    }

    @Test("Releasing the pointer removes the fill on the first frame after the release",
          arguments: SpecTheme.allCases, ["Publish", "Remove"])
    func releaseRemovesFillOnFirstFrame(theme: SpecTheme, label: String) throws {
        let style = theme.style
        let box = ButtonBox.named(label, style: style)
        let tone = label == "Remove" ? style.colors.error : style.colors.accent
        let harness = try makeHarness(theme: theme)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        try harness.send(MouseEvent(kind: .down(.primary), location: box.center))
        try StyleMotionDriver.runToRest(harness)
        #expect(box.interior(in: harness.frame).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) })

        try harness.send(MouseEvent(kind: .up(.primary), location: box.center))
        let first = box.interior(in: harness.frame)
        #expect(first.allSatisfy { Self.isColor($0.background, style.colors.surface) },
                "\(label): fill still present on the first frame after the release")
        try StyleMotionDriver.runToRest(harness)
        let settled = TerminalBlend.resolve(harness.frame)
        #expect(box.interior(in: settled).allSatisfy { Self.isColor($0.background, style.colors.surface) })
        #expect(Self.isColor(box.corner(in: settled).foreground, tone),
                "released and focused: tone border over the surface, as today")
    }

    @Test("Released paint is unchanged: the focused button shows the tone border over the surface",
          arguments: SpecTheme.allCases)
    func releasedFocused(theme: SpecTheme) throws {
        let style = theme.style
        let harness = try makeHarness(theme: theme)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        let frame = TerminalBlend.resolve(harness.frame)
        let publish = ButtonBox.named("Publish", style: style), remove = ButtonBox.named("Remove", style: style)
        #expect(publish.interior(in: frame).allSatisfy { Self.isColor($0.background, style.colors.surface) })
        #expect(Self.isColor(publish.corner(in: frame).foreground, style.colors.accent))
        #expect(remove.interior(in: frame).allSatisfy { Self.isColor($0.background, style.colors.surface) })
        #expect(Self.isColor(remove.corner(in: frame).foreground, style.colors.border))
    }

    @Test("A pointer press on a disabled button changes nothing, proven against a pressed enabled control",
          arguments: SpecTheme.allCases)
    func disabledPressedEqualsDisabled(theme: SpecTheme) throws {
        let style = theme.style
        let disabled = ButtonBox.named("Unavailable", style: style)
        let control = ButtonBox.named("Remove", style: style)
        let harness = try makeHarness(theme: theme)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        let before = disabled.cells(in: harness.frame)

        try harness.send(MouseEvent(kind: .down(.primary), location: disabled.center))
        #expect(disabled.cells(in: harness.frame) == before, "disabled and pressed paints identically on the first frame")
        try StyleMotionDriver.runToRest(harness)
        #expect(disabled.cells(in: harness.frame) == before, "and once settled")
        #expect(!disabled.cells(in: harness.frame).contains { Self.isColor($0.background, style.colors.selectedSurface) })
        try harness.send(MouseEvent(kind: .up(.primary), location: disabled.center))

        // Positive control: the same route presses an enabled button in this scene, and a fresh
        // frame after that input shows its fill while the disabled button is still unchanged.
        let frameCount = harness.frameCount
        try harness.send(MouseEvent(kind: .down(.primary), location: control.center))
        #expect(harness.frameCount > frameCount, "the control press produced a post-input frame")
        #expect(control.interior(in: harness.frame).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) },
                "control: the enabled button fills on its first frame")
        #expect(disabled.cells(in: harness.frame) == before, "disabled button unchanged next to the pressed control")
        // Dimming stays: the disabled label is not the enabled foreground.
        let glyph = disabled.interior(in: TerminalBlend.resolve(harness.frame)).first { $0.character == "U" }
        #expect(glyph.map { !Self.isColor($0.foreground, style.colors.foreground) } == true)
    }

    @Test("Under reduced motion the focus change and the pressed fill land on their key frame",
          arguments: SpecTheme.allCases)
    func reducedMotionEndStates(theme: SpecTheme) throws {
        let style = theme.style
        let publish = ButtonBox.named("Publish", style: style), remove = ButtonBox.named("Remove", style: style)
        let harness = try makeHarness(theme: theme, reduceMotion: true)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        try harness.press(KeyPress(.tab))
        let focused = TerminalBlend.resolve(harness.frame)
        #expect(Self.isColor(remove.corner(in: focused).foreground, style.colors.error),
                "focus border reaches its end colour on the key frame")
        #expect(Self.isColor(publish.corner(in: focused).foreground, style.colors.border))
        #expect(harness.nextWake == nil, "reduced motion schedules no further frame")
        try harness.send(MouseEvent(kind: .down(.primary), location: remove.center))
        let pressed = TerminalBlend.resolve(harness.frame)
        #expect(remove.interior(in: pressed).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) })
        #expect(Self.isColor(remove.corner(in: pressed).foreground, style.colors.error))
        #expect(harness.nextWake == nil)
    }

    // MARK: Helpers

    private static func isColor(_ resolved: BlendedColor, _ color: Color) -> Bool {
        resolved.distance(to: TerminalBlend.blend(color, over: .black, fallback: .black)) <= 1.0 / 255
    }

    private func makeHarness(theme: SpecTheme, reduceMotion: Bool = false) throws -> RunLoopTestHarness<AnyView> {
        try RunLoopTestHarness(size: CellSize(width: 36, height: 14)) {
            PressedSpecView(theme: theme, reduceMotion: reduceMotion).erased
        }
    }
}

/// Layout of the scene's three buttons: stacked at the origin, three rows tall, one blank row apart.
private struct ButtonBox {
    let label: String
    let top: Int
    let width: Int

    static func named(_ label: String, style: ChioStyle) -> ButtonBox {
        let index = ["Publish", "Remove", "Unavailable"].firstIndex(of: label) ?? 0
        return ButtonBox(label: label, top: index * 4, width: label.count + 2 * style.spacing.horizontalInset + 2)
    }

    var center: Point { Point(x: Double(width / 2), y: Double(top + 1)) }

    /// Padded label area: inside the one-cell border.
    func interior(in surface: RasterSurface) -> [ResolvedCell] { interior(in: TerminalBlend.resolve(surface)) }
    func interior(in cells: [[ResolvedCell]]) -> [ResolvedCell] { (1..<(width - 1)).map { cells[top + 1][$0] } }
    func corner(in cells: [[ResolvedCell]]) -> ResolvedCell { cells[top][0] }
    /// Every cell of the button, border included.
    func cells(in surface: RasterSurface) -> [ResolvedCell] {
        let cells = TerminalBlend.resolve(surface)
        return (top..<(top + 3)).flatMap { y in (0..<width).map { cells[y][$0] } }
    }
}

@MainActor
private struct PressedSpecView: View {
    let theme: SpecTheme
    let reduceMotion: Bool

    var erased: AnyView { AnyView(self) }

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
