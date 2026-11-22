# Track mode (phone only)

Track mode times laps of a closed loop (a kart track, a club circuit, an autocross loop) with the phone's own GPS.
A **track** is a saved route with a start/finish **line** and up to three sector lines. Every forward crossing of
the start/finish line ends a lap and starts the next. Everything stays on the phone, When In Use location only
(background location only while the session runs, see docs/gps-accuracy.md), dark only, and red stays reserved for Police.

## Accuracy, honestly

The phone's GPS gives about **one fix per second (1 Hz)** with about **3–5 m** horizontal error outdoors. Crossing times
are interpolated between the two fixes on either side of a line (linear in time along the segment between them), so
lap and sector times are good to roughly **0.1 s** on a lap of normal length. Where exactly the line lies on the ground
is approximate: a line placed a few meters off moves every lap's start and end by the same amount, so lap times barely
change, but sector splits near a badly placed line can be off by a few tenths. The `LocationSource` seam below exists so
a 10–25 Hz external receiver can be added later without changing any lap logic.

## Setting up a track (`TrackEditorView`)

- Reached from the Drive tab in Track mode (**Set up a track** when none exists, or **New track**; tapping **Start
  track** with no track also opens it) and from Routes (the **+** menu → **New track**, or tapping a track row to edit).
- Satellite map (`.hybrid`, rotation off so the arrows read correctly). Tap, or long-press with the same
  `LongPressGesture` → zero-distance `DragGesture` → `MapProxy.convert` path as the route editor and the Markers map.
- **Two taps:** the two ends of the line. Forward is the right-hand side of the first → second tap (`TrackLine.between`);
  **Flip direction** reverses it.
- **Point + heading:** one tap in the middle of the track plus the course heading (slider, 0–359°). The line is
  `TrackLine.defaultWidth` = **20 m** wide, perpendicular to the course (`TrackLine.across`). **My spot** drops such a
  line at the current position (using the GPS course if moving).
- Up to **3 sector lines** (`TrackLayout.maxSectors`), crossed in order; they make 2–4 sectors.
- An arrow on each line shows the forward direction. Save needs a name and a start/finish line. The track is stored as a
  `SavedRoute` with auto-detect **off**, start = end = the line's center, and `trackData` set.
- Editing a track never rewrites history: laps are stored on each session when it is saved.

## Stored data: schema V6

- `SavedRoute.trackData: Data? = nil` — JSON `TrackLayout` (start/finish `TrackLine`, sector lines). `nil` means *not a
  track*, which is what every route from before V6 migrates to (`SavedRoute.isTrack`, `trackLayout`).
- `Drive.lapData: Data? = nil` — JSON `[Lap]` (number, start, end, sector durations, top speed, distance), computed at
  save. `nil` for every other run and for every run from before V6. Track sessions store `activityRaw = "track"`.
- `GhostLaneSchemaV6` (`Schema.Version(6, 0, 0)`) is reached from V5 by a **lightweight** stage (two optional fields, no
  new models, no renames, no relationship changes).
- **V5 is frozen** at `dc3d407` in `Models/V5/*V5.swift` (the shipped extension blocks, verbatim). `DriveV5.swift` also
  keeps the shipped `extension GhostLaneSchemaV5.Drive: ModeRun {}` after the frozen block, because the frozen V5
  `SavedRoute` mode helpers call `ModeFiltering` with V5 drives. `ci/check-schema-v5.py` checks the snapshots against
  `git show dc3d407`, the V6 identifier, the plan and the two V6 fields; it runs in `SchemaFreezeTests` and as the
  Codemagic step "Check frozen schema V5". `ci/check-schema-v4.py` now compares V4 → V5 against the V5 snapshots
  instead of the live files (as was done for V3 last time).

## Crossing and lap logic (Logic/, unit tested on Linux)

- **Line crossing** (`CrossingInterpolator.lineCrossing`, shared helper next to the circle helpers): segment–segment
  intersection between consecutive fixes p→q and the line a→b, in a local metric plane around `a` (equirectangular,
  exact enough over a track). The side of a point is the cross product `L × (x − a)` with `L = b − a`; it is
  multiplied by the sign of `L × F`, where `F` is the line's stored forward unit vector (`headingDegrees`), so the
  forward side is positive. A crossing counts only from negative to non-negative (forward), only when the intersection
  lies within the line's two ends, and a fix exactly on the line counts once (for the segment arriving on it). Time
  is linear along p→q at the intersection fraction (`CrossingInterpolator.time`). There is a `Date` variant.
- **Laps** (`LapTimer`): fed every recorded point in order (live, or replayed from a saved track; the result is the
  same). The first forward start/finish crossing ends the out-lap and starts lap 1. Each later forward crossing at
  least **10 s** (`LapTimer.minLapSeconds`) after the lap began ends the lap and starts the next; quicker ones are
  ignored (jitter on the line, a spin). Laps keep their own distance (interpolated at the line) and top speed.
- **Sectors** work the same way: only the next expected sector line is tested, forward only, at least 2 s after the
  previous split. A lap with every sector has `sectors` = splits that add up to the lap; a lap that missed a sector
  line has none (it still counts as a lap). With no sector lines the whole lap is the one sector.
- **Out-laps and in-laps** are never laps (before the first crossing / after the last). A lap overlapping a stretch where
  the app was away (`DrivePause`) is dropped (`LapStats.excludingPauses`).
