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

        try Self.sendOneFrame(harness, MouseEvent(kind: .down(.primary), location: box.center))
        // The pressed fill is instant: it must be on the very first frame after the press,
        // including when the press also moves focus onto the button (Remove).
        let firstFrame = TerminalBlend.resolve(harness.frame)
        let first = box.interior(in: firstFrame)
        #expect(!first.isEmpty)
        #expect(first.allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) },
                "\(label): fill missing on the first frame after the press")
        #expect(box.ring(in: firstFrame).allSatisfy { Self.isColor($0.background, style.colors.surface) },
                "\(label): the fill stays inside the border; border cells keep the enclosing background")

        // Settled: the fill is held and the border is the tone.
        try StyleMotionDriver.runToRest(harness)
        let settled = TerminalBlend.resolve(harness.frame)
        #expect(box.interior(in: settled).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) })
        #expect(box.ring(in: settled).allSatisfy { Self.isColor($0.background, style.colors.surface) })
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

        try Self.sendOneFrame(harness, MouseEvent(kind: .up(.primary), location: box.center))
        #expect(harness.lines.contains { $0.contains("Activations=1 Disabled=0") }, "\(label): the release activated the button")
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
        #expect(disabled.cells(in: harness.frame) == before, "disabled and pressed: unchanged on whatever frame the press produced")
        // The press may produce no frame, so force an independent redraw while the pointer is still
        // down: that presentation is fresh and follows the disabled press.
        let beforeRedraw = harness.frameCount
        try harness.render()
        #expect(harness.frameCount > beforeRedraw, "a fresh presentation while the pointer is still down")
        #expect(disabled.cells(in: harness.frame) == before, "disabled and pressed paints identically while held")
        try StyleMotionDriver.runToRest(harness)
        #expect(disabled.cells(in: harness.frame) == before, "and once settled")
        #expect(!disabled.cells(in: harness.frame).contains { Self.isColor($0.background, style.colors.selectedSurface) })
        try harness.send(MouseEvent(kind: .up(.primary), location: disabled.center))
        #expect(harness.lines.contains { $0.contains("Activations=0 Disabled=0") }, "the disabled button did not activate, and its own action never ran")

        // Positive control: the same route presses an enabled button in this scene, and a fresh
        // frame after that input shows its fill while the disabled button is still unchanged.
        let frameCount = harness.frameCount
        try harness.send(MouseEvent(kind: .down(.primary), location: control.center))
        #expect(harness.frameCount > frameCount, "the control press produced a post-input frame")
        #expect(control.interior(in: harness.frame).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) },
                "control: the enabled button fills on its first frame")
        #expect(disabled.cells(in: harness.frame) == before, "disabled button unchanged next to the pressed control")
        // Today's 60% dimming stays: the muted label and the neutral border are each their 60% blend
        // over the enclosing surface, not the full-opacity colours.
        let resolved = TerminalBlend.resolve(harness.frame)
        let surface = TerminalBlend.blend(style.colors.surface, over: .black, fallback: .black)
        let labelBlend = Self.dimmed(style.colors.mutedText, over: surface)
        let borderBlend = Self.dimmed(style.colors.border, over: surface)
        let glyph = disabled.interior(in: resolved).first { $0.character == "U" }
        #expect(glyph.map { $0.foreground.distance(to: labelBlend) <= 2.0 / 255 } == true, "label is mutedText at 60%")
        #expect(disabled.corner(in: resolved).foreground.distance(to: borderBlend) <= 2.0 / 255, "border is neutral at 60%")
        let fullLabel = TerminalBlend.blend(style.colors.mutedText, over: .black, fallback: .black)
        #expect(labelBlend.distance(to: fullLabel) > 2.0 / 255, "theme sanity: 60% differs from full opacity")
    }

    @Test("Under reduced motion the focus change and the pressed fill land on their key frame",
          arguments: SpecTheme.allCases)
    func reducedMotionEndStates(theme: SpecTheme) throws {
        let style = theme.style
        let publish = ButtonBox.named("Publish", style: style), remove = ButtonBox.named("Remove", style: style)
        let harness = try makeHarness(theme: theme, reduceMotion: true)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        try Self.oneFrame(harness) { try harness.press(KeyPress(.tab)) }
        let focused = TerminalBlend.resolve(harness.frame)
        #expect(Self.isColor(remove.corner(in: focused).foreground, style.colors.error),
                "focus border reaches its end colour on the key frame")
        #expect(Self.isColor(publish.corner(in: focused).foreground, style.colors.border))
        #expect(harness.nextWake == nil, "reduced motion schedules no further frame")
        try Self.oneFrame(harness) { try harness.send(MouseEvent(kind: .down(.primary), location: remove.center)) }
        let pressed = TerminalBlend.resolve(harness.frame)
        #expect(remove.interior(in: pressed).allSatisfy { Self.isColor($0.background, style.colors.selectedSurface) })
        #expect(Self.isColor(remove.corner(in: pressed).foreground, style.colors.error))
        #expect(harness.nextWake == nil)
    }

    // MARK: Helpers

    private static func isColor(_ resolved: BlendedColor, _ color: Color) -> Bool {
        resolved.distance(to: TerminalBlend.blend(color, over: .black, fallback: .black)) <= 1.0 / 255
    }

    private static func dimmed(_ color: Color, over backdrop: BlendedColor) -> BlendedColor {
        var translucent = color
        translucent.alpha = 0.6
        return TerminalBlend.blend(translucent, over: backdrop, fallback: backdrop)
    }

    /// Runs `input` and proves the frame read afterwards is the one presentation it caused.
    private static func oneFrame(_ harness: RunLoopTestHarness<AnyView>, _ input: () throws -> Void) throws {
        let before = harness.frameCount
        try input()
        #expect(harness.frameCount - before == 1, "the input produced exactly one presentation")
    }

    /// Sends `event` and proves the frame read afterwards is the one presentation it caused: the harness
    /// drains every frame due at that instant and exposes only the last, so the count must rise by one.
    private static func sendOneFrame(_ harness: RunLoopTestHarness<AnyView>, _ event: MouseEvent) throws {
        let before = harness.frameCount
        try harness.send(event)
        #expect(harness.frameCount - before == 1, "the input produced exactly one presentation")
    }

    private func makeHarness(theme: SpecTheme, reduceMotion: Bool = false) throws -> RunLoopTestHarness<AnyView> {
        try RunLoopTestHarness(size: CellSize(width: 36, height: 14)) {
            PressedSpecView(theme: theme, reduceMotion: reduceMotion).erased
        }
    }
}

