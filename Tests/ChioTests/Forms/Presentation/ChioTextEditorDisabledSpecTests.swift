import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

// Spec-derived tests for the disabled text editor treatment. Contracts: Docs/Decisions/Forms.md
// (disabled text keeps native paint, no extra opacity layer; the frame is Chio's), Docs/Decisions/Themes.md
// (disabled controls dim at 60%) and Docs/Decisions/Motion.md "Delivered style motion" (enabled changes
// ease over 165 ms; reduced motion applies end states on the key frame). Static states render through
// DefaultRenderer; the focused case runs through HostedSceneSession; enable-change motion runs on
// RunLoopTestHarness's virtual clock. Translucent colours resolve with TerminalBlend, as the terminal writer does.

/// Opaque colour arithmetic for this suite, on the shared `TerminalBlend` (OKLab mix by alpha).
private enum EditorColor {
    static func resolved(_ color: Color, over backdrop: Color) -> Color {
        let under = BlendedColor(red: backdrop.red, green: backdrop.green, blue: backdrop.blue)
        let mixed = TerminalBlend.blend(color, over: under, fallback: under)
        return Color(red: mixed.red, green: mixed.green, blue: mixed.blue)
    }

    /// The colour `color` would have at `opacity` over `backdrop`.
    static func mixed(_ color: Color, over backdrop: Color, opacity: Double) -> Color {
        var translucent = color
        translucent.alpha = opacity
        return resolved(translucent, over: backdrop)
    }

    static func isClose(_ lhs: Color, _ rhs: Color, tolerance: Double = 0.012) -> Bool {
        abs(lhs.red - rhs.red) <= tolerance && abs(lhs.green - rhs.green) <= tolerance
            && abs(lhs.blue - rhs.blue) <= tolerance
    }
}

private let backdrop = Color(hexRGB: 0x2E5E3A)
private let disabledOpacity = 0.6

/// A native-only reference: SwiftTUI's own editor content with the same inset and an explicit opaque
/// surface, no border, and no opacity of any kind. Native disabled paint mixes toward this surface.
private struct ReferenceEditorStyle: TextEditorStyle {
    let inset: Int
    let surface: Color

    @MainActor
    func makeBody(configuration: TextEditorStyleConfiguration) -> some View {
        configuration.editorContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, inset)
            .background(surface)
    }
}

@MainActor
struct ChioTextEditorDisabledSpecTests {
    // MARK: Check 3

