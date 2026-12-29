import Foundation
@testable import MapsExample
@testable import Chio
@testable import ChioMaps
import SwiftTUIRuntime
import Testing

/// Timing assumption (pending-frame tests): public hosted frames cannot distinguish "the
/// first frame showing new input" from "a later frame". The tests assume the frame that first
/// shows new input is committed before the preparation it starts completes: the request is
/// created while that frame renders, and its result publishes from a later task. If a host
/// ever merged both into one frame, the pending-frame assertions would fail spuriously
/// rather than pass vacuously. Public API offers no way to hold preparation.
///
/// Spec-derived tests for GeographicMaps.md "Preparation and cancellation" and the
/// Maps README: the view keeps its last accepted drawing while a newer request prepares.
///
/// Authored from the documents and public hosted-session behaviour only. Every committed
/// frame is recorded, so assertions about "while preparation runs" cover each intermediate
/// frame without depending on preparation timing. Hosted frames expose the visible raster
/// and accessibility labels; application state is never read.
@MainActor
@Suite(.serialized)
struct MapRetentionSpecTests {
    // MARK: Spec 1

    @Test("A source with enough room shows Preparing map before the first completion")
    func preparingBeforeFirstCompletion() async throws {
        try await Harness.run { harness in
            let first = try await harness.wait { $0.hasGeography }
            let earlier = harness.recorder.frames.filter { $0.sequence < first.sequence }
            let sawPlaceholder = earlier.contains { $0.text.contains("Preparing map") }
            let sawDrawing = earlier.contains { $0.hasGeography }
            #expect(sawPlaceholder)
            #expect(!sawDrawing)
        }
    }

    // MARK: Spec 2

