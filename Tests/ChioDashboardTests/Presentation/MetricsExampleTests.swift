@testable import ChioDashboard
import Chio
import Foundation
import SwiftTUIRuntime
import Testing

@MainActor
@Suite(.serialized)
struct MetricsExampleTests {
    @Test("Simulated metrics retain both panels, gauges, native actions and hints at wide and compact sizes",
          arguments: [CellSize(width: 100, height: 30), CellSize(width: 70, height: 24),
                      CellSize(width: 50, height: 24), CellSize(width: 36, height: 18)], ExampleTheme.allCases)
    func layout(size: CellSize, appearance: ExampleTheme) {
        let rendered = DefaultRenderer().render(
            MetricsExampleView(theme: appearance).environment(\.terminalSize, size),
            proposal: ProposedSize(width: size.width, height: size.height)
        )
        let text = rendered.rasterSurface.lines.joined(separator: "\n")
        #expect(rendered.rasterSurface.size == size)
        #expect(text.components(separatedBy: "▰▱").count - 1 == 2)
        for value in ["metrics", "simulated", "Processor", "Memory", "CPU", "RAM", "62%", "71%",
                      "Next sample", "History", "n next", "g history", "v gauge", "^T theme", "^Q quit"] {
            #expect(text.contains(value))
        }
        let nodes = rendered.semanticSnapshot.accessibilityNodes
        for label in ["Next sample", "Cycle history"] {
            #expect(nodes.contains { $0.role == .button && $0.label == label && $0.isEnabled })
        }
        #expect(nodes.contains { $0.label == "CPU utilization: 62 percent" })
        #expect(nodes.contains { $0.label == "RAM utilization: 71 percent" })
        #expect(nodes.contains { $0.label == "Processor history, simulated, full, 0 to 100 percent. 24 readings, 0 missing. Latest: 62 percent. Minimum: 22 percent. Maximum: 100 percent." })
        #expect(nodes.contains { $0.label == "Memory history, simulated, full, 0 to 100 percent. 24 readings, 0 missing. Latest: 71 percent. Minimum: 48 percent. Maximum: 71 percent." })
        let theme = appearance.theme
        #expect(rendered.rasterSurface.cells.flatMap { $0 }.contains {
            $0.character == "6" && $0.style?.foregroundColor == theme.colors.accent
        })
    }

    @Test("Target dial choice retains current values and uses complete bars in compact allocations",
          arguments: [CellSize(width: 100, height: 30), CellSize(width: 70, height: 24),
                      CellSize(width: 70, height: 27), CellSize(width: 70, height: 28),
                      CellSize(width: 36, height: 18)], ExampleTheme.allCases)
    func dialLayout(size: CellSize, appearance: ExampleTheme) {
        let rendered = DefaultRenderer().render(
            MetricsExampleView(theme: appearance, gaugeStyle: .dial).environment(\.terminalSize, size),
            proposal: ProposedSize(width: size.width, height: size.height)
        )
        let text = rendered.rasterSurface.lines.joined(separator: "\n")
        #expect(rendered.rasterSurface.size == size)
        for value in ["Processor", "Memory", "62%", "71%", "Next sample", "History", "v gauge", "^Q quit"] {
            #expect(text.contains(value))
        }
        if size.width >= 70 && size.height >= 28 {
            #expect(text.contains("Dials"))
            #expect(!text.contains("▰"))
            #expect(text.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) })
            for caption in ["CPU current", "RAM current", "Target 45–60%", "Scale 0–100%"] {
                #expect(text.contains(caption))
            }
            let cells = rendered.rasterSurface.cells.flatMap { $0 }
            #expect(cells.contains { $0.character == "T" && $0.style?.foregroundColor == appearance.theme.gauge.target })
            for paint in [appearance.theme.gauge.arc, appearance.theme.gauge.target, appearance.theme.gauge.needle] {
                #expect(cells.contains {
                    $0.character.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
                        && $0.style?.foregroundColor == paint
                })
            }
        } else {
            #expect(text.components(separatedBy: "▰▱").count - 1 == 2)
            #expect(!text.contains("Target"))
            if size.width >= 70 && size.height >= 24 {
                #expect(text.contains("Dials (compact bars)"))
            }
        }
        for annotation in ["╞", "╡", "╪", "Reference"] {
            #expect(!text.contains(annotation))
        }
        let nodes = rendered.semanticSnapshot.accessibilityNodes
        let hasTargetDial = size.width >= 70 && size.height >= 28
        let annotationSummary = hasTargetDial ? ", target 45 to 60 percent" : ""
        #expect(nodes.contains { $0.label == "CPU utilization: 62 percent\(annotationSummary), scale 0 to 100 percent" })
        #expect(nodes.contains { $0.label == "RAM utilization: 71 percent\(annotationSummary), scale 0 to 100 percent" })
    }

    @Test("Native actions, shortcuts, theme cycling and resize preserve simulated values and focus")
    func workflow() async throws {
        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 100, height: 30), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: MetricsTestApp(), sceneID: "metrics-tests", surface: surface)
        let run = Task { try await session.start() }
        do {
            let initial = try await recorder.wait(description: "native Next sample is initially focused") {
                $0.metricsFocused("Next sample") && $0.metricsValue("CPU", 62) && $0.metricsValue("RAM", 71)
            }
            session.send(.key(.return))
            let stepped = try await recorder.wait(after: initial.sequence, description: "Return advances one local sample") {
                $0.metricsFocused("Next sample") && $0.metricsValue("CPU", 22) && $0.metricsValue("RAM", 48)
            }
            session.send(.key(.tab))
            let historyFocus = try await recorder.wait(after: stepped.sequence, description: "native Tab reaches history action") {
                $0.metricsFocused("Cycle history")
            }
            session.send(.key(.return))
            let gaps = try await recorder.wait(after: historyFocus.sequence, description: "native History activates the gaps variant") {
                $0.metricsHistory("gaps") && $0.metricsFocused("Cycle history")
                    && $0.metricsValue("CPU", 22) && $0.metricsValue("RAM", 48)
            }
            session.send(.key(.character("g")))
            let empty = try await recorder.wait(after: gaps.sequence, description: "history shortcut selects empty graphs without clearing current gauges") {
                $0.metricsHistory("empty") && $0.metricsValue("CPU", 22) && $0.metricsValue("RAM", 48)
            }
            session.send(.key(.character("n")))
            let advancedEmpty = try await recorder.wait(after: empty.sequence, description: "samples advance even while history is empty") {
                $0.metricsHistory("empty") && $0.metricsValue("CPU", 28) && $0.metricsValue("RAM", 48)
            }
            session.send(.key(.character("v")))
            let dials = try await recorder.wait(after: advancedEmpty.sequence, description: "target dials retain current values, empty history and native focus") {
                $0.metricsHaveTargetDials() && $0.metricsHistory("empty") && $0.metricsValue("CPU", 28)
                    && $0.metricsValue("RAM", 48) && $0.metricsFocused("Cycle history")
                    && $0.focusedIdentity == historyFocus.focusedIdentity
                    && $0.metricsHaveActionOutlines(theme: .btop)
            }
            var paletteFrame = dials
            for appearance in [ExampleTheme.default, .light, .btop] {
                session.send(.key(.character("t"), modifiers: .ctrl))
                let preceding = paletteFrame
                paletteFrame = try await recorder.wait(after: preceding.sequence, description: "palette cycle retains values, history mode and native focus") {
                    $0.metricsHistory("empty") && $0.metricsValue("CPU", 28) && $0.metricsValue("RAM", 48)
                        && $0.metricsFocused("Cycle history") && $0.focusedIdentity == preceding.focusedIdentity
                        && $0.raster.cells != preceding.raster.cells && $0.metricsHaveTargetDials()
                        && $0.hasThemeCanvas(appearance) && $0.metricsHaveActionOutlines(theme: appearance.theme)
                }
            }
            #expect(paletteFrame.raster.cells == dials.raster.cells)
            surface.updateSurfaceSize(CellSize(width: 70, height: 27))
            session.requestSurfaceRefresh()
            let shortWide = try await recorder.wait(after: paletteFrame.sequence, description: "short wide allocation retains dial preference with complete bars") {
                $0.raster.size == CellSize(width: 70, height: 27) && $0.metricsHaveBars()
                    && $0.raster.lines.contains { $0.contains("Dials (compact bars)") }
                    && $0.metricsFocused("Cycle history") && $0.focusedIdentity == paletteFrame.focusedIdentity
                    && $0.metricsHistory("empty") && $0.metricsValue("CPU", 28) && $0.metricsValue("RAM", 48)
            }
            surface.updateSurfaceSize(CellSize(width: 70, height: 28))
            session.requestSurfaceRefresh()
            let tallWide = try await recorder.wait(after: shortWide.sequence, description: "one additional row restores target dials without changing values or focus") {
                $0.raster.size == CellSize(width: 70, height: 28) && $0.metricsHaveTargetDials()
                    && $0.metricsFocused("Cycle history") && $0.focusedIdentity == shortWide.focusedIdentity
                    && $0.metricsHistory("empty") && $0.metricsValue("CPU", 28) && $0.metricsValue("RAM", 48)
            }
            surface.updateSurfaceSize(CellSize(width: 36, height: 18))
            session.requestSurfaceRefresh()
            let narrow = try await recorder.wait(after: tallWide.sequence, description: "compact stacking retains bars, native history focus and visible hints") {
                $0.raster.size == CellSize(width: 36, height: 18) && $0.metricsFocused("Cycle history")
                    && $0.metricsHistory("empty") && $0.metricsValue("CPU", 28) && $0.metricsValue("RAM", 48)
                    && $0.raster.lines.contains { $0.contains("^Q quit") } && $0.metricsHaveBars()
            }
            session.send(.key(.return))
            let restored = try await recorder.wait(after: narrow.sequence, description: "native action restores the retained populated history") {
                $0.metricsHistory("full") && $0.metricsFocused("Cycle history") && $0.metricsValue("CPU", 28)
            }
            session.sendInput(Array("nn\t".utf8))
            let batched = try await recorder.wait(after: restored.sequence, description: "batched next shortcuts retain each step before native Tab") {
                $0.metricsFocused("Next sample") && $0.metricsValue("CPU", 36) && $0.metricsValue("RAM", 50)
                    && $0.metricsHistory("full")
            }
            surface.updateSurfaceSize(CellSize(width: 100, height: 30))
            session.requestSurfaceRefresh()
            let wide = try await recorder.wait(after: batched.sequence, description: "widening restores target dials and retains simulated values") {
                $0.metricsHaveTargetDials() && $0.metricsFocused("Next sample") && $0.metricsValue("CPU", 36)
                    && $0.metricsValue("RAM", 50) && $0.metricsHistory("full")
            }
            session.send(.key(.character("v")))
            _ = try await recorder.wait(after: wide.sequence, description: "switching back to bars retains values, history and native focus") {
                $0.metricsHaveBars() && $0.metricsFocused("Next sample") && $0.metricsValue("CPU", 36)
                    && $0.metricsValue("RAM", 50) && $0.metricsHistory("full")
                    && $0.focusedIdentity == wide.focusedIdentity
            }
            session.stop()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            if case .failure(let runError) = await run.result {
                Issue.record("Hosted metrics failed: \(runError)")
            }
            throw error
        }
    }
}

