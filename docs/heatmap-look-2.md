# Heat map look, second pass (after e9fe8f4)

Written 12 Nov 2026 (America/New_York) by the iOS developer. Follow-up to the smooth-heatmap work in `e9fe8f4`, which is on Anthony’s phone. Chip taps and zoom work. What looked awful — two screenshots, `/workspace/feedback/r7-chip-overlay.png` (stretch 1, Amherst) and `/workspace/feedback/r7-whole-drive.png` (Lorain → Akron, 52.0 mi, 6:45–7:29 AM ET) — was the overlay and the colors: a thick flat periwinkle highlight with blobby ends that hid the heat colors and dimmed the rest to near-invisible; on the whole drive, about 90% of the line was blue/indigo with blotchy cyan and green dashes, low contrast on the dark green map, and nothing green or warmer even though the legend’s mid (65 mph) was labeled as green.

One local commit, pushed to `main` without `[skip ci]`. No schema change. No Codemagic workflow was started.

## Root causes

### 1. Flat periwinkle band and blob caps (selected stretch)

`DriveHeatmap.vertices(from:to:)` correctly sliced the vertices for a chip, but it kept each vertex’s `location` from the **parent run**. For stretch 1 of eight, those locations were about `0…0.125`. `paint()` then forced the first location to 0 and the last to 1, and left the middle stops at 0.02–0.124. `MKGradientPolylineRenderer.setColors` treated that as “the whole ramp happens in the first 12% of the polyline; the remaining 88% is the last color.” Combined with 4.5 pt `.round` caps, the stretch looked like a thick flat band with blobs at both ends.

If `setColors` was skipped (a colors/locations count mismatch), MapKit’s default stroke is system blue — the same periwinkle.

The rest of the drive was dimmed too far (and without a casing), so it went near-invisible against the map.

### 2. Too much blue — not inverted, and not a broken 5–95 scale

Normalization is `(mph - lower) / span`, so slow is 0 (first stop) and fast is 1 (last stop). The 5th–95th percentile scale is also correct: Anthony’s drive is about 46–85 mph, mid 65, average 71. Those are not the bug.

The previous palette was amber → gold → green → teal → blue → indigo, equally spaced. Half of the ramp was already teal/blue/indigo. Highway cruise at 70–80 mph on a 46–85 scale sits at t = 0.62–0.87, which all landed in that cool half. The legend mid at 65 really was green; almost none of a 71 mph commute is at 65, so the *line* was blue. The ramp simply gave too much of its range to blue and indigo.

### 3. Blotchy cyan/green dashes (seams)

Those dashes were not overlapping overlays and not a second focus polyline per piece. There is already one `MKGradientPolylineRenderer` per continuous run, broken only on real GPS holes. The blotches were brief speed jitter passing through a **narrow** green–cyan band on an otherwise blue highway stroke, which read as seams; round caps on short color changes can sharpen that. Parent-run locations on a highlight (see above) could also compress a rainbow into a short dash.

A second, related risk: `setColors` locations must be the cumulative-distance fraction along **this** polyline, 0…1, strictly increasing. Using the parent run’s locations, or forgetting to normalize, is what flattened the highlight. The new path always rebuilds locations from this vertex list’s own distance, then prefers `MKGradientPolylineRenderer.location(atPointIndex:)` so the stops line up with how MapKit measures the line.

## What changed

### Selected stretch

The highlight is still its own overlay, but it keeps the per-point heat gradient. Locations are rebuilt with `SpeedHeatmap.gradientStops(for:)`, which ignores parent-run `location` values and always spans 0…1 along the stretch itself. Width is 4 pt (1 pt wider than the 3 pt base). A soft white halo (about 42% opacity, 2 pt wider, `.butt` caps) outlines it. The rest of the drive is at 38% opacity (casing a little higher, 55%) so it stays readable. No blob caps.

### Readability

A dark casing sits under every run: 2 pt wider than the heat stroke, near-black at 70% opacity, `.round` caps on the single main polyline. The base map uses `MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)` (the two-argument initializer; `emphasisStyle` is get-only) so terrain greens do not compete with the line. iOS 16+, and the app is iOS 17+.

### Palette