    @Test("A camera change keeps the last drawing and its accessibility summary while preparing")
    func cameraChangeRetainsDrawing() async throws {
        try await Harness.run { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.arrowRight))
            let pending = try await harness.wait(from: mark) { $0.centerLine != settled.centerLine }
            let pendingDrawn = pending.hasGeography
            #expect(pendingDrawn)
            #expect(!pending.text.contains("Preparing map"))
            #expect(pending.geography == settled.geography)
            #expect(pending.mapSummary == settled.mapSummary)
            let settledValue = settled.cameraValue
            #expect(settledValue != nil)
            #expect(settled.drawnCenterMatchesStatus)
            let final = try await harness.settled()
            #expect(harness.framesSatisfy(from: mark, drawn: false))
            #expect(final.geography != settled.geography)
            // The value describes the drawn camera, so it follows the new drawing.
            #expect(final.cameraValue != nil)
            #expect(final.drawnCenterMatchesStatus)
            #expect(final.mapSummary != settled.mapSummary)
        }
    }

    @Test("A detail change keeps the last drawing while preparing")
    func detailChangeRetainsDrawing() async throws {
        try await Harness.run { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.character("]")))
            let pending = try await harness.wait(from: mark) { $0.text.contains("3/4 abstract") }
            let pendingDrawn = pending.hasGeography
            #expect(pendingDrawn)
            #expect(!pending.text.contains("Preparing map"))
            #expect(pending.geography == settled.geography)
            #expect(pending.mapSummary == settled.mapSummary)
            _ = try await harness.settled()
            #expect(harness.framesSatisfy(from: mark, drawn: true))
        }
    }

    @Test("A size change keeps a drawing visible while preparing")
    func sizeChangeRetainsDrawing() async throws {
        try await Harness.run { harness in
            _ = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.surface.updateSurfaceSize(CellSize(width: 70, height: 28))
            harness.session.requestSurfaceRefresh()
            let pending = try await harness.wait(from: mark) { $0.raster.size == CellSize(width: 70, height: 28) }
            let pendingDrawn = pending.hasGeography
            #expect(pendingDrawn)
            #expect(!pending.text.contains("Preparing map"))
            _ = try await harness.settled()
            #expect(harness.framesSatisfy(from: mark, drawn: true))
        }
    }

    // MARK: Spec 3

    @Test("Superseded requests never appear: batched input ends on the same drawing as stepwise input")
    func supersededResultsDiscarded() async throws {
        var batched: SemanticHostFrame?
        try await Harness.run { harness in
            let start = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(Array(repeating: .key(.arrowRight), count: 4))
            batched = try await harness.settled(whileCenterIs: start.centerLine)
            // Black-box stale check: the drawn camera only ever moves east across every frame.
            let longitudes = harness.recorder.frames[mark...].compactMap { frame in frame.drawnLongitude }
            let neverDecreases = zip(longitudes, longitudes.dropFirst()).allSatisfy { pair in pair.0 <= pair.1 }
            #expect(neverDecreases)
            #expect(!longitudes.isEmpty)
        }
        var stepwise: SemanticHostFrame?
        try await Harness.run { harness in
            var latest = try await harness.settled()
            for _ in 0..<4 {
                let before = latest.centerLine
                harness.session.send(.key(.arrowRight))
                latest = try await harness.settled(whileCenterIs: before)
            }
            stepwise = latest
        }
        let batchedFrame = try #require(batched)
        let stepwiseFrame = try #require(stepwise)
        #expect(batchedFrame.centerLine == stepwiseFrame.centerLine)
        #expect(batchedFrame.geography == stepwiseFrame.geography)
        #expect(batchedFrame.mapSummary == stepwiseFrame.mapSummary)
    }

    @Test("A late result for an older camera does not replace the newest drawing")
    func noLateStaleDrawing() async throws {
        try await Harness.run { harness in
            let start = try await harness.settled()
            harness.session.send([.key(.arrowRight), .key(.arrowRight), .key(.arrowUp)])
            let final = try await harness.settled(whileCenterIs: start.centerLine)
            try await Task.sleep(for: .milliseconds(500))
            let later = try #require(harness.recorder.latest)
            #expect(later.centerLine == final.centerLine)
            #expect(later.geography == final.geography)
        }
    }

    // MARK: Spec 4

    @Test("A preparation failure replaces the drawing and persists until a later preparation succeeds")
    func failurePersistsUntilSuccess() async throws {
        try await Harness.run(overloaded: true) { harness in
            let settled = try await harness.settled()
            let settledDrawn = settled.hasGeography
            #expect(settledDrawn)
            harness.session.send([.key(.character("]")), .key(.character("]"))])
            let failed = try await harness.wait(after: settled.sequence) { $0.text.contains("Too much map detail") }
            let failedDrawn = failed.hasGeography
            #expect(!failedDrawn)
            // Camera and theme changes prepare again and fail again. The message must never
            // give way to the stale drawing or to the first-load placeholder.
            let mark = harness.recorder.frames.count
            harness.session.send([.key(.arrowRight), .key(.character("t"))])
            _ = try await harness.wait(from: mark) { $0.text.contains("light") }
            let still = try await harness.settled()
            #expect(still.text.contains("Too much map detail"))
            #expect(harness.allFramesShowFailure(from: mark),
                    "Offending frame: \(harness.firstNonFailureFrame(from: mark)?.text ?? "none")")
            harness.session.send(.key(.character("f")))
            let recovered = try await harness.wait(after: still.sequence) {
                !$0.text.contains("Too much map detail") && $0.hasGeography
            }
            #expect(!recovered.text.contains("Too much map detail"))
        }
    }

    // MARK: Spec 5

    @Test("A theme change repaints the visible drawing without resetting it")
    func themeRepaintsWithoutReset() async throws {
        try await Harness.run { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.character("t")))
            let repainted = try await harness.wait(from: mark) { $0.raster != settled.raster }
            let repaintedDrawn = repainted.hasGeography
            #expect(repaintedDrawn)
            #expect(!repainted.text.contains("Preparing map"))
            #expect(repainted.geography == settled.geography)
            #expect(repainted.centerLine == settled.centerLine)
            let final = try await harness.settled()
            #expect(final.geography == settled.geography)
            #expect(final.raster != settled.raster)
            #expect(harness.framesSatisfy(from: mark, drawn: true))
        }
    }

    // MARK: Spec 6 (source replacement follows MapSourceMetadata)

    /// A source with different `MapSourceMetadata` (here Natural Earth to Overpass) drops the
    /// old drawing and shows "Preparing map…" until its first drawing completes.
    @Test("A source with different metadata drops the old drawing until the new one completes")
    func differentMetadataDropsDrawing() async throws {
        try await Harness.run { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.space))
            let swapped = try await harness.wait(from: mark) { $0.text.contains("World") }
            let swappedDrawn = swapped.hasGeography
            #expect(!swappedDrawn)
            #expect(swapped.text.contains("Preparing map"))
            #expect(swapped.cameraValue == nil)
            let final = try await harness.settled()
            let finalDrawn = final.hasGeography
            #expect(finalDrawn)
            #expect(!final.text.contains("Preparing map"))
            #expect(final.geography != settled.geography)
            let frames = Array(harness.recorder.frames[mark...])
            let firstDrawn = frames.firstIndex { frame in frame.text.contains("World") && frame.hasGeography }
            let swapIndex = frames.firstIndex { frame in frame.text.contains("World") }
            let between = frames[(swapIndex ?? 0)..<(firstDrawn ?? frames.count)]
            let oldDrawingShown = between.contains { frame in frame.geography == settled.geography }
            #expect(!oldDrawingShown)
        }
    }

    @Test("A different dataset with the same metadata keeps the drawing and shows no placeholder")
    func sameMetadataKeepsDrawing() async throws {
        try await Harness.run(host: true) { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.character("1")))
            let reloaded = try await harness.wait(from: mark) { $0.text.contains("Source reload") }
            let reloadedDrawn = reloaded.hasGeography
            #expect(reloadedDrawn)
            #expect(!reloaded.text.contains("Preparing map"))
            #expect(reloaded.geography == settled.geography)
            #expect(reloaded.cameraValue == settled.cameraValue)
            let final = try await harness.settled()
            #expect(final.geography != settled.geography)
            #expect(harness.framesSatisfy(from: mark, drawn: true))
        }
    }

    @Test("A source with different metadata drops the drawing, shows Preparing map and then draws")
    func hostedDifferentMetadataDropsDrawing() async throws {
        try await Harness.run(host: true) { harness in
            let settled = try await harness.settled()
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.character("2")))
            let swapped = try await harness.wait(from: mark) { $0.text.contains("Source other") }
            let swappedDrawn = swapped.hasGeography
            #expect(!swappedDrawn)
            #expect(swapped.text.contains("Preparing map"))
            #expect(swapped.cameraValue == nil)
            let final = try await harness.settled()
            let finalDrawn = final.hasGeography
            #expect(finalDrawn)
            #expect(!final.text.contains("Preparing map"))
            #expect(final.geography == settled.geography)
            let frames = Array(harness.recorder.frames[mark...])
            let swapIndex = frames.firstIndex { frame in frame.text.contains("Source other") }
            let firstDrawn = frames.firstIndex { frame in frame.text.contains("Source other") && frame.hasGeography }
            let between = frames[(swapIndex ?? 0)..<(firstDrawn ?? frames.count)]
            let staleShown = between.contains { frame in frame.hasGeography }
            #expect(!staleShown)
        }
    }

    @Test("A failure persists across a same-metadata reload until a preparation succeeds")
    func failurePersistsAcrossSameMetadataReload() async throws {
        try await Harness.run(host: true) { harness in
            _ = try await harness.settled()
            harness.session.send(.key(.character("3")))
            _ = try await harness.wait { $0.text.contains("Source overloaded") && $0.hasGeography }
            let drawn = try await harness.settled()
            harness.session.send(.key(.character("s")))
            let failed = try await harness.wait(after: drawn.sequence) { $0.text.contains("Too much map detail") }
            let failedDrawn = failed.hasGeography
            #expect(!failedDrawn)
            #expect(failed.cameraValue == nil)
            let mark = harness.recorder.frames.count
            harness.session.send(.key(.character("0")))
            let reloaded = try await harness.wait(from: mark) { $0.text.contains("Source base") }
            // Pending preparation of the reloaded same-metadata source: the failure stays.
            #expect(reloaded.text.contains("Too much map detail"))
            #expect(!reloaded.text.contains("Preparing map"))
            let final = try await harness.settled()
            let finalDrawn = final.hasGeography
            #expect(finalDrawn)
            #expect(!final.text.contains("Too much map detail"))
            let frames = Array(harness.recorder.frames[mark...])
            let firstDrawn = frames.firstIndex { frame in frame.hasGeography } ?? frames.count
            let beforeSuccess = frames[..<firstDrawn]
            let sawPlaceholder = beforeSuccess.contains { frame in frame.text.contains("Preparing map") }
            #expect(!sawPlaceholder)
        }
    }

    // MARK: Support

    @MainActor
    private final class Recorder {
        var frames: [SemanticHostFrame] = []
        var latest: SemanticHostFrame? { frames.last }
    }

    @MainActor
    private final class Harness {
        let recorder: Recorder
        let surface: HostedRasterSurface
        let session: HostedSceneSession

        init(overloaded: Bool, host: Bool) throws {
            let recorder = Recorder()
            self.recorder = recorder
            surface = HostedRasterSurface(surfaceSize: CellSize(width: 100, height: 30), appearance: .fallback,
                                          onFrame: { recorder.frames.append($0) })
            if host {
                session = try HostedSceneSession(for: HostApp(sources: try HostSources.make()),
                                                 sceneID: WindowIdentifier("Spec map"), surface: surface)
            } else {
                let loaded = try MapFixtures.load()
                let fixtures = overloaded ? try Self.overloadedFixtures(loaded) : loaded
                let app = MapExampleApplication(fixtures: fixtures, scene: .street, appearance: .default)
                session = try HostedSceneSession(for: app, sceneID: WindowIdentifier("Chio maps"), surface: surface)
            }
        }

        static func run(overloaded: Bool = false, host: Bool = false,
                        _ body: (Harness) async throws -> Void) async throws {
            let harness = try Harness(overloaded: overloaded, host: host)
            let session = harness.session
            let run = Task { try await session.start() }
            do {
                try await body(harness)
                session.stop()
                _ = await run.result
            } catch {
                session.stop()
                _ = await run.result
                throw error
            }
        }

        /// 300 full-viewport buildings overload source detail; fills off or lower detail recover.
        private static func overloadedFixtures(_ loaded: MapFixtures) throws -> MapFixtures {
            let ring = try MapRing(coordinates: [
                MapCoordinate(latitude: 1.280, longitude: 103.843),
                MapCoordinate(latitude: 1.280, longitude: 103.870),
                MapCoordinate(latitude: 1.298, longitude: 103.870),
                MapCoordinate(latitude: 1.298, longitude: 103.843),
                MapCoordinate(latitude: 1.280, longitude: 103.843),
            ])
            let buildings = try (0..<300).map {
                try MapFeature(id: "building-\($0)", kind: .building, geometry: .polygon(MapPolygon(rings: [ring])))
            }
            let road = try MapFeature(id: "road", kind: .primaryRoad, name: "Main Road",
                                      geometry: .polyline(MapPolyline(coordinates: [
                                        MapCoordinate(latitude: 1.289, longitude: 103.840),
                                        MapCoordinate(latitude: 1.289, longitude: 103.872),
                                      ])))
            let source = try MapSource(dataset: MapDataset(features: buildings + [road]),
                                       metadata: loaded.streetSource.metadata, coverage: loaded.streetSource.coverage)
            return try MapFixtures(worldSource: loaded.worldSource, streetSource: source,
                                   openFreeMapSource: loaded.openFreeMapSource)
        }

        /// Every frame from the index has no placeholder, and (when asked) a drawing.
        func framesSatisfy(from index: Int, drawn: Bool) -> Bool {
            recorder.frames[index...].allSatisfy { frame in
                !frame.text.contains("Preparing map") && (!drawn || frame.hasGeography)
            }
        }

        func firstNonFailureFrame(from index: Int) -> SemanticHostFrame? {
            recorder.frames[index...].first { frame in
                !(frame.text.contains("Too much map detail") && !frame.hasGeography
                    && !frame.text.contains("Preparing map"))
            }
        }

        func allFramesShowFailure(from index: Int) -> Bool { firstNonFailureFrame(from: index) == nil }

        func wait(after sequence: UInt64? = nil, from index: Int = 0,
                  matching predicate: (SemanticHostFrame) -> Bool) async throws -> SemanticHostFrame {
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while ContinuousClock.now < deadline {
                if let hit = recorder.frames.dropFirst(index).first(where: { frame in
                    (sequence.map { frame.sequence > $0 } ?? true) && predicate(frame)
                }) { return hit }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw Timeout(frame: recorder.latest.map { "Sequence \($0.sequence)\n\($0.text)" } ?? "No frame")
        }

        /// Waits for the center text to change, then settles.
        func settled(whileCenterIs old: String) async throws -> SemanticHostFrame {
            _ = try await wait { frame in frame.centerLine != old }
            return try await settled()
        }

        /// The first drawn frame, then no new frame for 400 ms with a drawing or a message visible.
        func settled() async throws -> SemanticHostFrame {
            _ = try await wait { $0.hasGeography || $0.text.contains("Too much map detail") }
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            var count = recorder.frames.count
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(400))
                if recorder.frames.count == count, let latest = recorder.latest,
                   !latest.text.contains("Preparing map") { return latest }
                count = recorder.frames.count
            }
            throw Timeout(frame: recorder.latest?.text ?? "No frame")
        }

        private struct Timeout: Error, CustomStringConvertible {
            let frame: String
            var description: String { "Timed out waiting for map frame:\n\(frame)" }
        }
    }
}

