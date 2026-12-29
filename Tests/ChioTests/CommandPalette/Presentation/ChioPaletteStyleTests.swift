import Chio
import SwiftTUIRuntime
import Testing

@MainActor
struct ChioPaletteStyleTests {
    // Supplementary raster check of the native dropdown at its fixed viewport cap.
    @Test(arguments: [25, 26, 40, 60])
    func tallDropdown(height: Int) {
        let commands = Text("Workspace")
            .panel(id: "tall-palette")
            .paletteCommand(name: "Alpha", description: "Details of Alpha") {}
            .paletteCommand(name: "Ant") {}
            .paletteCommand(name: "Ape") {}
            .paletteCommand(name: "Ark") {}
            .paletteCommand(name: "Bee") {}
            .paletteCommand(name: "Crow") {}
            .paletteCommand(name: "Dog") {}
            .paletteCommand(name: "Elm") {}
            .paletteCommand(name: "Fox") {}
            .paletteSheet("Commands", isPresented: .constant(true))
            .environment(\.terminalSize, CellSize(width: 48, height: height))
        let proposal = ProposedSize(width: 48, height: height)
        let full = DefaultRenderer().render(commands.paletteStyle(ChioPaletteStyle(theme: .default)), proposal: proposal)
        let fullText = full.rasterSurface.lines.joined(separator: "\n")
        for name in ["Alpha", "Ant", "Ape", "Ark", "Bee", "Crow", "Dog", "Elm", "Fox"] {
            #expect(fullText.contains(name))
        }
        #expect(!fullText.contains("Details of Alpha"))
        #expect(fullText.contains("esc close"))

        let filtered = DefaultRenderer().render(
            commands.paletteStyle(ChioPaletteStyle(theme: .default, initialQuery: "a")), proposal: proposal
        )
        let filteredText = filtered.rasterSurface.lines.joined(separator: "\n")
        #expect(filteredText.contains("Details of Alpha") == (height >= 26))
        #expect(filteredText.contains("Ark"))
        #expect(!filteredText.contains("Fox"))
        #expect(filteredText.contains("esc close"))
    }

    // Supplementary coverage for the review probe's fading command rows.
    @Test("Filtering and scrolling replace palette rows on the key frame at full text opacity",
          arguments: [false, true])
    func rowReplacement(scrolls: Bool) throws {
        let scene: @MainActor @Sendable (Bool) -> AnyView = { reduced in
            PaletteStyleTestView(theme: .default).motionSpecRoot(reduceMotion: reduced)
        }
        let scenario = StyleMotionScenario(
            scrolls ? "Down past the command window" : "Filter to Zeta",
            size: CellSize(width: 36, height: 14),
            setupKeys: scrolls ? [KeyPress(.arrowDown), KeyPress(.arrowDown)] : [],
            key: scrolls ? KeyPress(.arrowDown) : KeyPress(.character("z")),
            scene: scene, endScene: scene
        )
        let animated = try StyleMotionDriver.record(scenario, reduceMotion: false)
        let reference = try StyleMotionDriver.record(scenario, reduceMotion: true).keyFrame
        let expectedRows = scrolls ? ["Beta", "Gamma", "› Delta"] : ["› Zeta"]
        let visibleRows = reference.lines.map { $0.trimmingCharacters(in: .whitespaces) }
        let rowIndices = visibleRows.indices.filter { expectedRows.contains(visibleRows[$0]) }
        #expect(rowIndices.map { visibleRows[$0] } == expectedRows)
        #expect(!visibleRows.contains(scrolls ? "Alpha" : "Beta"))
        #expect(animated.cameToRest)
        for frame in animated.frames {
            #expect(frame.lines == reference.lines, "Command glyphs at \(frame.offset)")
            for row in rowIndices {
                let textCells = frame.cells[row].filter { $0.character != " " }
                let referenceText = reference.cells[row].filter { $0.character != " " }
                #expect(textCells.map(\.foreground) == referenceText.map(\.foreground), "Command ink at \(frame.offset)")
            }
        }
    }

