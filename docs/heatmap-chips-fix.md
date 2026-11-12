# Heat map, stretch chips, and summary layout (after 027ef88)

Written 12 Nov 2026 (America/New_York) by the iOS developer. Follow-up to Anthony’s TestFlight drive of 12 Nov, 6:45–7:29 AM ET (52.0 mi, screenshot `/workspace/feedback/r6-gradient-stretches.jpg`). The heat map held long flat orange stretches then jumped to cyan and purple, the line was thick and blocky, the map clipped the 52 mi path, stretch chips did nothing useful when tapped (and sometimes made the map blink), and there was blank space under **Don't count this run**. One local commit, pushed to `main` without `[skip ci]`. No Codemagic workflow was started. No schema change.

Look follow-up (same day, after `e9fe8f4` was on Anthony’s phone): chip zoom worked, but the selected stretch was a flat periwinkle band with blobby ends, and the whole-drive line was about 90% blue with blotchy cyan/green dashes. Palette, casing, muted map, highlight, and location normalization are in `docs/heatmap-look-2.md`.

## 1. Smooth heat map

The 5th–95th percentile scale and real-mph legend stay. What looked clunky:

- The **0.25 mi** distance-weighted rolling average (about 400 m) flattened real highway variation into long plateaus. Adjacent pieces then **merged** into one constant-color `MapPolyline` whenever RGB stayed within `0.012`, so miles of 50–60 mph became a single orange bar, then a hard jump to cyan or purple.
- The ramp was a 7-stop Turbo-like sRGB lerp (red → violet) with a dirty yellow→green jump. Red at the slow end also sits next to the police color.
- The stroke was 5 pt with default (square) caps, so seams showed. The camera used SwiftUI `MapCameraPosition.rect`, which often fitted before the map had a size and left the ends of a long drive off-screen.

What changed, in `Logic/SpeedHeatmap.swift` and a new `Views/HeatmapRouteMap.swift`:

- **Smoothing.** The 3-point median stays (it still kills a single-sample spike). The rolling window is **100 m**. A 160 m dip that a quarter-mile window nearly erased is still visible. GPS jitter is still damped.
- **Sampling.** After smoothing, color is taken per GPS point, with intermediate vertices inserted so no piece is longer than 80 m (and chatter closer than 12 m is collapsed). A nil-speed hole starts a new run, so the line is not drawn across a gap.
- **Palette.** A sequential amber → gold → green → teal → blue → indigo ramp, interpolated in **OKLab** so steps are perceptually even. Amber, not police red. `rampColor(normalized:)` is the single source; the legend is a 24-stop `LinearGradient` of the same function, not a 6-stop sRGB bar.
- **Drawing.** The summary map is a stable `UIViewRepresentable` `MKMapView` with one `MKGradientPolylineRenderer` per run (true along-path gradient, 3 pt, round caps and joins). Many short SwiftUI `MapPolyline`s were the limit — they looked stepped, and rebuilding them on a state change is what made the map blink.
- **Fit.** On load, the map calls `setVisibleMapRect(_:edgePadding:animated:)` for the whole path, after the view has a real size (deferred from the first layout). About 16% geographic padding plus 36–48 pt edge insets keep the ends on screen.

The tortoise slowest-stretch marker is unchanged. The always-on thick amber “worst stretch” overlay is gone — it fought the heat colors; tapping that stretch’s chip now highlights it.

## 2. Stretch chips highlight and zoom

Tapping a chip did only `selectedStretch = stretch.index`, which updated the readout and the chip border. The map did not move. A SwiftUI `Map` whose camera was `.rect(...)` also re-fitted when the chip border or readout nudged the layout, which is the blink.

Tapping a chip now:

- Focuses that stretch: the rest of the heat map dims (renderer alpha, the base overlay is **not** removed), and the stretch is drawn again at full opacity, slightly thicker, with the same per-point colors.
- Zooms to the stretch’s `TrackSpan` bounds (distance range → interpolated coordinates → `GeoBounds`, padded, with a minimum span so a short chip is still readable).
- Tapping the same chip again, or **Whole drive** (a 44 pt capsule on the map, only while a stretch is focused), restores the full path and the full-drive camera.

