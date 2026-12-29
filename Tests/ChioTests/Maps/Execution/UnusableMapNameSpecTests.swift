@testable import Chio
@testable import ChioMaps
import Foundation
import Testing

/// Spec tests for map tiles in which a place has a name Chio cannot show.
///
/// Each tile holds a named road and a park across its middle, and a second road
/// in a far corner. A load asks only for the middle.
struct UnusableMapNameSpecTests {
    // Ninety characters, 270 UTF-8 bytes.
    private static let longParkName =
        "อุทยานแห่งชาติแก่งกระจานและเขตรักษาพันธุ์สัตว์ป่าแม่น้ำภาชีกับพื้นที่อนุรักษ์ต้นน้ำราชบุรี"
    private static let unusableNames = [longParkName, String(repeating: "a", count: 257),
                                        "Lumphini\nPark", "Lumphini\u{0}Park", "Lumphini\u{1F}Park", "Lumphini\u{7F}Park"]

    @Test("A place with an unusable name keeps its shape and loses only its name", arguments: unusableNames)
    func adaptedTile(unusableName: String) throws {
        let adapter = OpenMapTilesAdapter(tile: try tile(), metadata: try metadata())
        let unnamed = try adapter.adapt(tileData(parkName: "", cornerRoadName: ""))
        #expect(unnamed.dataset.features.count == 3)

        let source = try adapter.adapt(tileData(parkName: unusableName, cornerRoadName: unusableName))
        #expect(source == unnamed)
        #expect(source.dataset.features.map(\.name).sorted() == ["", "", "Phetkasem Road"])
    }

    @Test("The online loader, given fixture bytes, and a pack show the map around an unusable name, on or off screen", arguments: unusableNames)
    func loadedTile(unusableName: String) async throws {
        let namedTile = tileData(parkName: unusableName, cornerRoadName: unusableName)
        let unnamedTile = tileData(parkName: "", cornerRoadName: "")
        let expectedOnline = try await onlineLoad(unnamedTile)
        let expectedPack = try await packLoad(unnamedTile)
        #expect(Set(expectedOnline.dataset.features.map(\.kind)) == [.primaryRoad, .park])

        #expect(try await onlineLoad(namedTile) == expectedOnline)
        #expect(try await packLoad(namedTile) == expectedPack)
    }

    @Test("A name is kept at exactly 256 bytes, and with characters outside the rejected range", arguments: [
        String(repeating: "ก", count: 85) + "a",
        "Lumphini\u{85}Park",
    ])
    func usableName(name: String) throws {
        let source = try OpenMapTilesAdapter(tile: tile(), metadata: metadata())
            .adapt(tileData(parkName: name, cornerRoadName: ""))

        #expect(source.dataset.features.filter { $0.kind == .park }.map(\.name) == [name])
    }

