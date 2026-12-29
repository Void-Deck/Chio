import Chio
#if canImport(ChioMaps)
import ChioMaps
#endif
import Foundation
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addMaps() throws {
        let surfaces = [(60, 20), (100, 30), (240, 102)].map { (id: "map-\($0)x\($1)", width: $0, height: $1) }
        #if CHIO_PERF_MISSING_MapView
        skip("MapView", scenarioIDs: surfaces.map(\.id))
        #else
        guard let url = URL(string: "https://example.invalid/chio-perf") else {
            throw PerfError.missingContent("synthetic map source", [])
        }
        let metadata = try MapSourceMetadata(attribution: "Synthetic map", license: "Synthetic",
                                             licenseURL: url, sourceURL: url, sourceRevision: "1")
        let camera = try MapCamera(center: MapCoordinate(latitude: 0, longitude: 0), longitudeSpan: 4)
        let features = try (0..<200).map { index in
            let latitude = Double(index % 25 - 12) / 12
            let longitude = Double(index / 25 - 4) * 0.4
            let line = try MapPolyline(coordinates: [
                MapCoordinate(latitude: latitude, longitude: longitude),
                MapCoordinate(latitude: latitude + 0.08, longitude: longitude + 0.22),
            ])
            return try MapFeature(id: "road-\(index)", kind: .primaryRoad, geometry: .polyline(line))
        }
        let dataset = try MapDataset(features: features)
        let source = MapSource(dataset: dataset, metadata: metadata, coverage: .worldwide)
        for (id, width, height) in surfaces {
            scenarios.append(PerfScenario(id, covers: ["MapView"],
                                          width: width, height: height, keys: [KeyPress(.arrowRight)],
                                          interaction: "Right pan to completed drawing", waitsFor: containsBrailleDrawing,
                                          waitsForUpdate: { before, after in
                                              containsBrailleDrawing(after) && before.dropLast(2) != after.dropLast(2)
                                          }) {
                MapScene(source: source, initialCamera: camera).style(.default)
            })
        }
        #endif
    }

}

#if !CHIO_PERF_MISSING_MapView
private struct MapScene: View {
    let source: MapSource
    @State private var camera: MapCamera

    init(source: MapSource, initialCamera: MapCamera) {
        self.source = source
        _camera = State(initialValue: initialCamera)
    }

    var body: some View {
        MapView(source: source, camera: $camera)
    }
}
#endif
