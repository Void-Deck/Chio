import Chio
import Foundation
import SwiftTUIRuntime
import Testing

// Spec-derived tests for PRESSED-DISABLED-SPEC.md, observable checks 3, 4 and 5 (editor).
// Static states render through DefaultRenderer on public views; the focused and reduced-motion
// cases run through HostedSceneSession. Translucent colours resolve with SpecColor (OKLab mix).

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
        #expect(!SpecColor.isClose(SpecColor.mixed(style.colors.surface, over: backdrop, opacity: disabledOpacity),
                                   style.colors.surface), "theme sanity: dimmed surface differs")
        #expect(Self.surfaceIsOpaque(enabled.surface.cells, enabled.interior, surface: style.colors.surface))
        #expect(Self.borderIsDimmed(disabled.surface.cells, disabled.border, border: style.colors.border),
                "border cells are the border colour at 60% over their background")
        #expect(disabled.border.allSatisfy { disabled.cell($0).character == enabled.cell($0).character },
                "border glyphs are unchanged")

        // Cells outside the frame (the backdrop padding) are untouched.
        #expect(disabled.cell(Point2(x: 0, y: 0)) == enabled.cell(Point2(x: 0, y: 0)))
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
        let resolvedSurface = SpecColor.resolved(glyph.style?.backgroundColor ?? backdrop, over: backdrop)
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
        #expect(SpecColor.isClose(foreground, expected, tolerance: 0.003),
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
        try await withSession(theme: theme, reduceMotion: false, toggle: false) { _, recorder in
            let frame = try await recorder.wait(description: "editor focused with settled accent border") { frame in
                guard Self.editorFocused(frame), let editor = Self.editorFrame(frame) else { return false }
                return Self.borderIsOpaque(frame.raster.cells, editor.border, color: style.colors.accent)
            }
            let editor = try #require(Self.editorFrame(frame))
            #expect(Self.surfaceIsOpaque(frame.raster.cells, editor.interior, surface: style.colors.surface))
            #expect(Self.borderIsOpaque(frame.raster.cells, editor.border, color: style.colors.accent))
        }
    }

    // MARK: Check 5

    @Test("Check 5: under reduced motion the disabled frame is complete on the key frame",
          arguments: SpecTheme.allCases)
    func reducedMotionDisabledOnKeyFrame(theme: SpecTheme) async throws {
        let style = theme.style
        try await withSession(theme: theme, reduceMotion: true, toggle: true) { session, recorder in
            let initial = try await recorder.wait(description: "toggle focused, editor enabled and settled") { frame in
                guard frame.semantics.accessibilityNodes.contains(where: { $0.identity == frame.focusedIdentity && $0.role == .button }),
                      let editor = Self.editorFrame(frame) else { return false }
                return Self.borderIsOpaque(frame.raster.cells, editor.border, color: style.colors.border)
            }
            let before = try #require(Self.editorFrame(initial))
            #expect(Self.surfaceIsOpaque(initial.raster.cells, before.interior, surface: style.colors.surface))
            session.send(.key(.return))
            let disabled = try await recorder.wait(after: initial.sequence, description: "first frame after toggle") { _ in true }
            let editor = try #require(Self.editorFrame(disabled))
            let expectedSurface = SpecColor.mixed(style.colors.surface, over: backdrop, opacity: disabledOpacity)
            let cells = disabled.raster.cells
            #expect(Self.surfaceIsDimmed(cells, editor.interior, surface: style.colors.surface),
                    "interior already at its dimmed end state on the key frame")
            #expect(Self.borderIsDimmed(cells, editor.border, border: style.colors.border),
                    "border already at its dimmed end state on the key frame")
        }
    }

    // MARK: Rendering helpers

    private static func surfaceIsDimmed(_ cells: [[RasterCell]], _ points: [Point2], surface: Color) -> Bool {
        let expected = SpecColor.mixed(surface, over: backdrop, opacity: disabledOpacity)
        return points.allSatisfy {
            SpecColor.isClose(SpecColor.resolved(cells[$0.y][$0.x].style?.backgroundColor ?? backdrop, over: backdrop), expected)
        }
    }

    private static func borderIsDimmed(_ cells: [[RasterCell]], _ points: [Point2], border: Color) -> Bool {
        points.allSatisfy { point in
            let cell = cells[point.y][point.x]
            let background = SpecColor.resolved(cell.style?.backgroundColor ?? backdrop, over: backdrop)
            guard let foreground = cell.style?.foregroundColor else { return false }
            let expected = SpecColor.mixed(border, over: background, opacity: disabledOpacity)
            return SpecColor.isClose(SpecColor.resolved(foreground, over: background), expected)
        }
    }

    private static func surfaceIsOpaque(_ cells: [[RasterCell]], _ points: [Point2], surface: Color) -> Bool {
        points.allSatisfy { cells[$0.y][$0.x].style?.backgroundColor == surface }
    }

    private static func borderIsOpaque(_ cells: [[RasterCell]], _ points: [Point2], color: Color) -> Bool {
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
        theme: SpecTheme, reduceMotion: Bool, toggle: Bool,
        _ body: (HostedSceneSession, HostedFrameRecorder) async throws -> Void
    ) async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 12), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: EditorSpecApp(theme: theme, reduceMotion: reduceMotion, toggle: toggle),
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