/// Layout of the scene's three buttons: stacked at the origin, three rows tall, one blank row apart.
private struct ButtonBox {
    let top: Int
    let width: Int

    static func named(_ label: String, style: ChioStyle) -> ButtonBox {
        let index = ["Publish", "Remove", "Unavailable"].firstIndex(of: label) ?? 0
        return ButtonBox(top: index * 4, width: label.count + 2 * style.spacing.horizontalInset + 2)
    }

    var center: Point { Point(x: Double(width / 2), y: Double(top + 1)) }

    /// Padded label area: inside the one-cell border.
    func interior(in surface: RasterSurface) -> [ResolvedCell] { interior(in: TerminalBlend.resolve(surface)) }
    func interior(in cells: [[ResolvedCell]]) -> [ResolvedCell] { (1..<(width - 1)).map { cells[top + 1][$0] } }
    func corner(in cells: [[ResolvedCell]]) -> ResolvedCell { cells[top][0] }
    /// The outset border cells: the outer ring of the button's rectangle.
    func ring(in cells: [[ResolvedCell]]) -> [ResolvedCell] {
        var ring: [ResolvedCell] = []
        for y in top..<(top + 3) {
            for x in 0..<width where y == top || y == top + 2 || x == 0 || x == width - 1 {
                ring.append(cells[y][x])
            }
        }
        return ring
    }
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
    // Enabled actions write tracked state: SwiftTUI schedules an extra post-action presentation after an
    // action that writes none, which would make "the first frame after the release" ambiguous.
    @State private var activations = 0
    // The disabled button's action has its own observable effect: it must stay at 0.
    @State private var disabledActivations = 0

    var erased: AnyView { AnyView(self) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Publish") { activations += 1 }
            Button("Remove", role: .destructive) { activations += 1 }
            Button("Unavailable") { disabledActivations += 1 }.disabled(true)
            Text("Activations=\(activations) Disabled=\(disabledActivations)")
        }
        .buttonStyle(ChioButtonStyle(theme: theme.style))
        .environment(\.accessibilityReduceMotion, reduceMotion)
        .background(theme.style.colors.surface)
    }
}