    @Test("Check 3: an empty disabled editor draws its surface and border at 60% over the backdrop",
          arguments: SpecTheme.allCases)
    func disabledFrameIsDimmed(theme: SpecTheme) throws {
        let style = theme.style
        let enabled = try render(style, text: "", enabled: true)
        let disabled = try render(style, text: "", enabled: false)

        // Frame surface: interior cells are surface at 0.6 over the backdrop.
        #expect(Self.surfaceIsDimmed(disabled.surface.cells, disabled.interior, surface: style.colors.surface),
                "interior cells are the surface at 60% over the backdrop")
        #expect(!EditorColor.isClose(EditorColor.mixed(style.colors.surface, over: backdrop, opacity: disabledOpacity),
                                   style.colors.surface), "theme sanity: dimmed surface differs")
        #expect(Self.surfaceIsOpaque(enabled.surface.cells, enabled.interior, surface: style.colors.surface))
        #expect(Self.borderIsDimmed(disabled.surface.cells, disabled.border, border: style.colors.border),
                "border cells are the border colour at 60% over their background")
        #expect(disabled.border.allSatisfy { disabled.cell($0).character == enabled.cell($0).character },
                "border glyphs are unchanged")

        // Cells outside the frame (the backdrop padding) are untouched.
        #expect(disabled.cell(CellPoint(x: 0, y: 0)) == enabled.cell(CellPoint(x: 0, y: 0)))
    }

    @Test("Check 3: the disabled editor content keeps native disabled paint with no extra dimming",
          arguments: SpecTheme.allCases)
    func disabledContentIsNative(theme: SpecTheme) throws {
        let style = theme.style
        let text = "Local notes"
        let styled = try render(style, text: text, enabled: false)
        // Spec: the content keeps native disabled paint with no extra opacity layer, over whatever
        // surface the frame resolves to. Reference: a plain native disabled editor over an opaque
        // background equal to the styled editor's resolved surface at the glyph's cell.
        let glyphPoint = try #require(styled.border.isEmpty ? nil : styled.interior.first {
            styled.cell($0).character == "L"
        })
        let glyph = styled.cell(glyphPoint)
        let foreground = try #require(glyph.style?.foregroundColor)
        let resolvedSurface = EditorColor.resolved(glyph.style?.backgroundColor ?? backdrop, over: backdrop)
        let reference = DefaultRenderer().render(
            TextEditor(text: .constant(text))
                .textEditorStyle(ReferenceEditorStyle(inset: style.spacing.horizontalInset, surface: resolvedSurface))
                .disabled(true)
                .frame(width: 24, height: 5)
                .foregroundStyle(style.colors.foreground)
                .padding(1)
                .background(backdrop),
            proposal: ProposedSize(width: 26, height: 7)
        ).rasterSurface
        let referenceGlyph = try #require(reference.cells.flatMap { $0 }.first { $0.character == "L" })
        let expected = try #require(referenceGlyph.style?.foregroundColor)
        #expect(foreground.alpha == 1, "no translucency added to the glyph")
        #expect(expected.alpha == 1)
        #expect(EditorColor.isClose(foreground, expected, tolerance: 0.003),
                "glyph matches native disabled paint over the resolved surface: got \(foreground.red) \(foreground.green) \(foreground.blue), native \(expected.red) \(expected.green) \(expected.blue)")
        let enabled = try render(style, text: text, enabled: true)
        let enabledGlyph = try #require(enabled.surface.cells.flatMap { $0 }.first { $0.character == "L" })
        #expect(glyph.style?.foregroundColor != enabledGlyph.style?.foregroundColor,
                "native disabled paint still differs from enabled")
        #expect(styled.surface.lines.contains { $0.contains(text) })
    }

    // MARK: Check 4

    @Test("Check 4: an enabled, unfocused editor keeps today's opaque surface, border and text paint",
          arguments: SpecTheme.allCases)
    func enabledUnchanged(theme: SpecTheme) throws {
        let style = theme.style
        let rendered = try render(style, text: "Notes", enabled: true)
        #expect(Self.surfaceIsOpaque(rendered.surface.cells, rendered.interior, surface: style.colors.surface))
        #expect(Self.borderIsOpaque(rendered.surface.cells, rendered.border, color: style.colors.border))
        let glyph = try #require(rendered.surface.cells.flatMap { $0 }.first { $0.character == "N" })
        #expect(glyph.style?.foregroundColor == style.colors.foreground)
        #expect(glyph.style?.backgroundColor == style.colors.surface)
        #expect(rendered.surface.cells.flatMap { $0 }.allSatisfy {
            ($0.style?.foregroundColor?.alpha ?? 1) == 1 && ($0.style?.backgroundColor?.alpha ?? 1) == 1
        }, "no translucent paint on an enabled editor")
        // Explicit `.disabled(false)` is the same as the default.
        let explicit = DefaultRenderer().render(
            TextEditor(text: .constant("Notes")).textEditorStyle(ChioTextEditorStyle(theme: style))
                .disabled(false).frame(width: 24, height: 5).foregroundStyle(style.colors.foreground)
                .padding(1).background(backdrop),
            proposal: ProposedSize(width: 26, height: 7)
        ).rasterSurface
        #expect(explicit == rendered.surface)
    }

    @Test("Check 4: an enabled, focused editor keeps its accent border and opaque surface",
          arguments: SpecTheme.allCases)
    func enabledFocusedUnchanged(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme) { _, recorder in
            let frame = try await recorder.wait(description: "editor focused with settled accent border") { frame in
                guard Self.editorFocused(frame), let editor = Self.editorFrame(frame) else { return false }
                return Self.borderIsOpaque(frame.raster.cells, editor.border, color: style.colors.accent)
            }
            let editor = try #require(Self.editorFrame(frame))
            #expect(Self.surfaceIsOpaque(frame.raster.cells, editor.interior, surface: style.colors.surface))
            #expect(Self.borderIsOpaque(frame.raster.cells, editor.border, color: style.colors.accent))
        }
    }

    // MARK: Enabled-state motion (Motion.md "Delivered style motion")

    @Test("The enabled-state change eases the frame through intermediate paint and ends at 60% at 165 ms",
          arguments: SpecTheme.allCases)
    func enableChangeEases(theme: SpecTheme) throws {
        let style = theme.style
        let harness = try makeHarness(theme: theme, reduceMotion: false)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        let editor = EditorGeometry.inHarness
        let rest = harness.frame.cells
        #expect(Self.surfaceIsOpaque(rest, editor.interior, surface: style.colors.surface), "control: enabled and at rest")
        #expect(Self.borderIsOpaque(rest, editor.border, color: style.colors.border))

        try harness.press(KeyPress(.return))
        let start = harness.now
        var frames: [(offset: Duration, cells: [[RasterCell]])] = [(.zero, harness.frame.cells)]
        for _ in 0..<StyleMotionDriver.stepBound {
            guard try harness.advanceToNextWake() else { break }
            frames.append((start.duration(to: harness.now), harness.frame.cells))
        }
        let last = try #require(frames.last)
        #expect(harness.nextWake == nil, "the scene came to rest")
        #expect(frames.count > 1, "the change was scheduled over further frames, not snapped")
        #expect(last.offset == StyleMotionRules.duration || last.offset == StyleMotionRules.duration + StyleMotionRules.cadence,
                "the last frame is at \(last.offset), not 165 ms (or one settled frame after)")
        #expect(Self.surfaceIsDimmed(last.cells, editor.interior, surface: style.colors.surface), "end state: surface at 60%")
        #expect(Self.borderIsDimmed(last.cells, editor.border, border: style.colors.border), "end state: border at 60%")
        if let atDuration = frames.last(where: { $0.offset == StyleMotionRules.duration }) {
            #expect(Self.surfaceIsDimmed(atDuration.cells, editor.interior, surface: style.colors.surface),
                    "surface is final at 165 ms")
            #expect(Self.borderIsDimmed(atDuration.cells, editor.border, border: style.colors.border),
                    "border is final at 165 ms")
        } else {
            Issue.record("no frame was presented at 165 ms")
        }
        #expect(!Self.surfaceIsDimmed(frames[0].cells, editor.interior, surface: style.colors.surface),
                "the key frame is not yet the end state")

        let surfaceStart = Self.blended(style.colors.surface)
        let surfaceEnd = Self.blended(EditorColor.mixed(style.colors.surface, over: backdrop, opacity: disabledOpacity))
        let surfacePoint = editor.interior[0]
        #expect(frames.contains { Self.resolvedBackground($0.cells, surfacePoint).isStrictlyBetween(surfaceStart, surfaceEnd) },
                "some frame paints the surface strictly between enabled and dimmed")
        let borderPoint = editor.border[0]
        let borderStart = Self.blended(style.colors.border)
        let borderEnd = Self.blended(EditorColor.mixed(style.colors.border, over: backdrop, opacity: disabledOpacity))
        #expect(frames.contains { Self.resolvedForeground($0.cells, borderPoint).isStrictlyBetween(borderStart, borderEnd) },
                "some frame paints the border strictly between enabled and dimmed")
    }

    @Test("Under reduced motion the disabled frame is complete on the key frame and nothing follows",
          arguments: SpecTheme.allCases)
    func reducedMotionDisabledOnKeyFrame(theme: SpecTheme) throws {
        let style = theme.style
        let harness = try makeHarness(theme: theme, reduceMotion: true)
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)
        let editor = EditorGeometry.inHarness
        #expect(Self.surfaceIsOpaque(harness.frame.cells, editor.interior, surface: style.colors.surface), "control: enabled")
        // Ctrl-D reaches a key handler on the scene root that writes tracked state; it is not a Button
        // activation (which legitimately presents a pressed frame and then an action frame), so the key
        // frame is the one presentation the key causes.
        let frameCount = harness.frameCount
        try harness.press(KeyPress(.character("d"), modifiers: .ctrl))
        #expect(harness.frameCount - frameCount == 1, "the key produced exactly one presentation")
        let cells = harness.frame.cells
        #expect(Self.surfaceIsDimmed(cells, editor.interior, surface: style.colors.surface),
                "interior at its dimmed end state on the key frame")
        #expect(Self.borderIsDimmed(cells, editor.border, border: style.colors.border),
                "border at its dimmed end state on the key frame")
        #expect(harness.nextWake == nil, "reduced motion schedules no further frame")
    }

    private func makeHarness(theme: SpecTheme, reduceMotion: Bool) throws -> RunLoopTestHarness<EditorEnableSpecView> {
        try RunLoopTestHarness(size: CellSize(width: 36, height: 12)) {
            EditorEnableSpecView(theme: theme, reduceMotion: reduceMotion)
        }
    }

    private static func blended(_ color: Color) -> BlendedColor {
        BlendedColor(red: color.red, green: color.green, blue: color.blue)
    }

    private static func resolvedBackground(_ cells: [[RasterCell]], _ point: CellPoint) -> BlendedColor {
        blended(EditorColor.resolved(cells[point.y][point.x].style?.backgroundColor ?? backdrop, over: backdrop))
    }

    private static func resolvedForeground(_ cells: [[RasterCell]], _ point: CellPoint) -> BlendedColor {
        let background = EditorColor.resolved(cells[point.y][point.x].style?.backgroundColor ?? backdrop, over: backdrop)
        guard let foreground = cells[point.y][point.x].style?.foregroundColor else { return blended(background) }
        return blended(EditorColor.resolved(foreground, over: background))
    }

    // MARK: Rendering helpers

    private static func surfaceIsDimmed(_ cells: [[RasterCell]], _ points: [CellPoint], surface: Color) -> Bool {
        let expected = EditorColor.mixed(surface, over: backdrop, opacity: disabledOpacity)
        return points.allSatisfy {
            EditorColor.isClose(EditorColor.resolved(cells[$0.y][$0.x].style?.backgroundColor ?? backdrop, over: backdrop), expected)
        }
    }

    private static func borderIsDimmed(_ cells: [[RasterCell]], _ points: [CellPoint], border: Color) -> Bool {
        points.allSatisfy { point in
            let cell = cells[point.y][point.x]
            let background = EditorColor.resolved(cell.style?.backgroundColor ?? backdrop, over: backdrop)
            guard let foreground = cell.style?.foregroundColor else { return false }
            let expected = EditorColor.mixed(border, over: background, opacity: disabledOpacity)
            return EditorColor.isClose(EditorColor.resolved(foreground, over: background), expected)
        }
    }

    private static func surfaceIsOpaque(_ cells: [[RasterCell]], _ points: [CellPoint], surface: Color) -> Bool {
        points.allSatisfy { cells[$0.y][$0.x].style?.backgroundColor == surface }
    }

    private static func borderIsOpaque(_ cells: [[RasterCell]], _ points: [CellPoint], color: Color) -> Bool {
        points.allSatisfy { cells[$0.y][$0.x].style?.foregroundColor == color }
    }

    private func render(_ style: ChioStyle, text: String, enabled: Bool) throws -> RenderedEditor {
        let rendered = DefaultRenderer().render(
            TextEditor(text: .constant(text))
                .textEditorStyle(ChioTextEditorStyle(theme: style))
                .disabled(!enabled)
                .frame(width: 24, height: 5)
                .foregroundStyle(style.colors.foreground)
                .padding(1)
                .background(backdrop),
            proposal: ProposedSize(width: 26, height: 7)
        )
        let node = try #require(rendered.semanticSnapshot.accessibilityNodes.first { $0.role == .textEditor })
        return RenderedEditor(surface: rendered.rasterSurface, rect: node.rect)
    }

    private static func editorFrame(_ frame: SemanticHostFrame) -> EditorGeometry? {
        guard let node = frame.semantics.accessibilityNodes.first(where: { $0.role == .textEditor }) else { return nil }
        return EditorGeometry(rect: node.rect)
    }

    private static func editorFocused(_ frame: SemanticHostFrame) -> Bool {
        frame.semantics.accessibilityNodes.contains { $0.identity == frame.focusedIdentity && $0.role == .textEditor }
    }

    private func withSession(
        theme: SpecTheme,
        _ body: (HostedSceneSession, HostedFrameRecorder) async throws -> Void
    ) async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 12), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: EditorSpecApp(theme: theme),
                                             sceneID: "editor-disabled-spec", surface: surface)
        let run = Task { try await session.start() }
        do {
            try await body(session, recorder)
            session.stop()
            _ = try await run.value
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }
}