Classic high-contrast speed ramp, interpolated in OKLab, same 5–95th percentile scaling, legend from the same `rampColor(normalized:)`:

| Stop | Hex | Role |
|------|-----|------|
| 0 | `#E8501E` | slow, deep red-orange |
| 1 | `#F18C14` | orange |
| 2 | `#F5D220` | yellow |
| 3 | `#3DCC3A` | green |
| 4 | `#1ACFCF` | cyan |
| 5 | `#2B6FFF` | fast, blue (no indigo) |

Hex values live in one place, `SpeedHeatmap.rampHexes`, and the slowest stop is `SpeedHeatmap.slowestStopHex` so switching to true red is a one-line change of that constant (for example to `0xE02020`).

**Red is reserved for police.** Anthony’s standing rule. The slowest stop is `#E8501E` (hue about 15°), visibly more orange than the police colors already in the app: `Theme.warning` / `ColorContrast.warning` `#FF5C73` (pink-red, hue about 352°) and `Theme.reportFill` `#B82433`. Tests require a hue gap above 15° and a clear perceptual distance from both.

On a typical 46–85 mph scale, 65 (mid) is yellow-green, 70 is green, 86 is blue. Hue separation 70 vs 86 is about 90°. Cruise at 71 is green, not indigo.

### Seams

- One casing + one gradient polyline per continuous run. No overlapping pieces, no caps between pieces.
- `gradientStops(for:)` recomputes locations from this list’s cumulative distance, collapses points closer than 0.5 m, and runs them through `sanitizeLocations` (first = 0, last = 1, strictly increasing).
- The renderer prefers `location(atPointIndex:)` when that API returns a sane 0…1 range, otherwise the distance-based locations. A colors/locations count mismatch would skip `setColors` and leave default system blue; `makeHeatRenderer` now falls back to equally spaced stops rather than skip.

## Preview

`tools/render_heatmap_preview.py` ports the same palette stops, OKLab interpolation, 3-point median, 100 m window, and 5–95th percentile scale. It draws a synthetic 52 mi commute (speeds from the mid-30s at the ends, cruise in the 70s, a construction dip to about 52, a fast stretch to 89) on a dark green `#1f3a2a` field, with a dark casing, the legend, and a second panel where stretch 3 is selected (white halo, rest at 38%).

Run (venv, because system pip is PEP 668):

    python3 -m venv /tmp/hm-venv && /tmp/hm-venv/bin/pip install matplotlib numpy
    /tmp/hm-venv/bin/python tools/render_heatmap_preview.py

Writes `/workspace/feedback/heatmap-preview.png`. The PNG is **not** committed. On the last render the scale was p5 = 44.4, mid = 65.0, p95 = 85.6, mean = 70.7 — nearly Anthony’s 46–85 / average 71. The whole-drive line is a smooth S-curve: warm at the ends and at the construction dip, green on the cruise, cyan-blue on the fast stretch, no dash seams; the selected stretch keeps those heat colors with a thin white outline, and the rest is clearly dimmed but still visible.

## Tests

`SpeedHeatmapTests` covers, in addition to the earlier scale / smoothing / window tests:

- `testSlowestStopIsRedOrangeNotPoliceRed` — hex, hue 8–30°, gap vs police reds.
- `testRampStopsHaveDistinctHuesAndMidIsGreen` — adjacent stops more than 15° apart; mid is green-dominant; fast end is blue, not indigo.
- `testNormalizationDirectionSlowIsWarmFastIsBlue` — 45 → 0, 85 → 1, 65 → 0.5; 70 vs 86 clearly separated; 70 stays green (`g > b`).
- `testGradientLocationsUseThisPathNotParentRange` — a full run is 0…1 and strictly increasing; a first-eighth slice still spans 0…1 even though parent `location` is under 0.3.
- `testSanitizeLocationsForcesZeroOneAndMonotonic`.
- `testColorSmoothSigmaIsInTheChosenRange` — σ is 120…150 m (140 m).
- `testColorSmoothKillsFlickerOnANoisyCruise` — ±2–3 mph per-point jitter on a 74 mph cruise is damped under 1 mph; sign changes of the color series are few; the color index does not chatter across a mid threshold.
- `testQuarterMileSlowdownStaysWarmAndCentered` — a 0.25 mi dip stays warm (hue under 80°, t under 0.35), is not flattened to cruise, and its minimum is within 50 m of the true center (no lag).
- `testGradientStopsDedupeUnderFiveMetersAndStayMonotonic` — intermediate points closer than 5 m are dropped with their colors; first and last are kept; locations are 0…1 and strictly increasing. A two-point path shorter than 5 m still keeps both ends.