- **Theoretical best** = sum of each sector's best time over laps that have every sector (`LapStats.theoreticalBest`).
- **Live delta** (`LapProfile`): the best lap's distance → time profile (`LapGeometry.slice` re-times its points from
  the start line). Delta = time into this lap − the best lap's time at the same distance into the lap, ghost-style.
  Negative is ahead. Nil past the best lap's length (shown as "—").
- **Formatting** (`LapFormat`): tenths ("1:02.4", "58.3"), signed deltas ("+0.8", "−1.2"), and the lap announcement.

## The live screen (`TrackLiveView`)

One non-scrolling column for a mounted phone (rule 6.17: fits a 6.1" screen above the tab bar; numbers shrink with
`minimumScaleFactor`, never clip): track name, speech toggle and a Discard menu; **LAP n** with the running lap time
(88 pt, updated every 0.1 s by a `TimelineView`; **Out lap** before the first crossing); the gap to the best lap (60 pt,
green ahead, amber behind, never red); **Last / Best / Laps** tiles; the current lap's sector boxes when the track has
sectors; the normal 72 pt **Stop**. No map, no markers. The gap is spoken at each lap
("Lap 3, 1 minute 2 point 4 seconds, 0 point 8 seconds slower than your best lap") unless turned off
(`TrackPreferences.speakLapsKey`, default off, kept if the user changed it; the toggle is on the live screen and the idle card). The session ends
only with Stop: there is no auto-finish circle, no start gate, no runaway guard. A session without a complete lap is
not saved.

## The summary (`DriveDetailView` on a track session)

The heat map, scope row and four tiles are unchanged. In place of the ghost card and stretch chips: **Best lap** (green),
**Theoretical** (only with sector lines), **Laps**, and **Track best** when an earlier session was faster; then the lap
table: lap number, time (best lap green with a green outline, never red), delta to the session's best, top speed, and
sector times (best sectors green). Tapping a lap reuses the stretch-chip focus: the lap's distance range along the
session is highlighted on the heat map and zoomed to, and the tiles and legend switch to the lap's own numbers
(`StretchSummary.stats`); the time tile shows the lap time in tenths and the scope row reads "Lap N". Tap again for the
whole session. **Rule 6.17:** the table shows up to 3 rows with an exact height (no blank band when there are fewer);
with more laps it scrolls inside its own section only (`scrollBounceBehavior(.basedOnSize)`), and the segments row is
not shown on a track session, so the screen still fits a 6.1" phone with the map at its 160 pt minimum.

History's **Track** filter (and any selected track) shows Best / Average / Worst **lap** in tenths, "N laps counted",
no chart (it plots whole runs) and no Paths; each session row shows its best lap and lap count, and **BEST LAP** on the
session holding the track's best. `ModeFiltering` for `.track`: `records` / `stats` are per lap, `ghost` is the session
with the best lap, and only track-mode runs of the same route contribute (a route's drives are its own). Plan shows a
short note instead of predictions in Track mode.

## GPS profile

| Setting | Track | Drive (unchanged) |
|---|---|---|
| `activityType` | `.automotiveNavigation` | `.automotiveNavigation` |
| Accuracy / distance filter (session running) | `kCLLocationAccuracyBestForNavigation`, `kCLDistanceFilterNone` | same |
| `FixFilter.MotionProfile` teleport limit | **100 m/s** (about 224 mph) | 75 m/s |
| `FixFilter.MotionProfile` acceleration limit | **20 m/s²** (about 2 g: hard braking plus cornering in a kart or track car, with GPS noise) | 12 m/s² |
| `KalmanTrack.Profile` | acceleration noise **5 m/s²**, unseeded σ 15 m/s, seeded σ 3 m/s | 2, 10, 2 |
| Breadcrumb spacing | **2 m** (every 1 Hz fix at speed is kept for crossings) | 20 m |

Accuracy, staleness and the 3-rejection re-anchor are shared with every mode. Lap timing uses the raw accepted fixes
(the Kalman estimate only smooths the drawn path and distance). Still When In Use only.

## LocationSource

`LocationSource` (Logic/LocationSource.swift) is a `@MainActor` protocol: `name`, `nominalRateHz`, `isRunning`,
`onFixes: (@MainActor ([LocationFix]) -> Void)?`, `start()`, `stop()`. `LocationFix` is a plain value (lat/lon,
timestamp, accuracy, speed, course, altitude) so sources and tests need no CoreLocation.

- **`PhoneLocationSource`** (Services/) is the only implementation: a thin wrapper whose `start()` / `stop()` are the
  coordinator's existing `CLLocationManager.startUpdatingLocation()` / `stopUpdatingLocation()` (name "iPhone GPS",
  1 Hz). The phone's fixes keep their existing path, the manager's `nonisolated` delegate hopping to the main actor,
  because a `CLLocation` carries speed and course accuracy that the filters use; it does not call `onFixes`.
- An external receiver later implements `LocationSource`, calls `onFixes` on the main actor, and the coordinator feeds
  those fixes to `DriveCoordinator.ingest(_:)`, which turns them into `CLLocation`s (`LocationFix.clLocation`) and runs
  the same pipeline (fix filter → track → lap timer → persistence).
- `ReplayLocationSource` (a scripted fake) and `TrackFixRecorder` test the seam end to end on Linux
  (`LocationSourceTests`).

## Same rules as walk and run

Markers and police warnings are off in Track mode (`ActivityMode.allowsMarkers` is Drive only): no Drop a marker
button, no spoken warnings or warning cards, and Siri marker intents refuse during a track session with
"Markers are off during a track session." Markers placed by hand on the Markers map are unaffected.
