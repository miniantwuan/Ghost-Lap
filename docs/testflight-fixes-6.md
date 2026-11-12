# TestFlight fixes 6 (after fbd2c82)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Follow-up to Anthony’s TestFlight run of 11 Nov, 4:29–5:15 PM ET (51.2 mi Work→Home, first run on that route). The summary said “Not counted (paused). Ghost Lap was away during this run, so it can't be your ghost,” and the heat map was jagged (`/workspace/feedback/r5-not-counted-jagged.png`). He says the app was open and in the foreground the whole drive. One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

## 1. False “Not counted (paused)” — root cause

A finished drive is only “Not counted (paused)” when `ghostEligible` is false and it was not “Save anyway.” At `fbd2c82`, `finishDrive` set that flag with `policy.isGhostEligible(pauses:)` (`DriveCoordinator.swift` around 468–472), which is simply `pauses.isEmpty` (`DrivePolicy.swift` 213–214), after dropping pauses that began at or after arrival (`pausesBefore`, 221–222). The only writer of `state.pauses` is `applyReturn` (`DriveCoordinator.swift` 261–275). That method treats any gap of **≥ 15 seconds and ≤ 5 minutes** (`pauseMinSeconds` / `pauseVerdict`, `DrivePolicy.swift` 125–128 and 202–205) as a disqualifying pause.

`applyReturn` was called from two places:

1. **Return to the screen** (`setForeground(true)`, `DriveCoordinator.swift` 241–242), if `backgroundedAt` was set. `RootView` already passed `scenePhase != .background` (`RootView.swift` 22, 28–29), so **`.inactive` was not treated as away**. Control Center, banners, auto-lock dim, Siri, and call UI that stay `.inactive` were not the writer of this pause. The CEO’s first suspect does not match the shipping code.

2. **Relaunch / store configure** (`restoreActiveDrive`, `DriveCoordinator.swift` 705–706):
   ```
   applyReturn(from: state.lastFixAt ?? state.startedAt)
   ```
   This is the bug that can mark a foreground run as paused. It fed the **last GPS timestamp** (`lastFixDate = latest.timestamp` in `handle(locations)`, a CoreLocation clock that is often stale) into the same 15-second `pauseVerdict` used for a true background stretch. A 15–300 second GPS silence — a short process death, a stale cached fix, or ordinary highway spacing after a relaunch — was recorded as `DrivePause` and the whole run was excluded. That is also why a “fix-to-fix time-gap threshold too tight at highway speed” could show up as “Ghost Lap was away,” even when Anthony never left the app.

Related weaknesses in the same path, also fixed:

- `setForeground(false)` immediately called `manager.stopUpdatingLocation()` (`DriveCoordinator.swift` 255). A brief or false `.background` hop (some iOS versions report Control Center or the app switcher this way) stopped GPS and, if the hop lasted 15 s, became a pause. A missed resume would leave GPS off until the next foreground event.
- There was no record of *why* the snapshot thought the app was away, so restore could not tell a true background from a GPS silence.
- GPS holes on a track that never left the foreground were not judged on their own: a highway-speed hop and a multi-minute jump used the same 15-second “away” rule, or were ignored entirely until restore.

### What changed

The decision now lives in pure, testable `GhostEligibility` (`GhostLane/Logic/GhostEligibility.swift`), with an injectable-style API (presence, duration, breadcrumbs):

- **`.inactive` and `.active` of any length are ignored.** Only true `.background` uses the 15 s / 5 min thresholds.
- **A highway-speed (or other plausible) gap under 5 minutes does not exclude the run.** A long GPS hole (over 5 minutes *and* a real jump of at least 800 m) does. A long sit at a light or a rest stop (almost no movement) does not.
- On relaunch, **only a persisted true-background timestamp** is “away” (`restoreAwayStart`). A stale `lastFixAt` is not. `ActiveDriveState` now stores optional `backgroundedAt` (older snapshots decode as nil).
- `RootView` passes the real `AppPresence` (`.active` / `.inactive` / `.background`). During a drive, location updates are left running on a `.background` hop so a flicker cannot punch a hole; iOS still suspends the app if it is really off-screen. All of this stays on the `@MainActor` coordinator.

`DriveCoordinator.finishDrive` now calls `GhostEligibility.isEligible(...)`, so a path-breaking hole on a track that never went to background is also excluded.

### “Count this run” / “Don't count this run”

The summary has a clear **Count this run** action (44 pt, no extra card) with a short confirm. That sets a SwiftData-safe optional `Drive.countOverride` (`nil` = automatic, `true` = count, `false` = don't) and `ghostEligible`, then saves. If the run is the best countable one, it becomes the ghost (`SavedRoute.ghostDrive` already filters on `ghostEligible`). The reverse, **Don't count this run**, takes a bad run out. The standing line, stretch chips, and “No ghost to compare yet.” / “This is your ghost.” empty states recompute. The screen still does not scroll (rule 6.17); the map shrinks to make room for the one-line action.

## 2. Jagged heat map

The 5th–95th percentile scale and real-mph legend stay. What was jagged:

- Route color used a **9-bucket** `bucketIndex` and `color(forBucket:)` (`SpeedHeatmap.swift` at `fbd2c82`, `HeatmapScale` 53–69 and `strokes` 267–274). Adjacent segments in the same bucket were one solid polyline, so 70 and 78 mph on a highway run snapped to two or three bands.

The route is now a **continuous color ramp**: each segment uses `scale.color(forMph:)` (already a linear interpolation along the Turbo-like stops). Adjacent segments merge only when their colors are nearly identical (`mergeColorEpsilon` 0.012), not when they share a 9-step bucket. The map is still many short `MapPolyline`s (iOS 17-safe; no along-path gradient API).

On top of the existing 3-point median, a **distance-weighted rolling average of 0.25 mi** (`SpeedHeatmap.distanceWeightedAverage`) smooths GPS jitter before color is chosen. The legend bar is a `LinearGradient` of the same ramp, not 16 discrete rectangles. The worst-losing-stretch amber polyline (width 8, `Theme.behind`) is still drawn on top; the tortoise slowest-stretch marker is unchanged.

## Tests

`GhostEligibilityTests`: inactive blips stay counted; real background time (15 s–5 min) does not; a highway-speed 40 s / 2 min gap does not exclude; a 6-minute 8 km jump does, and a 6-minute rest stop does not; Count / Don't count overrides; restore uses only persisted background time. `SpeedHeatmapTests`: rolling average blends a step over a quarter mile and does not revive a median-killed spike; continuous colors on a gradual highway ramp are more than 9 distinct values; 70 and 72 mph are different colors. Existing eligibility, snapshot, and heat-map tests were updated where they assumed 9-step merging.

## Calls for Anthony

None required to ship. Optional: on the Work→Home run already saved as not-counted, open it from History and use **Count this run** — if it is still the only countable run, it becomes the ghost. A later TestFlight build is needed before the away-logic and smooth heat map apply to a new drive.