## Color flicker (after d2fa1f4)

Anthony said the d2fa1f4 preview still looked jagged. A 420 dpi re-render showed clean edges: the jaggedness was the low-dpi preview, where overlapping round-capped `LineCollection` pieces stacked. The real issue was **color flicker** — short alternating green/cyan dashes along the cruise — driven by per-point GPS speed noise of about ±2–3 mph sitting on the green/cyan boundary. `MKGradientPolylineRenderer` would show the same thing on the device. The 100 m rolling average was not enough.

What changed:

- **Color-only smoothing.** After the 3-point median, speed used *for color* is a symmetric Gaussian by midpoint distance, σ = 140 m (3σ radius ≈ 420 m, in the 300–400 m window). Forward plus backward, so there is no lag. A slowdown longer than about 0.2 mi (~320 m) still clearly shows (a 0.25 mi dip to 50 mph bottoms around 59 mph after smoothing, still warm). Timing, ghost stats, stretch chips, and the tortoise slowest-stretch marker are unchanged: they still use their own series, and the tortoise still uses the existing median + 100 m average.
- **Percentiles from the color-smoothed speeds.** The 5th–95th scale is computed on the Gaussian series, so the ramp still spans what is actually painted. After 300–400 m smoothing a 0.25 mi dip is slightly shallower than the raw (or 100 m) values; keeping p5/p95 on those more extreme numbers would leave the dip short of the warm end of the legend.
- **Dedupe.** `gradientStops(for:)` drops intermediate vertices closer than 5 m, together with their colors and mph, and always keeps the first and last points. Locations stay strictly monotonic (first = 0, last = 1) via `sanitizeLocations`. The renderer never sees a zero-length step.
- **Preview.** `tools/render_heatmap_preview.py` renders at 420 dpi (3×). Each run is one continuous path: the casing is a single `plot()`, the heat is a finely subdivided `LineCollection` with butt caps (no overlapping pieces). Dimming blends toward the background (`#1f3a2a`) instead of stacking alpha. The synthetic track includes ±2–3 mph GPS jitter (fixed seed) and a real 0.25 mi slowdown, and it ports the exact Gaussian. Writes `/workspace/feedback/heatmap-preview.png` and a zoomed crop of cruise + slowdown to `/workspace/feedback/heatmap-preview-zoom.png` (neither is committed).

## Compile and device risks

SwiftUI and MapKit still cannot compile on Linux; the Logic tests and the three CI scripts ran here. A compiler’s-eye re-read of `HeatmapRouteMap.swift` and the touched Logic:

- `emphasisStyle: .muted` is passed to the `MKStandardMapConfiguration` initializer (iOS 16+). Setting the property would not compile (it is get-only).
- `location(atPointIndex:)` is iOS 14+.
- Colors are `UIColor(red:green:blue:alpha:)`, not `UIColor(Color)` (iOS 18+ only).
- `.butt` / `.round` `CGLineCap` are fine. Highlight uses `.butt`; the main path uses `.round` only at the true ends of a run.
- `MKPolyline(coordinates:count:)` is built from a `withUnsafeMutableBufferPointer` copy; Apple copies the coords.

Unverified on a device until Anthony opens the new build:

- Muted standard map and the dark casing on real terrain.
- The new ramp on the real 52 mi track (cruise should read green, slowdowns red-orange/yellow, faster stretches cyan-blue; 70 vs 86 should be obviously different).
- Color-only Gaussian on real GPS jitter: cruise should not flicker green/cyan dashes; a slowdown of about 0.2 mi or more should still show as warm.
- Stretch highlight: heat colors along the stretch, thin white halo, 38% dim on the rest, square (not blob) ends.
- `setColors` with `location(atPointIndex:)` on a long GPS polyline (now also with 5 m deduped vertices), and chip-tap vs pan still not fighting the camera.