private struct EditorGeometry {
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int

    init(rect: CellRect) { self.init(minX: rect.origin.x, minY: rect.origin.y, maxX: rect.maxX, maxY: rect.maxY) }
    init(minX: Int, minY: Int, maxX: Int, maxY: Int) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
    }

    /// Where the 24x5 editor sits in `EditorEnableSpecView`: one cell of padding, below the 3-row button.
    static let inHarness = EditorGeometry(minX: 1, minY: 4, maxX: 25, maxY: 9)

    var interior: [CellPoint] {
        ((minY + 1)..<(maxY - 1)).flatMap { y in ((minX + 1)..<(maxX - 1)).map { CellPoint(x: $0, y: y) } }
    }
    var border: [CellPoint] {
        (minY..<maxY).flatMap { y in (minX..<maxX).map { CellPoint(x: $0, y: y) } }
            .filter { $0.y == minY || $0.y == maxY - 1 || $0.x == minX || $0.x == maxX - 1 }
    }
}

private struct RenderedEditor {
    let surface: RasterSurface
    let rect: CellRect
    var interior: [CellPoint] { EditorGeometry(rect: rect).interior }
    var border: [CellPoint] { EditorGeometry(rect: rect).border }
    func cell(_ point: CellPoint) -> RasterCell { surface.cells[point.y][point.x] }
}

