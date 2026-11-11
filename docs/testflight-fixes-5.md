# TestFlight fixes 5 (after 7aa7211)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Follow-up to Anthony’s screenshots of a blank band on Routes and a flat cyan heat map (`/workspace/feedback/r4-*`). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

## 1. Routes blank band (rule 6.17(a))

Root cause: after the large-title chrome fix, Routes still used a plain inset-grouped `List` with no `Section` header. UIKit/SwiftUI reserve a default top *content margin* plus the implicit first-section *header height* (`defaultMinListHeaderHeight`) even when no header view is drawn. Together that is about 35–50 pt of empty space between the inline “Routes” title / **+** and the first card. The locked-routes banner was already gated and was not this gap.

Shared helper `View.ghostList()` applies `.listStyle(.insetGrouped)`, `.listSectionSpacing(.compact)`, `.contentMargins(.top, 4, for: .scrollContent)`, and `.environment(\.defaultMinListHeaderHeight, 0)`. It is used on:

- **Routes** (the reported gap)
- **History** (replaces the earlier ad-hoc `.contentMargins(.top, 0)`)
- **Police** (list under the map)
- The new/edit route and start/destination **forms** (same inset-grouped top inset)

Drive and Leave are `ScrollView`s, not lists, so they stay on `ghostChrome` only.

## 2. Drive summary heat map

The previous heat map used fixed absolute mph buckets, and everything 60 mph and up shared one mint/cyan (`SpeedBucket.fast`). On Anthony’s run the turnpike (70–86 mph) and Route 8 (65–70) therefore drew as one flat color.

The scale is now this drive’s own speed range:

- Light 3-point median smoothing on per-segment speeds (a one-sample spike disappears; a sustained step stays).
- 5th and 95th percentiles of the valid smoothed speeds; values outside that range clamp to the ends. A single stoplight at 0 mph does not pull the scale down.
- If p95 − p5 is under about 3 mph, the range is treated as degenerate and every segment uses the mid-ramp color (no divide-by-zero, no fake contrast).
- A 9-bucket Turbo-like ramp (red, orange, yellow, green, cyan, blue, violet) so 65, 70, 78 and 86 on a highway run land on different hues. Adjacent segments that share a bucket still merge into one polyline (iOS 17-safe; no gradient API).
- The legend shows real mph at each end, plus the rounded middle when it is distinct from both ends — not “Slow” / “Fast”.
- A small tortoise marker sits on the slowest sustained stretch (a 3-segment window). No map tap handler (`MapReader` on iOS 17 is easy to get wrong).
- The camera uses `MapCameraPosition.rect` on the polyline’s bounding `MKMapRect` with about 28% padding, so the path no longer runs off the top.

Scaling, percentiles, smoothing, colors, legend labels and the slowest-stretch pick live in `Logic/SpeedHeatmap.swift` and are covered by `SpeedHeatmapTests`.
