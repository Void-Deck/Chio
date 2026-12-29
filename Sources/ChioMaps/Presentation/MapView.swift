import Chio
import Foundation
import SwiftTUIViews

/// A themed, north-up map with application-owned source, camera and marker selection.
///
/// Arrow keys pan; +/− zoom. N/P select the next/previous marker and centre it.
/// Return activates the selected marker. Tab leaves the map through native focus.
/// External camera and selection bindings remain authoritative, including unknown
/// selected IDs. External selection changes never move the camera implicitly.
/// Source loading and route calculation belong to the application.
@MainActor
public struct MapView {
    private let source: MapSource?
    private let camera: Binding<MapCamera>
    private let selection: Binding<String?>
    private let overlays: MapOverlays
    private let detail: MapDetail
    private let showsFills: Bool
    private let showsLabels: Bool
    private let activation: @MainActor (MapMarker) -> Void
    private let viewportChange: @MainActor (MapViewport?) -> Void
    private let prepare: @MainActor (MapPreparationWorker, MapPreparationRequest) async throws -> PreparedMapDrawing
    @Environment(\.chioStyle) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool
    @State private var worker: MapPreparationWorker?
    @State private var completion: Completion?

    public init(source: MapSource, camera: Binding<MapCamera>, selection: Binding<String?> = .constant(nil),
                overlays: MapOverlays = .empty, detail: MapDetail = .minimal) {
        self.init(source: Optional(source), camera: camera, selection: selection, overlays: overlays, detail: detail)
    }

    /// A nil source means no geographic data has been loaded. Allocation, native
    /// focus, camera controls and marker selection remain available while the
    /// application acquires a source or presents its own loading/error status.
    public init(source: MapSource?, camera: Binding<MapCamera>, selection: Binding<String?> = .constant(nil),
                overlays: MapOverlays = .empty, detail: MapDetail = .minimal) {
        self.init(source: source, camera: camera, selection: selection, overlays: overlays,
                  detail: detail, prepare: { try await $0.prepare($1) })
    }

    init(source: MapSource?, camera: Binding<MapCamera>, selection: Binding<String?> = .constant(nil),
         overlays: MapOverlays = .empty, detail: MapDetail,
         prepare: @escaping @MainActor (MapPreparationWorker, MapPreparationRequest) async throws -> PreparedMapDrawing) {
        self.source = source
        self.camera = camera
        self.selection = selection
        self.overlays = overlays
        self.detail = detail
        showsFills = true
        showsLabels = true
        activation = { _ in }
        viewportChange = { _ in }
        self.prepare = prepare
    }

    private init(copying value: Self, showsFills: Bool? = nil, showsLabels: Bool? = nil,
                 activation: (@MainActor (MapMarker) -> Void)? = nil,
                 viewportChange: (@MainActor (MapViewport?) -> Void)? = nil) {
        source = value.source
        camera = value.camera
        selection = value.selection
        overlays = value.overlays
        detail = value.detail
        self.showsFills = showsFills ?? value.showsFills
        self.showsLabels = showsLabels ?? value.showsLabels
        self.activation = activation ?? value.activation
        self.viewportChange = viewportChange ?? value.viewportChange
        prepare = value.prepare
        _theme = value._theme
        _isEnabled = value._isEnabled
        _isFocused = value._isFocused
        _worker = value._worker
        _completion = value._completion
    }

    /// Shows or hides polygon fills; route and geographic outlines remain visible.
    public func mapFills(_ visible: Bool) -> Self { MapView(copying: self, showsFills: visible) }

    /// Shows background, route and unselected-marker labels. Selected-marker labels remain enabled.
    public func mapLabels(_ visible: Bool) -> Self { MapView(copying: self, showsLabels: visible) }

    /// Activation is explicit; merely selecting or replacing a source never calls it.
    public func onActivate(_ action: @escaping @MainActor (MapMarker) -> Void) -> Self {
        MapView(copying: self, activation: action)
    }

    /// Reports the actual drawing allocation after layout, including its initial value.
    /// Nil means the compact fallback is visible. Pair a viewport with the current
    /// camera when explicitly requesting online tiles; observing never fetches data.
    public func onViewportChange(_ action: @escaping @MainActor (MapViewport?) -> Void) -> Self {
        MapView(copying: self, viewportChange: action)
    }

    private func coverageNotice(camera: MapCamera, viewport: MapViewport?) -> String {
        guard let source else { return "" }
        let isCovered: Bool
        let unavailable: String
        switch source.coverage {
        case .tiled(let coverage):
            isCovered = viewport.map { coverage.covers(MapTileRequest(camera: camera, viewport: $0)) } ?? true
            unavailable = "Outside loaded coverage"
        case .worldwide, .boundedOfflineExtract:
            isCovered = source.coverage.contains(camera.center)
            unavailable = "Outside offline coverage"
        }
        return isCovered
            ? "\(source.metadata.license) · \((source.metadata.attributionURL ?? source.metadata.licenseURL).absoluteString)"
            : "\(unavailable) · \(source.metadata.license)"
    }