private struct EditorSpecApp {
    let theme: SpecTheme
    nonisolated init() { theme = .standard }
    nonisolated init(theme: SpecTheme) { self.theme = theme }
}

extension EditorSpecApp: App {
    var body: some Scene {
        WindowGroup(id: "editor-disabled-spec") { EditorFocusSpecView(theme: theme) }.exitOnKeys([])
    }
}

@MainActor
private struct EditorFocusSpecView: View {
    let theme: SpecTheme
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .textEditorStyle(ChioTextEditorStyle(theme: theme.style))
            .frame(width: 24, height: 5)
            .foregroundStyle(theme.style.colors.foreground)
            .padding(1)
            .background(backdrop)
    }
}

/// A Disable button above the editor; Return on the focused button, or Ctrl-D on the root, disables the editor.
@MainActor
private struct EditorEnableSpecView: View {
    let theme: SpecTheme
    let reduceMotion: Bool
    @State private var enabled = true
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("Disable") { enabled = false }.buttonStyle(ChioButtonStyle(theme: theme.style))
            TextEditor(text: $text)
                .textEditorStyle(ChioTextEditorStyle(theme: theme.style))
                .disabled(!enabled)
                .frame(width: 24, height: 5)
                .foregroundStyle(theme.style.colors.foreground)
        }
        .padding(1)
        .environment(\.accessibilityReduceMotion, reduceMotion)
        .background(backdrop)
        .onKeyPress { press in
            switch press {
            case KeyPress(.character("d"), modifiers: .ctrl): enabled = false; return .handled
            default: return .ignored
            }
        }
    }
}