private extension SemanticHostFrame {
    var text: String { raster.lines.joined(separator: "\n") }
    var hasGeography: Bool { !geography.isEmpty }
    var centerLine: String { raster.lines.first { $0.contains("Center") } ?? "" }

    /// Braille cell positions and glyphs; independent of colour, so theme repaints compare equal.
    var geography: [String] {
        var cells: [String] = []
        for (row, line) in raster.lines.enumerated() {
            for (column, character) in line.enumerated()
            where character.unicodeScalars.contains(where: { (0x2801...0x28FF).contains($0.value) }) {
                cells.append("\(row),\(column),\(character)")
            }
        }
        return cells
    }

    /// The camera value exposed on the map element; absent when no drawing is visible.
    var cameraValue: String? {
        semantics.accessibilityNodes.first { $0.label?.hasPrefix("Map") == true }?
            .properties?.valueDescription.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Longitude read from the camera value ("... longitude 103.8696, ...").
    var drawnLongitude: Double? { cameraValue.flatMap { Self.number(after: "longitude ", in: $0) } }

    /// Whether the drawn camera matches the application's own "Center lat, lon" status text.
    var drawnCenterMatchesStatus: Bool {
        guard let value = cameraValue, let latitude = Self.number(after: "latitude ", in: value),
              let longitude = Self.number(after: "longitude ", in: value),
              let status = centerLine.range(of: "Center ").map({ String(centerLine[$0.upperBound...]) }) else {
            return false
        }
        let parts = status.split(separator: "·")[0].split(separator: ",")
        guard parts.count == 2,
              let expectedLatitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let expectedLongitude = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return false }
        return abs(latitude - expectedLatitude) < 0.001 && abs(longitude - expectedLongitude) < 0.001
    }