    @Test("An unusable name does not excuse a broken shape", arguments: unusableNames)
    func brokenShape(unusableName: String) throws {
        // The park's outline is never closed.
        let data = tileData(parkName: unusableName, cornerRoadName: "",
                            parkOutline: [9, 3800, 3800, 26, 600, 0, 0, 600, 599, 0])

        #expect(throws: OpenMapTilesAdapter.ValidationError.invalidGeometry) {
            try OpenMapTilesAdapter(tile: tile(), metadata: metadata()).adapt(data)
        }
    }

    @Test("Applications still cannot build or decode a feature with an unusable name", arguments: unusableNames)
    func applicationFeature(unusableName: String) throws {
        let road = try MapGeometry.polyline(MapPolyline(coordinates: [
            MapCoordinate(latitude: 12.8, longitude: 99.6), MapCoordinate(latitude: 12.9, longitude: 99.7),
        ]))
        #expect(throws: MapValidationError.invalidIdentity) {
            try MapFeature(id: "road", kind: .road, name: unusableName, geometry: road)
        }

        let saved = try JSONEncoder().encode(MapFeature(id: "road", kind: .road, name: "Phetkasem Road", geometry: road))
        var fields = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        fields["name"] = unusableName
        let edited = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: MapValidationError.invalidIdentity) {
            try JSONDecoder().decode(MapFeature.self, from: edited)
        }
    }

    /// Loads through the online loader with `data` in place of a server's reply. No HTTP request is made.
    private func onlineLoad(_ data: Data) async throws -> MapSource {
        let source = try OpenMapTilesSource(template: "https://example.test/{z}/{x}/{y}.pbf", zoomRange: 14...14,
                                            metadata: metadata())
        let loader = MapTileLoader(source: source, transport: { _, _ in
            MapHTTPClient.Response(data: data, headers: [:])
        })
        return try await loader.load(middleOfTile()).source
    }

    private func packLoad(_ data: Data) async throws -> MapSource {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("chio-unusable-name-\(UUID().uuidString).chiomap")
        defer { try? FileManager.default.removeItem(at: file) }
        let bounds = try MapCoverage.Bounds(southwest: tile().coordinate(x: 1000, y: 3000, extent: 4096),
                                            northeast: tile().coordinate(x: 3000, y: 1000, extent: 4096))
        let plan = try MapTilePackPlan(bounds: bounds, zoomRange: 14...14)
        let pack = try await MapTilePack.create(at: file, plan: plan, metadata: metadata()) { _ in data }
        let source = try await MapTileLoader(pack: pack).load(middleOfTile()).source
        await pack.close()
        return source
    }

    private func tile() throws -> MapTileCoordinate {
        try MapTileCoordinate(zoom: 14, x: 12919, y: 8133)
    }

    /// A view a quarter of a tile wide, centred on the tile.
    private func middleOfTile() throws -> MapTileRequest {
        try MapTileRequest(
            camera: MapCamera(center: tile().coordinate(x: 2048, y: 2048, extent: 4096),
                              longitudeSpan: 360 / Double(1 << 14) / 4),
            viewport: MapViewport(columns: 100, rows: 50))
    }

    private func metadata() throws -> MapSourceMetadata {
        let url = try #require(URL(string: "https://example.test"))
        return try MapSourceMetadata(attribution: "Test tiles", license: "Fixture", licenseURL: url,
                                     sourceURL: url, sourceRevision: "fixture")
    }

    /// A vector tile in the OpenMapTiles layout. Shapes are MVT geometry commands.
    private func tileData(parkName: String, cornerRoadName: String,
                          parkOutline: [Int] = [9, 3800, 3800, 26, 600, 0, 0, 600, 599, 0, 15]) -> Data {
        func varint(_ number: Int) -> [UInt8] {
            number < 128 ? [UInt8(number)] : [UInt8(number & 127) | 128] + varint(number >> 7)
        }
        func field(_ number: Int, _ body: [UInt8]) -> [UInt8] {
            varint(number << 3 | 2) + varint(body.count) + body
        }
        func layer(_ name: String, geometryType: UInt8, features: [(name: String, commands: [Int])]) -> [UInt8] {
            let keys = field(3, Array("class".utf8)) + field(3, Array("name".utf8))
            let values = (["primary"] + features.map(\.name)).flatMap { field(4, field(1, Array($0.utf8))) }
            let records = features.enumerated().flatMap { index, feature in
                // Tags pair a key with a value: class is primary, name is this feature's own.
                let tags = field(2, [0, 0, 1, UInt8(index + 1)])
                return field(2, tags + [0x18, geometryType] + field(4, feature.commands.flatMap(varint)))
            }
            // The two literal runs are the layer version, 2, and its extent, 4096.
            return field(3, [0x78, 2] + field(1, Array(name.utf8)) + [0x28, 0x80, 0x20] + keys + values + records)
        }
        let roads = layer("transportation", geometryType: 2, features: [
            (name: "Phetkasem Road", commands: [9, 3800, 4096, 10, 600, 0]),
            (name: cornerRoadName, commands: [9, 0, 0, 10, 2, 2]),
        ])
        return Data(roads + layer("park", geometryType: 3, features: [(name: parkName, commands: parkOutline)]))
    }
}
