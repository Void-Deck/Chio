# MapView

`MapView` draws a themed, north-up map with supplied geometry and overlays.
Use it from [ChioMaps](../README.md) with retained camera and selection bindings.
Use `Chio` for shared styling and `SwiftTUI` for native views.

```swift
MapView(source: source, camera: $camera, selection: $selectedID,
        overlays: overlays, detail: .minimal)
    .mapFills(true)
    .mapLabels(true)
    .onActivate { marker in openedID = marker.id }
    .frame(width: 80, height: 24)
    .style(.default)
```

Pass nil for the source while acquiring data. Selection defaults to a constant
nil binding, overlays to `.empty`, and detail to `.minimal`. Use
`onViewportChange` to observe the drawing allocation (nil in compact fallback).
Tile requests remain an explicit application operation.

Arrows pan, plus/minus zoom, and N/P select and center markers. Return activates
selection and Tab leaves the map. Bindings remain authoritative, including
rejected writes and unknown selected IDs. External selection changes leave the
camera in place.

[MapView.swift](MapView.swift) owns composition and preparation lifetime.
The view shows preparation progress on first load or when source metadata
changes. It keeps the last drawing visible while preparing updates with the
same metadata. If preparation fails, recovery guidance replaces the drawing.
Compact allocations show resize guidance. Drawing is capped at 240 × 100 cells
and includes source attribution.
See the [map decision](../../../Docs/Decisions/GeographicMaps.md) for
preparation, fallback and work limits.

[Interaction tests](../../../Tests/ChioTests/Maps/Presentation/MapViewInteractionTests.swift)
exercise readiness, allocation, bindings, input and focus.
[Overlay tests](../../../Tests/ChioTests/Maps/Presentation/MapOverlayRenderingTests.swift)
cover paint priority and drawing limits.
