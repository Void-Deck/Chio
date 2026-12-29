@testable import Chio
@testable import ChioMaps
import Foundation
import SwiftTUIRuntime
import Testing

@MainActor
@Suite(.serialized)
struct MapRedrawTests {
    @Test("The first preparation shows a placeholder and a pending pan retains the drawing and its summary")
    func pendingPan() async throws {
        try await withScene { session, frames, preparation in
            let first = try await frames.wait { $0.mapText.contains("Preparing map…") }
            #expect(first.roadCells.isEmpty)
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            let summary = try #require(ready.mapSummary)
            #expect(summary.contains("longitude 0.0000"))

            session.send(.key(.arrowRight))
            let pending = try await frames.wait { $0.mapText.contains("Camera 2.4") }
            #expect(pending.roadCells == ready.roadCells)
            #expect(pending.mapSummary == summary)
            #expect(!pending.mapText.contains("Preparing map"))
            #expect(pending.focusedIdentity == ready.focusedIdentity)

            preparation.release(1)
            let moved = try await frames.wait { $0.mapSummary?.contains("longitude 2.4000") == true }
            #expect(!moved.roadCells.isEmpty)
            #expect(moved.roadCells != ready.roadCells)
            #expect(moved.focusedIdentity == ready.focusedIdentity)
        }
    }

    @Test("Different source metadata shows the placeholder even when the dataset is unchanged",
          arguments: [0.0, 2.0])
    func sourceReplacement(latitude: Double) async throws {
        try await withScene(replacementLatitude: latitude) { session, frames, preparation in
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            #expect(ready.mapText.contains("Fixture credit"))

            session.send(.key(.character("s")))
            try await preparation.waitForCalls(2)
            session.send(.key(.character("b")))
            let pending = try await frames.wait { $0.mapText.contains("barrier 1") }
            #expect(pending.mapText.contains("Preparing map…"))
            #expect(pending.mapText.contains("Replacement credit"))
            #expect(pending.roadCells.isEmpty)
            #expect(pending.mapSummary == nil)

            preparation.release(1)
            let replaced = try await frames.wait { $0.sequence > pending.sequence && !$0.roadCells.isEmpty }
            #expect((replaced.roadCells == ready.roadCells) == (latitude == 0))
            #expect(replaced.mapText.contains("Replacement credit"))
            #expect(!replaced.mapText.contains("Preparing map"))
        }
    }