private struct MetricsTestApp {
    nonisolated init() {}
}

extension MetricsTestApp: App {
    var body: some Scene {
        WindowGroup(id: "metrics-tests") {
            // The palette round trip compares complete rasters at the same reading.
            MetricsExampleView().environment(\.accessibilityReduceMotion, true)
        }.exitOnKeys([])
    }
}

private extension SemanticHostFrame {
    func metricsHaveTargetDials() -> Bool {
        let text = raster.lines.joined(separator: "\n")
        let hasDialCaption = text.contains("Dials")
        let hasBraillePlot = text.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
        let hasBarTrack = text.contains("▰")
        let hasAnnotations = ["╞", "╡", "╪", "Reference"].contains { text.contains($0) }
        let hasTargetCaption = text.components(separatedBy: "Target 45–60%").count - 1 == 2
        let hasScaleCaption = text.components(separatedBy: "Scale 0–100%").count - 1 == 2
        return hasDialCaption && hasBraillePlot && hasTargetCaption && hasScaleCaption
            && !hasBarTrack && !hasAnnotations
    }

    func metricsHaveBars() -> Bool {
        raster.lines.joined(separator: "\n").components(separatedBy: "▰▱").count - 1 == 2
    }

    func metricsFocused(_ label: String) -> Bool {
        semantics.accessibilityNodes.contains {
            $0.identity == focusedIdentity && $0.role == .button && $0.label == label
        }
    }