    @Test("Long command lists keep keyboard selection visible and activate from a batch")
    func selectionWindow() async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 18), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: PaletteStyleTestApp(), sceneID: "palette-style", surface: surface)
        let run = Task { try await session.start() }
        defer { session.stop() }
        do {
            let first = try await recorder.wait(description: "initial Alpha selection") { frame in
                frame.raster.lines.contains { $0.contains("› Alpha") }
                    && frame.semantics.accessibilityNodes.contains {
                        $0.identity == frame.focusedIdentity && $0.role == .textField
                    }
            }
            #expect(!first.raster.lines.contains { $0.contains("Mu") })
            for _ in 0..<11 { session.send(.key(.arrowDown)) }
            let last = try await recorder.wait(after: first.sequence, description: "last command is visible") {
                $0.raster.lines.contains { $0.contains("› Mu") }
            }
            #expect(!last.raster.lines.contains { $0.contains("Alpha") })
            #expect(last.raster.lines.contains { $0.contains("esc close") })
            session.sendInput(Array("Alpha\r\r".utf8))
            let selected = try await recorder.wait(after: last.sequence, description: "typed query and Return activate once") {
                $0.raster.lines.contains { $0.contains("Chosen Alpha: 1") }
            }
            #expect(!selected.semantics.accessibilityNodes.contains { $0.role == .textField })
            session.stop()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }

    @Test("A late command remains selected through short-height resizing without activating")
    func shortHeightSelection() async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 18), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: PaletteStyleTestApp(), sceneID: "palette-style", surface: surface)
        let run = Task { try await session.start() }
        defer { session.stop() }
        do {
            let initial = try await recorder.wait(description: "initial palette editor and selection") { frame in
                frame.raster.lines.contains { $0.contains("› Alpha") }
                    && frame.semantics.accessibilityNodes.contains {
                        $0.identity == frame.focusedIdentity && $0.role == .textField
                    }
            }
            for _ in 0..<11 { session.send(.key(.arrowDown)) }
            var previous = try await recorder.wait(after: initial.sequence, description: "Mu selected without activation") {
                $0.raster.lines.contains { $0.contains("› Mu") }
            }
            #expect(previous.focusedIdentity == initial.focusedIdentity)
            for height in [12, 18] {
                surface.updateSurfaceSize(CellSize(width: 36, height: height))
                session.requestSurfaceRefresh()
                previous = try await recorder.wait(after: previous.sequence, description: "selected Mu revealed at height \(height)") {
                    $0.raster.size == CellSize(width: 36, height: height)
                        && $0.raster.lines.contains { $0.contains("› Mu") }
                        && $0.raster.lines.contains { $0.contains("esc close") }
                }
                #expect(previous.focusedIdentity == initial.focusedIdentity)
                #expect(previous.semantics.accessibilityNodes.contains {
                    $0.identity == previous.focusedIdentity && $0.role == .textField
                })
            }
            // Running a command dismisses the palette; navigation and resize above keep it open.
            session.sendInput(Array("\r\r".utf8))
            let activated = try await recorder.wait(after: previous.sequence, description: "Return activates selected Mu once") {
                $0.raster.lines.contains { $0.contains("Chosen Mu: 1") }
            }
            #expect(activated.raster.lines.contains { $0.contains("Chosen Alpha: 0") })
            #expect(!activated.semantics.accessibilityNodes.contains { $0.role == .textField })
            session.stop()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }

    @Test("Native palettes inherit customized Chio tokens through the theme modifier",
          arguments: [false, true])
    func themedPalette(light: Bool) async throws {
        var theme = light ? ChioStyle.light : .default
        theme = theme.replacing(colors: theme.colors.replacing(
            accent: Color(hexRGB: 0xA65432),
            heading: Color(hexRGB: 0x123456),
            selectedSurface: Color(hexRGB: 0x654321)
        ))
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 36, height: 18), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: PaletteStyleTestApp(theme: theme), sceneID: "palette-style", surface: surface)
        let run = Task { try await session.start() }
        defer { session.stop() }
        do {
            let frame = try await recorder.wait(description: "custom palette and native filter focus") { frame in
                frame.raster.lines.contains { $0.contains("› Alpha") }
                    && frame.raster.cells.contains { row in
                        row.contains { $0.character == "›" && $0.style?.backgroundColor == theme.colors.selectedSurface }
                    }
                    && frame.semantics.accessibilityNodes.contains {
                        $0.identity == frame.focusedIdentity && $0.role == .textField
                            && $0.label == "Filter commands…"
                    }
            }
            let cells = frame.raster.cells.flatMap { $0 }
            #expect(cells.contains {
                $0.character == "C" && $0.style?.foregroundColor == theme.colors.heading
                    && $0.style?.backgroundColor == theme.colors.surface
            })
            #expect(cells.contains {
                $0.character == "›" && $0.style?.foregroundColor == theme.colors.accent
                    && $0.style?.backgroundColor == theme.colors.selectedSurface
            })
            #expect(cells.contains {
                $0.character == "A" && $0.style?.foregroundColor == theme.colors.foreground
                    && $0.style?.backgroundColor == theme.colors.selectedSurface
            })
            #expect(frame.raster.lines.contains { $0.contains("esc close") })
            session.stop()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            _ = await run.result
            throw error
        }
    }
}

private struct PaletteStyleTestApp {
    let theme: ChioStyle

    nonisolated init() { theme = .default }
    nonisolated init(theme: ChioStyle) { self.theme = theme }
}

extension PaletteStyleTestApp: App {
    var body: some Scene {
        WindowGroup(id: "palette-style") { PaletteStyleTestView(theme: theme) }.exitOnKeys([])
    }
}

@MainActor
private struct PaletteStyleTestView {
    let theme: ChioStyle
    @State private var isPresented = true
    @State private var activations = 0
    @State private var muActivations = 0
}

extension PaletteStyleTestView: View {
    var body: some View {
        Text("Chosen Alpha: \(activations)\nChosen Mu: \(muActivations)")
            .panel(id: "palette-style")
            .paletteCommand(name: "Alpha") { activations += 1 }
            .paletteCommand(name: "Beta") {}
            .paletteCommand(name: "Gamma") {}
            .paletteCommand(name: "Delta") {}
            .paletteCommand(name: "Epsilon") {}
            .paletteCommand(name: "Zeta") {}
            .paletteCommand(name: "Eta") {}
            .paletteCommand(name: "Theta") {}
            .paletteCommand(name: "Iota") {}
            .paletteCommand(name: "Kappa") {}
            .paletteCommand(name: "Lambda") {}
            .paletteCommand(name: "Mu") { muActivations += 1 }
            .paletteSheet("Commands", isPresented: $isPresented)
            .style(theme)
    }
}