    @Test("A tile reload with matching metadata keeps the drawing through preparation")
    func snapshotReplacement() async throws {
        try await withScene(replacementCredit: "Fixture credit") { session, frames, preparation in
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            let summary = try #require(ready.mapSummary)

            session.send(.key(.character("s")))
            try await preparation.waitForCalls(2)
            session.send(.key(.character("b")))
            let pending = try await frames.wait { $0.mapText.contains("barrier 1") }
            #expect(pending.roadCells == ready.roadCells)
            #expect(pending.mapSummary == summary)

            preparation.release(1)
            let replaced = try await frames.wait {
                $0.sequence > pending.sequence && !$0.roadCells.isEmpty && $0.roadCells != ready.roadCells
            }
            #expect(replaced.mapSummary == summary)
            #expect(frames.history.filter { $0.sequence > ready.sequence && $0.sequence <= replaced.sequence }
                .allSatisfy { !$0.mapText.contains("Preparing map…") })
        }
    }

    @Test("A tile reload with matching metadata keeps the recovery message until a drawing succeeds")
    func snapshotRecovery() async throws {
        try await withScene(failingCall: 0, replacementCredit: "Fixture credit") { session, frames, preparation in
            preparation.release(0)
            let failed = try await frames.wait { $0.mapText.contains("Too much map detail") && $0.focusedIdentity != nil }

            session.send(.key(.character("s")))
            try await preparation.waitForCalls(2)
            session.send(.key(.character("b")))
            let pending = try await frames.wait { $0.mapText.contains("barrier 1") }
            #expect(pending.roadCells.isEmpty)
            #expect(pending.mapSummary == nil)

            preparation.release(1)
            let recovered = try await frames.wait { $0.sequence > pending.sequence && !$0.roadCells.isEmpty }
            #expect(!recovered.mapText.contains("Too much map detail"))
            #expect(frames.history.filter { $0.sequence > failed.sequence && $0.sequence < recovered.sequence }
                .allSatisfy { $0.mapText.contains("Too much map detail") && !$0.mapText.contains("Preparing map…") })
        }
    }

    @Test("An in-flight completion is discarded when newer detail is requested for the same camera")
    func staleCompletion() async throws {
        try await withScene { session, frames, preparation in
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            session.send(.key(.arrowRight))
            try await preparation.waitForCalls(2)
            session.send(.key(.character("d")))
            _ = try await frames.wait { $0.mapText.contains("Camera 2.4 · silhouette") }

            // Return the superseded drawing while the newest request remains held.
            try await preparation.waitForCalls(3)
            preparation.release(1)
            session.send(.key(.character("b")))
            let pending = try await frames.wait { $0.mapText.contains("barrier 1") }
            #expect(pending.roadCells == ready.roadCells)
            #expect(pending.mapSummary == ready.mapSummary)

            preparation.release(2)
            let current = try await frames.wait { $0.mapSummary?.contains("longitude 2.4000") == true }
            #expect(current.roadCells.isEmpty)
            #expect(!current.mapText.contains("Preparing map"))
            #expect(frames.history.filter { $0.sequence > ready.sequence && $0.sequence < current.sequence }
                .allSatisfy { $0.roadCells == ready.roadCells && $0.mapSummary == ready.mapSummary })
        }
    }

    @Test("A preparation failure replaces the last drawing with the existing recovery message")
    func preparationFailure() async throws {
        try await withScene(failingCall: 1) { session, frames, preparation in
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            session.send(.key(.arrowRight))
            let pending = try await frames.wait { $0.mapText.contains("Camera 2.4") }
            #expect(pending.roadCells == ready.roadCells)
            preparation.release(1)
            let failed = try await frames.wait { $0.mapText.contains("Too much map detail") }
            #expect(failed.roadCells.isEmpty)
            #expect(failed.mapText.contains("Try another scale, lower detail, or turn off fills."))
            #expect(failed.mapSummary == nil)
            #expect(failed.focusedIdentity == ready.focusedIdentity)
        }
    }

    @Test("A theme change repaints the same drawing without requesting preparation")
    func themeRepaint() async throws {
        try await withScene { session, frames, preparation in
            preparation.release(0)
            let ready = try await frames.wait { !$0.roadCells.isEmpty && $0.focusedIdentity != nil }
            #expect(ready.raster.cells[0][0].style?.backgroundColor == ChioStyle.default.colors.surface)
            session.send(.key(.character("t")))
            let light = try await frames.wait {
                $0.raster.cells[0][0].style?.backgroundColor == ChioStyle.light.colors.surface
            }
            #expect(light.roadCells == ready.roadCells)
            #expect(light.mapSummary == ready.mapSummary)
            #expect(light.focusedIdentity == ready.focusedIdentity)
            #expect(!light.mapText.contains("Preparing map"))
            #expect(preparation.calls == 1)
        }
    }

    private func withScene(
        failingCall: Int? = nil, replacementLatitude: Double = 2, replacementCredit: String = "Replacement credit",
        perform: @MainActor (HostedSceneSession, Frames, Preparation) async throws -> Void
    ) async throws {
        let preparation = Preparation(failingCall: failingCall)
        let frames = Frames()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 80, height: 24), appearance: .fallback,
                                          onFrame: { frames.history.append($0) })
        let app = try SceneApp(preparation: preparation, replacementLatitude: replacementLatitude,
                               replacementCredit: replacementCredit)
        let session = try HostedSceneSession(for: app, sceneID: "map-redraw", surface: surface)
        let run = Task { try await session.start() }
        do {
            try await perform(session, frames, preparation)
            session.stop()
            preparation.releaseAll()
            #expect(try await run.value == .inputEnded)
        } catch {
            session.stop()
            preparation.releaseAll()
            _ = await run.result
            throw error
        }
    }

    @MainActor
    private final class Frames {
        var history: [SemanticHostFrame] = []

        func wait(matching predicate: (SemanticHostFrame) -> Bool) async throws -> SemanticHostFrame {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while ContinuousClock.now < deadline {
                if let frame = history.last(where: predicate) { return frame }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw WaitError.frame(history.last?.mapText ?? "No frame received")
        }
    }

    @MainActor
    private final class Preparation {
        private var released: Set<Int> = []
        private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
        private var finished = false
        private let failingCall: Int?
        private(set) var calls = 0

        init(failingCall: Int?) { self.failingCall = failingCall }

        func prepare(_ request: MapPreparationRequest) async throws -> PreparedMapDrawing {
            let index = calls
            calls += 1
            if !finished, released.remove(index) == nil {
                await withCheckedContinuation { waiting[index] = $0 }
            }
            if index == failingCall { throw MapValidationError.budgetExceeded }
            let map = try MapPreparation.prepare(dataset: request.dataset, camera: request.camera,
                                                 viewport: request.viewport, detail: request.detail)
            return try PreparedMapDrawing(map: map, routes: [], viewport: request.viewport, fills: request.fills)
        }

        func release(_ index: Int) {
            if let continuation = waiting.removeValue(forKey: index) {
                continuation.resume()
            } else {
                released.insert(index)
            }
        }

        func releaseAll() {
            finished = true
            for continuation in waiting.values { continuation.resume() }
            waiting.removeAll()
        }

        func waitForCalls(_ count: Int) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while calls < count {
                guard ContinuousClock.now < deadline else { throw WaitError.preparation }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    private enum WaitError: Error {
        case frame(String)
        case preparation
    }

    private struct SceneApp: App {
        let map: SceneView?

        nonisolated init() { map = nil }

        init(preparation: Preparation, replacementLatitude: Double, replacementCredit: String) throws {
            let url = try #require(URL(string: "https://example.test"))
            func source(latitude: Double, credit: String) throws -> MapSource {
                let road = try MapPolyline(coordinates: [
                    MapCoordinate(latitude: latitude, longitude: -5),
                    MapCoordinate(latitude: latitude, longitude: 5),
                ])
                let dataset = try MapDataset(features: [MapFeature(id: "road", kind: .primaryRoad, geometry: .polyline(road))])
                return try MapSource(dataset: dataset,
                    metadata: MapSourceMetadata(attribution: credit, license: "Fixture license",
                                                licenseURL: url, sourceURL: url, sourceRevision: "1"),
                    coverage: .worldwide)
            }
            let camera = try MapCamera(center: MapCoordinate(latitude: 0, longitude: 0), longitudeSpan: 20)
            map = try SceneView(source: source(latitude: 0, credit: "Fixture credit"),
                                replacement: source(latitude: replacementLatitude, credit: replacementCredit),
                                camera: camera, preparation: preparation)
        }

        var body: some Scene {
            WindowGroup(id: "map-redraw") {
                if let map { map }
            }.exitOnKeys([])
        }
    }

    private struct SceneView: View {
        let source: MapSource
        let replacement: MapSource
        let preparation: Preparation
        @State private var camera: MapCamera
        @State private var showsReplacement = false
        @State private var detail = MapDetail.minimal
        @State private var theme = ChioStyle.default
        @State private var barrier = 0

        init(source: MapSource, replacement: MapSource, camera: MapCamera, preparation: Preparation) {
            self.source = source
            self.replacement = replacement
            self.preparation = preparation
            _camera = State(wrappedValue: camera)
        }

        var body: some View {
            VStack(spacing: 0) {
                MapView(source: showsReplacement ? replacement : source, camera: $camera, detail: detail,
                        prepare: { _, request in try await preparation.prepare(request) })
                Text(String(format: "Camera %.1f · %@ · barrier %d", camera.center.longitude, detail.rawValue, barrier))
            }
            .style(theme)
            .onKeyPress { press in
                switch press.key {
                case .character("s"): showsReplacement = true
                case .character("d"): detail = .silhouette
                case .character("t"): theme = .light
                case .character("b"): barrier += 1
                default: return .ignored
                }
                return .handled
            }
        }
    }
}

private extension SemanticHostFrame {
    var mapText: String { raster.lines.joined(separator: "\n") }
    var mapSummary: String? {
        semantics.accessibilityNodes.first { $0.label == "Map" }?.properties?.valueDescription
    }
    var roadCells: [CellPoint] {
        raster.cells.enumerated().flatMap { row, cells in
            cells.enumerated().compactMap { column, cell in
                cell.character.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
                    ? CellPoint(x: column, y: row) : nil
            }
        }
    }
}
