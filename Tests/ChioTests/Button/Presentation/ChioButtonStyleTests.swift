import Chio
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

@MainActor
@Suite(.serialized)
struct ChioButtonStyleTests {
    // Supplementary comparison at the native input and presentation boundary.
    @Test("Chio and native buttons present the same number of pointer frames", arguments: [false, true])
    func pointerPresentationCounts(updatesState: Bool) throws {
        let native = try measurePointerPresentations(at: Point(x: 2, y: 0), updatesState: updatesState) {
            $0.buttonStyle(.plain)
        }
        let chio = try measurePointerPresentations(at: Point(x: 2, y: 1), updatesState: updatesState) {
            $0.buttonStyle(ChioButtonStyle(theme: .default))
        }
        #expect(native.press == 1)
        #expect(native.release > 0)
        // SwiftTUI may schedule a follow-up when the action requests no invalidation.
        if updatesState {
            #expect(native.release == 1)
        }
        #expect(chio.press == native.press)
        #expect(chio.release == native.release)
    }

    private func measurePointerPresentations<Content: View>(
        at location: Point,
        updatesState: Bool,
        style: @escaping (PointerPresentationButton) -> Content
    ) throws -> (press: Int, release: Int) {
        var activations = 0
        let harness = try RunLoopTestHarness(size: CellSize(width: 24, height: 6)) {
            style(PointerPresentationButton(updatesState: updatesState) { activations += 1 })
        }
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)

        let beforePress = harness.frameCount
        try harness.send(MouseEvent(kind: .down(.primary), location: location))
        let press = harness.frameCount - beforePress
        try StyleMotionDriver.runToRest(harness)

        let beforeRelease = harness.frameCount
        try harness.send(MouseEvent(kind: .up(.primary), location: location))
        #expect(activations == 1)
        let expectedLabel = updatesState ? "Release" : "Publish"
        #expect(harness.lines.contains { $0.contains(expectedLabel) })
        return (press: press, release: harness.frameCount - beforeRelease)
    }

    @Test("Native button focus changes the outline without painting a rectangle", arguments: [false, true], [false, true])
    func focusOutline(light: Bool, customSurface: Bool) async throws {
        let theme: ChioStyle = light ? .light : .default
        let backdrop = customSurface ? theme.colors.border : theme.colors.surface
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 18), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: ButtonTestApp(light: light, backdrop: backdrop), sceneID: "button-focus", surface: surface)
        let run = Task { try await session.start() }
        do {
            _ = try await recorder.wait(description: "initial native focus") { $0.buttonFocused("Publish") }
            session.send(.key(.tab))
            let moved = try await recorder.wait(description: "native focus moves to Remove") { $0.buttonFocused("Remove") }
            session.send(.key(.tab, modifiers: .shift))
            let initial = try await recorder.wait(after: moved.sequence, description: "Publish receives native focus and its outline") {
                $0.buttonFocused("Publish") && $0.buttonOutline("Publish", color: theme.colors.accent)
                    && $0.buttonOutline("Remove", color: theme.colors.border)
            }
            try expectAppearance(initial, label: "Publish", background: backdrop, border: theme.colors.accent)
            try expectAppearance(initial, label: "Remove", background: backdrop, border: theme.colors.border)
            let disabled = try #require(initial.semantics.accessibilityNodes.first { $0.label == "Unavailable" })
            #expect(!disabled.isEnabled)
            #expect(!initial.semantics.focusRegions.contains { $0.identity == disabled.identity })
            try expectAppearance(initial, label: "Unavailable", background: backdrop)

            session.send(.key(.tab))
            let removed = try await recorder.wait(after: initial.sequence, description: "Tab transfers focus to destructive action") {
                $0.buttonFocused("Remove") && $0.buttonOutline("Remove", color: theme.colors.error)
                    && $0.buttonOutline("Publish", color: theme.colors.border)
            }
            try expectAppearance(removed, label: "Publish", background: backdrop, border: theme.colors.border)
            try expectAppearance(removed, label: "Remove", background: backdrop, border: theme.colors.error)
            session.send(.key(.tab))
            let quiet = try await recorder.wait(after: removed.sequence, description: "Tab skips disabled action") {
                $0.buttonFocused("Quiet") && $0.buttonOutline("Remove", color: theme.colors.border)
            }
            try expectAppearance(quiet, label: "Remove", background: backdrop, border: theme.colors.border)
            try expectAppearance(quiet, label: "Quiet", background: backdrop, border: theme.colors.border)
            session.send(.key(.return))
            let activated = try await recorder.wait(after: quiet.sequence, description: "suppressed focus effect retains native activation") {
                $0.raster.lines.contains { $0.contains("Activated=1") }
            }
            #expect(activated.buttonFocused("Quiet"))
            // Supplementary integration check of the native pointer route.
            let remove = try #require(activated.semantics.accessibilityNodes.first { $0.label == "Remove" })
            let point = CellPoint(x: remove.rect.origin.x + 2, y: remove.rect.origin.y + 1)
            session.send(.mouse(MouseEvent(kind: .down(.primary), location: .cellFallback(point))))
            let held = try await recorder.wait(after: activated.sequence, description: "pointer press fills the destructive button") {
                $0.raster.cells[point.y][point.x].style?.backgroundColor == theme.colors.selectedSurface
            }
            #expect(held.raster.cells[point.y][point.x].style?.foregroundColor == theme.colors.foreground)
            session.send(.mouse(MouseEvent(kind: .up(.primary), location: .cellFallback(point))))
            let released = try await recorder.wait(after: held.sequence, description: "release activates the destructive button once") {
                $0.raster.lines.contains { $0.contains("Activated=2") }
            }
            #expect(released.raster.cells[point.y][point.x].style?.backgroundColor == backdrop)
            session.stop()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }

    private func expectAppearance(_ frame: SemanticHostFrame, label: String, background: Color, border: Color? = nil) throws {
        let node = try #require(frame.semantics.accessibilityNodes.first { $0.role == .button && $0.label == label })
        let rect = node.rect
        #expect(rect.size.height == 3)
        #expect(rect.size.width == label.count + 4)
        let cells = (rect.origin.y..<rect.maxY).flatMap { y in
            (rect.origin.x..<rect.maxX).map { x in frame.raster.cells[y][x] }
        }
        // Includes the label, padding, all four border sides, and corners.
        #expect(cells.allSatisfy { $0.style?.backgroundColor == background }, "\(label) must preserve the enclosing surface across all cells")
        let topLeft = frame.raster.cells[rect.origin.y][rect.origin.x]
        #expect(topLeft.character == "╭")
        if let border { #expect(topLeft.style?.foregroundColor == border) }
    }
}

