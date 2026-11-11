# Drive comparison 1 (after b0418a6)

Written 11 Nov 2026 (America/New_York) by the iOS developer. First stretch-by-stretch comparison of a saved drive against the route’s ghost, shown on the after-drive summary and History detail (`DriveDetailView`). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

The summary is still a single non-scrolling `VStack` on a 6.1" phone at the default text size (rule 6.17): the map flexes (`minHeight` 160), the chip row is 44 pt tall, and the selected-stretch readout is one wrapping line. Nothing essential was removed. Chips cap Dynamic Type at `xLarge` so eight of them still fit a 390 pt width; the readout can wrap and the map shrinks.

## What it does

- Splits the shared path into **4–8 equal-distance stretches** (`GhostComparison.stretchCount`: about 800 m per chip, clamped). A shared length under 800 m is treated as too short.
- Aligns the two tracks by **meters along each path**, not by clock time. Elapsed time at a distance mark is linearly interpolated between GPS samples (`TrackDistanceProfile`). Comparison uses the **shorter** of the two lengths so extra GPS wiggle on the longer run is not smeared across every chip as a fake “behind”.
- Each chip shows a signed delta (`TimeUtils.signedDeltaString`). Ahead is `Theme.good`; behind is `Theme.behind` (amber); red stays for police. Deltas under half a second are “even” (`GhostDeltaStyle`, shown as `0:00`) and cannot be the highlighted loser.
- Tapping a chip (44 pt tall, VoiceOver label and hint) updates the readout, for example “Stretch 3 · +0:22 behind ghost”. The worst-losing stretch (largest positive delta) is selected by default and drawn as a thicker amber polyline on the map.
- A new ghost is compared against the **previous** ghost (the next-best countable run). A first ghost, a missing ghost track, or a degenerate path does not show a blank chip row: the standing line already says “This is your ghost.”, or a single short line says “No ghost to compare yet.” / “Not enough route to compare stretches.” (the existing “No route map for this drive.” covers an empty track).
- Stationary samples are dropped when building the distance profile (GPS noise); dwell time stays in the next moving step. Missing speed values are fine — alignment never uses speed. Not-counted runs still compare if a ghost path exists.

Logic lives in `GhostLane/Logic/GhostComparison.swift` (pure Foundation, compiled by the Linux package). Tests: `GhostLaneTests/GhostComparisonTests.swift`.

## Calls for Anthony

None needed to ship this first version. Optional follow-ups if he wants them later:

- Turn- or speed-break splits instead of equal distance (left aside because GPS noise makes “natural” breaks jumpy).
- Path matching that snaps both tracks to the same road sequence (a long detour can shift later equal-distance stretches).
- Hiding the stretch row on a new ghost, so it only appears when he did not beat the ghost.