The map view’s identity is stable: no `.id()`, and the `MKMapView` is not recreated. Path overlays are only replaced when the track itself changes (a signature of vertex counts and end colors). Camera updates are keyed on `HeatmapCameraRequest.id`, so a SwiftUI refresh does not re-fit or fight a pan. The “Whole drive” button is always in the tree (opacity / hit-testing) so focusing a chip does not change the representable’s siblings. The readout keeps a reserved height so the map’s frame does not jump.

`TrackDistanceProfile.span(from:to:)` and `GeoBounds` are pure Foundation, compiled by the Linux package.

## 3. Rule 6.17 (blank space under Don't count this run)

The summary `VStack` used `.frame(maxHeight: .infinity, alignment: .top)`. When the map’s flexible height was not actually claimed, leftover space sat under **Don't count this run**. The `VStack` now fills the screen with default alignment, the map still has `maxHeight: .infinity` and `minHeight: 160`, spacing is 8, and vertical padding is tighter. The override action stays last, above the home indicator (or the tab bar, when the same view is pushed from History). The screen still does not scroll. “Whole drive” sits on the map, so it does not steal a row from the chips.

## Tests and files

`SpeedHeatmapTests`: OKLab round-trip and midpoint; the ramp’s adjacent 4% steps stay small and roughly even; legend swatches match `rampColor`; a 160 m dip survives a 100 m window and is flattened more by a quarter-mile window; 150 m GPS steps gain intermediate vertices and a mid-path chip slice interpolates its ends; a nil-speed hole starts a new run. `GhostComparisonTests`: a 500–1,000 m span maps to the right sample indices, interpolated coordinates, a containing bounds, and a padded camera box; a comparison chip’s map points match that span. `DriveTrackTests` now checks a constant-speed path is one run and a step changes color, instead of 9-bucket merging.

Touched: `Logic/SpeedHeatmap.swift`, `Logic/GeoMath.swift` (`GeoBounds`), `Logic/GhostComparison.swift` (`TrackSpan`), `Views/HeatmapRouteMap.swift` (new), `Views/DriveDetailView.swift`, `docs/device-walkthrough.md`, this file. `python3 tools/generate_xcodeproj.py` was run so the new view is in the Xcode project.

## Compile risks (Linux cannot type-check SwiftUI or MapKit)

Re-read every touched view before push for imports, argument order, optionals, and type-check complexity:

- `HeatmapRouteMap` / `HeatmapMapRepresentable` import Foundation, SwiftUI, MapKit, and UIKit. The representable’s `UIViewType` is a small `MKMapView` subclass. `MKGradientPolylineRenderer(polyline:)` + `setColors(_:locations:)` is iOS 14+; locations are forced monotonic in `0...1`. `MKPolyline(coordinates:count:)` is filled through `withUnsafeMutableBufferPointer`. Closures (`onTap`, `onCameraChange`, `onWholeDrive`) are not used as `Equatable` identity. The coordinator stores path and highlight overlays and only replaces them when a signature changes; `rendererFor` reuses the same renderer instances. Camera application is deferred until `bounds` is non-zero and is not re-applied on a later size change unless the request `id` changed. `UIColor(Color)` (iOS 18) is not used — pin tints are raw RGB. Annotation views are `MKMarkerAnnotationView`. This path is unverified on a device until a TestFlight build: gradient quality at 52 mi, pin layout, tap-vs-pan while placing a segment, and the first-layout camera fit.
- `DriveDetailView` no longer uses SwiftUI `Map`, `MapContentBuilder`, `MapProxy`, or `SpatialTapGesture`. Map arguments are precomputed `@State` (`heatmap.runs`, `mapPins`, `highlightVertices`, `cameraRequest`). `focusedStretch` is `Int?`. The name alert is still a separate `showingNameAlert` flag. `GeoPoint?` is explicit on the VoiceOver camera-center path. `SavedSegment` is still constructed with `(name:start:end:sourceRouteID:)`. Segment placement taps go through the representable’s `UITapGestureRecognizer` (enabled only while placing) and the same `SegmentPlacement.handleTap` path.