    private struct Preparation: Equatable {
        let metadata: MapSourceMetadata
        let request: MapPreparationRequest
    }

    private struct Completion {
        let preparation: Preparation
        let result: Result<PreparedMapDrawing, MapValidationError>

        var drawnRequest: MapPreparationRequest? {
            switch result {
            case .success: preparation.request
            case .failure: nil
            }
        }
    }

    private func cameraSummary(_ camera: MapCamera) -> String {
        String(format: "Center latitude %.4f, longitude %.4f, span %.4f degrees",
               camera.center.latitude, camera.center.longitude, camera.longitudeSpan)
    }

    private func select(_ marker: MapMarker) {
        guard isEnabled else { return }
        selection.wrappedValue = marker.id
        // An application may reject a write. Do not pan to a rejected selection.
        guard selection.wrappedValue == marker.id else { return }
        do {
            let coordinate = try MapCoordinate(latitude: min(MapLimits.mercatorLatitude,
                                                 max(-MapLimits.mercatorLatitude, marker.coordinate.latitude)),
                                                 longitude: marker.coordinate.longitude)
            camera.wrappedValue = try MapCamera(center: coordinate, longitudeSpan: camera.wrappedValue.longitudeSpan)
        } catch { return }
    }

    private func stepMarker(_ direction: Int) {
        guard !overlays.markers.isEmpty else { return }
        let index: Int
        if let current = overlays.markers.firstIndex(where: { $0.id == selection.wrappedValue }) {
            index = (current + direction + overlays.markers.count) % overlays.markers.count
        } else {
            index = direction > 0 ? 0 : overlays.markers.count - 1
        }
        select(overlays.markers[index])
    }

    private func handle(_ press: KeyPress) -> KeyPressResult {
        guard isEnabled, press.modifiers.isEmpty else { return .ignored }
        // Bindings are read for each event, not captured at the preceding frame.
        switch press.key {
        case .arrowLeft:
            do { camera.wrappedValue = try camera.wrappedValue.panned(longitudeFraction: -0.12, latitudeFraction: 0) } catch { return .ignored }
        case .arrowRight:
            do { camera.wrappedValue = try camera.wrappedValue.panned(longitudeFraction: 0.12, latitudeFraction: 0) } catch { return .ignored }
        case .arrowUp:
            do { camera.wrappedValue = try camera.wrappedValue.panned(longitudeFraction: 0, latitudeFraction: 0.12) } catch { return .ignored }
        case .arrowDown:
            do { camera.wrappedValue = try camera.wrappedValue.panned(longitudeFraction: 0, latitudeFraction: -0.12) } catch { return .ignored }
        case .character("+"), .character("="):
            do { camera.wrappedValue = try camera.wrappedValue.zoomed(by: 1 / 0.7) } catch { return .ignored }
        case .character("-"):
            do { camera.wrappedValue = try camera.wrappedValue.zoomed(by: 0.7) } catch { return .ignored }
        case .character("n"): stepMarker(1)
        case .character("p"): stepMarker(-1)
        case .return:
            guard let marker = overlays.markers.first(where: { $0.id == selection.wrappedValue }) else { return .ignored }
            activation(marker)
        default: return .ignored
        }
        return .handled
    }

    @ViewBuilder
    private func drawing(_ prepared: PreparedMapDrawing, request: MapPreparationRequest) -> some View {
        let viewport = request.viewport
        let markers = MapMarkerPlacement(markers: overlays.markers, selection: selection.wrappedValue,
                                         camera: request.camera, viewport: viewport, showsLabels: showsLabels)
        let routeNames = MapLabels(candidates: prepared.routeLabels, columns: viewport.columns, rows: viewport.rows,
                                   enabled: showsLabels, detail: request.detail, reserved: markers.reservations)
        let names = MapLabels(candidates: prepared.map.labels, columns: viewport.columns, rows: viewport.rows,
                              enabled: showsLabels, detail: request.detail, reserved: markers.reservations + routeNames.labels)
        ZStack(alignment: .topLeading) {
            Canvas(MapDrawing(prepared: prepared, colors: theme.colors,
                              waterColor: theme.map.water,
                              parkColor: theme.map.park, markers: markers.markers), grid: .braille2x4)
            ForEach(names.labels, id: \.id) { label in
                Text(verbatim: label.text).lineLimit(1).foregroundStyle(theme.colors.foreground)
                    .background(theme.colors.surface)
                    .frame(width: label.width, height: 1, alignment: .leading).clipped()
                    .offset(x: label.column, y: label.row)
            }
            ForEach(routeNames.labels, id: \.id) { label in
                Text(verbatim: label.text).lineLimit(1).foregroundStyle(theme.colors.accent)
                    .background(theme.colors.surface)
                    .frame(width: label.width, height: 1, alignment: .leading).clipped()
                    .offset(x: label.column, y: label.row)
            }
            ForEach(markers.labels, id: \.id) { label in
                Text(verbatim: label.text).lineLimit(1)
                    .foregroundStyle(label.id == selection.wrappedValue ? theme.colors.warning : theme.colors.foreground)
                    .background(theme.colors.surface)
                    .frame(width: label.width, height: 1, alignment: .leading).clipped()
                    .offset(x: label.column, y: label.row)
            }
            ForEach(markers.markers, id: \.value.id) { marker in
                Canvas(marker, grid: .braille2x4)
                    .foregroundStyle(marker.isSelected ? theme.colors.warning : theme.colors.foreground)
                    .frame(width: marker.glyph.width, height: marker.glyph.height)
                    .offset(x: marker.origin.x, y: marker.origin.y)
                    .onTapGesture { select(marker.value); isFocused = true }
                    .accessibilityLabel(marker.value.title.isEmpty ? marker.value.id : marker.value.title)
            }
        }
        .frame(width: viewport.columns, height: viewport.rows, alignment: .topLeading)
        .clipped()
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).bold().foregroundStyle(theme.colors.accent)
            if let marker = overlays.markers.first(where: { $0.id == selection.wrappedValue }) {
                Text(marker.title.isEmpty ? marker.id : marker.title)
            }
            Text(detail).foregroundStyle(theme.colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .clipped()
    }

