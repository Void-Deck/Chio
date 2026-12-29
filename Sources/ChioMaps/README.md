# ChioMaps

ChioMaps provides [MapView](Presentation/README.md), checked geographic values
and explicit APIs for acquiring and storing map data. Add the `ChioMaps`
product and import `ChioMaps`. Shared styling lives in `Chio`.

[MapSource](Domain/MapSource.swift) carries geography, coverage and attribution.
[MapOverlays](Domain/MapOverlays.swift) groups application-supplied markers and
routes. The application calls `MapTileLoader` to acquire tiles and can opt into
persistent storage with `MapTileCache` or supply a read-only `MapTilePack`.
Applications own provider choice, credentials and invocation policy.
Provider archive downloads and PMTiles/MBTiles ingestion are outside the
supported storage formats.

## Bring your own services

ChioMaps includes the implementations below. To use another service, conform a
type to the protocol and call it in the same place.

| To | Conform to | Included |
| --- | --- | --- |
| Find places by name | `MapGeocodingProvider` | `PhotonGeocoder` |
| Name the place at a coordinate | `MapReverseGeocodingProvider` | `PhotonReverseGeocoder` |
| Calculate a route | `MapRoutingProvider` | `OSRMRouter` |
| Turn map data in another format into a `MapSource` | `MapSourceAdapter` | `OpenMapTilesAdapter`, `NormalizedGeoJSONMapAdapter` |

See the decisions for [online acquisition](../../Docs/Decisions/OnlineMaps.md),
[offline packs](../../Docs/Decisions/OfflineTilePacks.md),
[place search](../../Docs/Decisions/PlaceSearch.md) and
[routing](../../Docs/Decisions/Routing.md) for service contracts and limits.
[ChioMapTests](../../Tests/ChioMapTests) covers map models, adapters and example
integration. These tests use controlled inputs. Live provider availability and
terminal/SSH latency require separate checks.