@MainActor
private struct PointerPresentationButton {
    let updatesState: Bool
    let onActivate: () -> Void
    @State private var didActivate = false
}

extension PointerPresentationButton: View {
    var body: some View {
        Button(didActivate ? "Release" : "Publish") {
            onActivate()
            if updatesState {
                didActivate = true
            }
        }
    }
}

private struct ButtonTestApp {
    let light: Bool
    let backdrop: Color
    nonisolated init() { light = false; backdrop = ChioStyle.default.colors.surface }
    nonisolated init(light: Bool, backdrop: Color) { self.light = light; self.backdrop = backdrop }
}

extension ButtonTestApp: App {
    var body: some Scene {
        WindowGroup(id: "button-focus") { ButtonTestView(light: light, backdrop: backdrop) }.exitOnKeys([])
    }
}

@MainActor
private struct ButtonTestView {
    let light: Bool
    let backdrop: Color
    @State private var activations = 0
}

extension ButtonTestView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button("Publish") { activations += 1 }
            Button("Remove", role: .destructive) { activations += 1 }
            Button("Unavailable") { activations += 1 }.disabled(true)
            Button("Quiet") { activations += 1 }.focusEffectDisabled()
            Text("Activated=\(activations)")
        }
        .background(backdrop)
        .style(light ? .light : .default)
    }
}

private extension SemanticHostFrame {
    func buttonFocused(_ label: String) -> Bool {
        semantics.accessibilityNodes.contains { $0.identity == focusedIdentity && $0.label == label }
    }

    func buttonOutline(_ label: String, color: Color) -> Bool {
        guard let node = semantics.accessibilityNodes.first(where: { $0.role == .button && $0.label == label }) else { return false }
        return raster.cells[node.rect.origin.y][node.rect.origin.x].style?.foregroundColor == color
    }
}