    func metricsHaveActionOutlines(theme: ChioStyle) -> Bool {
        metricsButtonOutline("Next sample", color: theme.colors.border)
            && metricsButtonOutline("Cycle history", color: theme.colors.accent)
    }

    private func metricsButtonOutline(_ label: String, color: Color) -> Bool {
        guard let node = semantics.accessibilityNodes.first(where: { $0.role == .button && $0.label == label })
        else { return false }
        let origin = node.rect.origin
        return raster.cells[origin.y][origin.x].style?.foregroundColor == color
    }

    func metricsValue(_ label: String, _ percent: Int) -> Bool {
        semantics.accessibilityNodes.contains { $0.label == "\(label) utilization: \(percent) percent" }
    }

    func metricsHistory(_ mode: String) -> Bool {
        let expectedReadings: String
        if mode == "empty" {
            expectedReadings = "No readings."
        } else if mode == "gaps" {
            expectedReadings = "21 readings, 3 missing."
        } else {
            expectedReadings = "24 readings, 0 missing."
        }
        return ["Processor", "Memory"].allSatisfy { title in
            semantics.accessibilityNodes.contains {
                $0.label?.hasPrefix("\(title) history, simulated, \(mode), 0 to 100 percent.") == true
                    && $0.label?.contains(expectedReadings) == true
            }
        }
    }
}