private struct Point2: Hashable, CustomStringConvertible {
    let x: Int
    let y: Int
    var description: String { "(\(x),\(y))" }
}

private struct EditorGeometry {
    let rect: CellRect
    var interior: [Point2] {
        ((rect.origin.y + 1)..<(rect.maxY - 1)).flatMap { y in ((rect.origin.x + 1)..<(rect.maxX - 1)).map { Point2(x: $0, y: y) } }
    }
    var border: [Point2] {
        (rect.origin.y..<rect.maxY).flatMap { y in (rect.origin.x..<rect.maxX).map { Point2(x: $0, y: y) } }
            .filter { $0.y == rect.origin.y || $0.y == rect.maxY - 1 || $0.x == rect.origin.x || $0.x == rect.maxX - 1 }
    }
}

private struct RenderedEditor {
    let surface: RasterSurface
    let rect: CellRect
    var interior: [Point2] { EditorGeometry(rect: rect).interior }
    var border: [Point2] { EditorGeometry(rect: rect).border }
    func cell(_ point: Point2) -> RasterCell { surface.cells[point.y][point.x] }
}

private struct EditorSpecApp {
    let theme: SpecTheme
    let reduceMotion: Bool
    let toggle: Bool
    nonisolated init() { theme = .standard; reduceMotion = false; toggle = false }
    nonisolated init(theme: SpecTheme, reduceMotion: Bool, toggle: Bool) {
        self.theme = theme; self.reduceMotion = reduceMotion; self.toggle = toggle
    }
}

extension EditorSpecApp: App {
    var body: some Scene {
        WindowGroup(id: "editor-disabled-spec") {
            EditorSpecView(theme: theme, reduceMotion: reduceMotion, toggle: toggle)
        }.exitOnKeys([])
    }
}

@MainActor
private struct EditorSpecView: View {
    let theme: SpecTheme
    let reduceMotion: Bool
    let toggle: Bool
    @State private var enabled = true
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if toggle { Button("Disable") { enabled = false }.buttonStyle(ChioButtonStyle(theme: theme.style)) }
            TextEditor(text: $text)
                .textEditorStyle(ChioTextEditorStyle(theme: theme.style))
                .disabled(!enabled)
                .frame(width: 24, height: 5)
                .foregroundStyle(theme.style.colors.foreground)
        }
        .padding(1)
        .environment(\.accessibilityReduceMotion, reduceMotion)
        .background(backdrop)
    }
}