    private static func number(after prefix: String, in text: String) -> Double? {
        guard let range = text.range(of: prefix) else { return nil }
        let digits = text[range.upperBound...].prefix { "-0123456789.".contains($0) }
        return Double(digits)
    }

    /// Label and value description of the map element(s); the value carries the camera summary.
    var mapSummary: [String] {
        semantics.accessibilityNodes.filter { $0.label?.hasPrefix("Map") == true }
            .map { "\($0.label ?? "")|\($0.properties?.valueDescription ?? "")" }
    }
}

/// Minimal application owning a source, camera and detail, built from public API only.
/// Keys: 0 base, 1 same-metadata different dataset, 2 different metadata, 3 overloaded
/// same-metadata dataset; s source detail, m minimal detail.
private struct HostSources {
    enum Variant: String { case base, reload, other, overloaded }
    let sources: [Variant: MapSource]
    let camera: MapCamera

    static func make() throws -> HostSources {
        func metadata(_ name: String, revision: String) throws -> MapSourceMetadata {
            guard let url = URL(string: "https://example.com/\(name)") else { throw CocoaError(.fileReadInvalidFileName) }
            return try MapSourceMetadata(attribution: "Spec \(name)", license: "ODbL", licenseURL: url,
                                         sourceURL: url, sourceRevision: revision)
        }
        func coordinate(_ latitude: Double, _ longitude: Double) throws -> MapCoordinate {
            try MapCoordinate(latitude: latitude, longitude: longitude)
        }
        func road(_ id: String, _ points: [(Double, Double)]) throws -> MapFeature {
            try MapFeature(id: id, kind: .primaryRoad, name: id, geometry: .polyline(MapPolyline(
                coordinates: points.map { try coordinate($0.0, $0.1) })))
        }
        let pond = try MapRing(coordinates: [
            coordinate(1.285, 103.860), coordinate(1.285, 103.870), coordinate(1.292, 103.870),
            coordinate(1.292, 103.860), coordinate(1.285, 103.860),
        ])
        let water = try MapFeature(id: "pond", kind: .water, geometry: .polygon(MapPolygon(rings: [pond])))
        let horizontal = try road("east-west", [(1.289, 103.840), (1.289, 103.890)])
        let vertical = try road("north-south", [(1.270, 103.856), (1.310, 103.856)])
        let wide = try MapRing(coordinates: [
            coordinate(1.280, 103.843), coordinate(1.280, 103.870), coordinate(1.298, 103.870),
            coordinate(1.298, 103.843), coordinate(1.280, 103.843),
        ])
        let buildings = try (0..<300).map {
            try MapFeature(id: "building-\($0)", kind: .building, geometry: .polygon(MapPolygon(rings: [wide])))
        }
        let same = try metadata("provider", revision: "r1")
        let different = try metadata("other provider", revision: "r2")
        let coverage = MapCoverage.worldwide
        return HostSources(sources: [
            .base: MapSource(dataset: try MapDataset(features: [water, horizontal]), metadata: same, coverage: coverage),
            .reload: MapSource(dataset: try MapDataset(features: [water, horizontal, vertical]), metadata: same,
                               coverage: coverage),
            .other: MapSource(dataset: try MapDataset(features: [water, horizontal]), metadata: different,
                              coverage: coverage),
            .overloaded: MapSource(dataset: try MapDataset(features: buildings + [horizontal]), metadata: same,
                                   coverage: coverage),
        ], camera: try MapCamera(center: coordinate(1.289, 103.866), longitudeSpan: 0.03))
    }
}

private struct HostApp {
    let sources: HostSources?
    nonisolated init() { sources = nil }
    nonisolated init(sources: HostSources) { self.sources = sources }
}

@MainActor
private struct HostView {
    let sources: HostSources
    @State private var camera: MapCamera
    @State private var variant = HostSources.Variant.base
    @State private var detail = MapDetail.minimal

    init(sources: HostSources) {
        self.sources = sources
        _camera = State(wrappedValue: sources.camera)
    }
}

extension HostApp: SwiftTUIRuntime.App {
    var body: some Scene {
        WindowGroup("Spec map") {
            if let sources {
                HostView(sources: sources)
            } else {
                Text("Unconfigured")
            }
        }
    }
}

extension HostView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MapView(source: sources.sources[variant], camera: $camera, detail: detail)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Source \(variant.rawValue) · Detail \(detail.rawValue)")
        }
        .onKeyPress { press in
            switch press.key {
            case .character("0"): variant = .base
            case .character("1"): variant = .reload
            case .character("2"): variant = .other
            case .character("3"): variant = .overloaded
            case .character("s"): detail = .source
            case .character("m"): detail = .minimal
            default: return .ignored
            }
            return .handled
        }
    }
}