    @ViewBuilder
    private func content(_ displayed: Completion?, isCompact: Bool) -> some View {
        if isCompact {
            message("More room for the map", detail: "Camera and selection retained · Resize to continue")
        } else if source == nil {
            message("No map source loaded", detail: "Pan and zoom remain available")
        } else if let displayed {
            switch displayed.result {
            case .success(let prepared): drawing(prepared, request: displayed.preparation.request)
            case .failure:
                message("Too much map detail", detail: "Try another scale, lower detail, or turn off fills.")
            }
        } else {
            message("Preparing map…", detail: "Pan and zoom remain available")
        }
    }
}

extension MapView: View {
    public var body: some View {
        GeometryReader { geometry in
            let current = camera.wrappedValue
            let viewport = MapViewport.fitting(width: geometry.size.width, height: geometry.size.height,
                cellAspectRatio: geometry.cellPixelMetrics.aspectRatio, camera: current)
            let preparation = source.flatMap { source in
                viewport.map { viewport in
                    Preparation(metadata: source.metadata, request: MapPreparationRequest(dataset: source.dataset,
                        camera: current, viewport: viewport, detail: detail, routes: overlays.routes, fills: showsFills))
                }
            }
            let displayed: Completion? = if let preparation, let completion,
                                             completion.preparation.metadata == preparation.metadata {
                completion
            } else {
                nil
            }
            let drawnRequest = displayed?.drawnRequest
            VStack(alignment: .leading, spacing: 0) {
                content(displayed, isCompact: viewport == nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .clipped()
                HStack(spacing: 1) {
                    Text(isFocused ? "›" : " ").foregroundStyle(theme.colors.accent)
                    Text(source?.metadata.attribution ?? "").foregroundStyle(theme.colors.mutedText)
                }.frame(height: 1, alignment: .leading).clipped()
                Text(coverageNotice(camera: drawnRequest?.camera ?? current,
                                    viewport: drawnRequest?.viewport ?? viewport))
                    .foregroundStyle(theme.colors.mutedText).frame(height: 1, alignment: .leading).clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .onChange(of: viewport, initial: true) { _, value in viewportChange(value) }
            .onChange(of: source?.metadata) { _, metadata in
                if let metadata, let completion, completion.preparation.metadata != metadata {
                    self.completion = nil
                }
            }
            .task(id: preparation) {
                guard let preparation else { return }
                let request = preparation.request
                // Construct resources after mounting, so separate mounts own separate workers.
                let owner: MapPreparationWorker
                if let worker { owner = worker } else {
                    owner = MapPreparationWorker()
                    worker = owner
                }
                do {
                    let prepared = try await prepare(owner, request)
                    guard !Task.isCancelled, camera.wrappedValue == request.camera else { return }
                    completion = Completion(preparation: preparation, result: .success(prepared))
                } catch is CancellationError {
                    // Cancelled requests never replace a newer completion.
                } catch {
                    guard !Task.isCancelled, camera.wrappedValue == request.camera else { return }
                    completion = Completion(preparation: preparation,
                                            result: .failure(error as? MapValidationError ?? .budgetExceeded))
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(perform: handle)
            .accessibilityLabel("Map\(overlays.markers.first(where: { $0.id == selection.wrappedValue }).map { ", selected \($0.title.isEmpty ? $0.id : $0.title)" } ?? "")")
            .accessibilityProperties(AccessibilityProperties(valueDescription: drawnRequest.map { cameraSummary($0.camera) }))
            .accessibilityHint("Arrows pan, plus and minus zoom, n and p select places, Return opens, Tab leaves the map")
        }
        .background(theme.colors.surface)
        .foregroundStyle(theme.colors.foreground)
    }
}
