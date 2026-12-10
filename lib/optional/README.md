# Optional components for lab 14/14a

These files are intentionally independent of the quest project model. They can
be dropped into the route details screen without importing `RouteSnapshot`,
session, API, or database classes.

## Dependencies

Use the current series requested by the lab:

```yaml
dependencies:
  share_plus: ^13.3.1
  maplibre: ^0.4.1

flutter:
  assets:
    - assets/map/style.json
    - assets/map/routes.json
```

Compatibility checked against pub.dev/package sources on 2026-12-10:

- `maplibre 0.4.1` requires Dart `>=3.13.0`, Flutter `>=3.47.0`.
- `maplibre_native 0.4.1` on Android requires API level 24+ and OpenGL ES 3.0;
  its plugin is built with Java 17 and compileSdk 36.
- `share_plus 13.3.1` requires Dart `>=3.10.0`, Flutter `>=3.38.1`, Java 17,
  Kotlin 2.2.0, Android Gradle Plugin 8.12.1, Gradle wrapper 8.13. Its own
  minimum is Android API 21, but MapLibre raises the app requirement to API 24.
- On iOS MapLibre 0.4 requires iOS 15 and Swift Package Manager; macOS requires
  macOS 14.3.
- Web MapLibre uses MapLibre GL JS v6 and needs WebGL 2. The first real map may
  load MapLibre GL JS/PMTiles from jsDelivr unless the app configures a local
  copy. `RouteMapView(enableWebMap: false)` is therefore the default.

After adding either plugin, fully stop and rebuild the Android app; hot reload
is not enough for plugin registration.

## Widget contracts

### Share

```dart
RouteShareButton(
  routeId: 'market-secrets',
  title: 'Секреты старого рынка',
  district: 'Торговые ряды',
)
```

The platform share text is exactly:

```text
Секреты старого рынка
Торговые ряды
```

No hints, tokens, account data, progress, or checkpoint internals are accepted
by the widget API. The button stores its waiting flag before `await`, clears it
in `finally`, checks `context.mounted`, and is disabled while one platform call
is pending, so a fast double tap cannot open two sheets. `onResult` receives
`ShareResultStatus.success`, `.dismissed`, or `.unavailable`; exceptions are
reported through `onError` and are also shown as a short live-region message on
the same card.

For widget tests, inject `shareInvoker` instead of calling the platform plugin.

### Map

```dart
RouteMapView(
  routeId: 'market-secrets',
  title: 'Секреты старого рынка',
  loadGeoJson: const AssetRouteGeoJsonLoader().call,
)
```

`AssetRouteGeoJsonLoader` reads `assets/map/routes.json`, whose top-level keys
are route IDs and whose values are GeoJSON FeatureCollections. A custom loader
can instead call `GET /api/v1/routes/{id}/map`; return `null` for a geometry
404 and return the response body for a successful FeatureCollection.

The parsed subset is the one from the assignment:

- route line: `geometry.type == 'LineString'`, `properties.kind == 'route'`;
- checkpoint: `geometry.type == 'Point'`, `properties.kind == 'checkpoint'`;
- coordinates are always `[longitude, latitude]`, never `[latitude, longitude]`;
- a route line needs at least two positions;
- duplicate checkpoint IDs are ignored after the first one and reported in a
  visible warning;
- checkpoints with numeric `position` are displayed in that order, with stable
  source-order fallback.

The camera initially uses `CameraUpdate.points` over all route and checkpoint
positions with `maxZoom: 16`. The route is drawn as a white casing plus a
purple line; checkpoints are white circles with a purple stroke. A numbered,
real-text list below the map preserves checkpoint names/order for users who do
not rely on color or cannot use the map canvas.

`SourceAttribution(keepExpanded: true)` is included in `MapLibreMap.children`.
The attribution comes from `assets/map/style.json` and includes OpenFreeMap,
OpenMapTiles, and `© OpenStreetMap contributors`.

## Suggested integration into the existing screen

In `lib/ui/quest_private_screens.dart`, import `../optional/optional.dart` and
place the share action inside the existing route `ListView`, near progress —
not in the narrow app-bar action row. For example, after the progress widget:

```dart
const SizedBox(height: 12),
RouteShareButton(
  routeId: widget.id,
  title: jsonString(snapshot.route, 'title'),
  district: jsonString(snapshot.route, 'district'),
),
```

Add the map as another body child, so the existing `ListView` remains the
large-font scrolling container:

```dart
const SizedBox(height: 16),
RouteMapView(
  routeId: widget.id,
  title: jsonString(snapshot.route, 'title'),
  loadGeoJson: const AssetRouteGeoJsonLoader().call,
),
```

If the host uses a network loader, keep one stable loader instance/method
rather than creating a new closure on every build. A route ID change triggers
a reload; the visible retry action can be used for manual refresh.

## Basemap/style fixture

`assets/map/style.json` is a bundled offline style document. Its vector tiles
are still intentionally online OpenFreeMap tiles; no district tile download is
claimed. The source uses:

```text
https://tiles.openfreemap.org/planet/latest/{z}/{x}/{y}.pbf
```

The editable basemap layer is:

- layer id: `water`
- source-layer: `water`
- property: `paint.fill-color`
- current contrast value: `#90caf9`

For the required before/after comparison, change only that one color value,
fully restart the app, and compare the same camera bounds. Do not change the
source URL or route coordinates for the styling experiment.

## Manual acceptance checks after Flutter SDK is available

1. `flutter pub get`, then static analysis/tests for the host project.
2. Android emulator/device API 24+ with OpenGL ES 3.0; full stop and rebuild.
3. Open Q01/market-secrets, share, verify exactly two text lines, cancel with
   system back, verify same card/progress, open the sheet again.
4. Repeat from a cached card with network off: title/district sharing still
   works; unavailable checkpoint marking remains unchanged.
5. Double-tap share quickly: only one platform sheet appears; after success,
   cancel, or exception the button becomes enabled again.
6. At approximately 200% font size, title, district, progress, share button,
   checkpoint list, and retry/fallback controls remain reachable through the
   existing `ListView` scrolling.
7. TalkBack: the share action is announced once as “Поделиться маршрутом”;
   keyboard Tab reaches it and Enter activates it. There is no extra wrapping
   `Semantics` node around the button.
8. First checkpoint sanity check: `market-gate` is `[39.71630, 47.22260]`
   (`longitude, latitude`), in Rostov-on-Don rather than an impossible swapped
   location.
9. With network available, verify basemap, line, checkpoints, ordered list,
   and visible attribution. Capture before/after frames with identical bounds
   when changing only the water color.
10. Missing geometry: make the loader return `null` or temporarily use a route
    absent from `routes.json`; the card must remain readable and show the
    no-geometry explanation.
11. Basemap unavailable at first open: use airplane mode/a fresh install or a
    test style with an unreachable tile host; the explicit unavailable-basemap
    overlay appears and retry is offered. Geometry/list content remains readable.
12. Network loss after a successful load: already visible tiles may remain;
    not-yet-opened areas are not promised as offline content, and the warning
    must not erase route progress or card text.
13. Web default: the panel honestly says that the interactive implementation
    is not connected automatically and shows the checkpoint list. Enable
    `enableWebMap` only after validating WebGL 2 and the MapLibre GL JS asset
    source in the target browser.

Local verification already performed here without Flutter SDK: both JSON files
parse, market-secrets has five line positions and three unique checkpoints,
and the OpenFreeMap tile URL answered HTTP 200 as `application/vnd.mapbox-vector-tile`.
