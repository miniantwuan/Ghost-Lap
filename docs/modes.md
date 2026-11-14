# Walk and run modes

Ghost Lap times drives, walks and runs on the same saved routes. The route (start, destination, radius, checkpoints)
is shared. Everything that compares runs only compares runs of the **same mode**. Track mode is listed but not
available yet.

## Choosing a mode

- **Tap** the start button on the Drive tab to start the selected mode, exactly like the old **Start drive** button.
  The label and icon show the mode: **Start drive** (`car.fill`), **Start walk** (`figure.walk`), **Start run**
  (`figure.run`).
- **Long-press** the start button (0.35 s). Chips fan out in a row just above it, inside the Ready card (never under
  the tab bar, never clipped): Drive, Walk, Run, and a greyed-out Track chip that reads **Soon**. Without lifting,
  slide onto a chip. Each newly highlighted chip plays a light selection haptic. Lift on a chip to pick it. Lifting
  anywhere else (on the button, between chips, on Track) cancels and keeps the current mode. A long press never starts
  a run.
- Implementation: `LongPressGesture(minimumDuration: 0.35).sequenced(before: DragGesture(minimumDistance: 0,
  coordinateSpace: .named(...)))`, combined with a `TapGesture` through `exclusively(before:)`, so a quick tap still
  starts and a long press only picks. Chip frames come from a `GeometryReader` in each chip's background, reported
  with a `PreferenceKey` in the same named coordinate space (`onGeometryChange` is iOS 18). The chips are always laid
  out (invisible and not hit-testable until the long press fires), so their frames are known before the finger moves.
  The frame hit test is `ModePickerHitTest` (6 pt slop; Track and empty frames never match), unit tested. The haptic is
  `.sensoryFeedback(.selection, trigger:condition:)`, firing only when a chip becomes highlighted.
- **Accessible alternative:** the small mode chip to the right of the start button opens a Menu (Drive, Walk, Run, and
  a disabled "Track (Soon)"). VoiceOver users also get named actions on the start button: "Drive mode", "Walk mode",
  "Run mode". The button's default action starts the selected mode.
- The mode is stored in `@AppStorage("activityMode")` (`ActivityMode.storageKey`). Unknown or non-selectable values
  read as Drive. Plan, History, Routes and Segments use the same stored mode.
- Auto-start (leaving the start circle with auto-detect on) starts the selected mode.
- Siri intents are unchanged (none start a run).

## Stored data: schema V5

- `Drive.activityRaw: String? = nil` is new in `GhostLaneSchemaV5` (`Schema.Version(5, 0, 0)`), reached from V4 by a
  lightweight stage. `nil` and any unknown value mean **drive**, so every existing run stays a drive. A new drive is also
  stored as `nil`; walks and runs store `"walk"` / `"run"`.
- V4 is frozen at `870043b` in `Models/V4/*V4.swift`, checked by `ci/check-schema-v4.py` (also run by
  `SchemaFreezeTests.testV4ModelsMatchShipped870043b` and the Codemagic step "Check frozen schema V4").
  `ci/check-schema-v3.py` now compares V3 against the V4 snapshot instead of the live files.
- The drive in progress (`ActiveDriveState`) stores `activityRaw` too; older snapshots without it decode as drives.

## Same-mode comparisons

One predicate decides what counts: `ActivityMode.countsTowardGhost(eligible:groupId:activityRaw:mode:)`, which is
"same mode" AND the existing `AlternateRoutes.countsTowardGhost` (counted, on the usual path). Places that previously
used only the alternate-route exclusion use `ActivityMode.matches` plus that exclusion. `SavedRoute` exposes
`drives(for:)`, `usualPathDrives(for:)`, `ghostDrive(for:)`, `records(for:)` and `stats(for:)`, all delegating to
`ModeFiltering` (pure, unit tested). The old mode-blind `ghostDrive` / `records` / `stats` were removed from the live
model so no caller can forget the mode.

Applied in:

| Where | What | Mode used |
|---|---|---|
| `DriveCoordinator.finishDrive` | previous best / average for the result, "new ghost" check, alternate-path detection (usual path and existing branches) | the run's mode |
| `DriveCoordinator.typicalDuration` | arrival, guard, save rules | the run's mode |
| `DriveCoordinator.prepareGhost` | live ghost gap | the run's mode |
| `DriveView` idle card | "If you leave now", "Your ghost" | selected mode |
| `DriveView` live map | usual path for along-route marker filtering | the run's mode |
| `PlanView` | predictions, advice, timeline | selected mode |
| `HistoryView` | Ghost/Average/Worst tiles, counted line, chart, Paths, GHOST label per row | filter mode (All: selected mode for stats; each row against its own mode) |
| `RoutesView` | run count, ghost, median distance, segment bests | selected mode |
| `DriveDetailView` (summary) | GHOST, standing vs ghost, stretch comparison, alternate split comparison | the run's mode |
| `DriveSegmentsSheet` | checkpoint splits vs ghost, segment rankings | the run's mode |
| `SegmentDetailView` | rankings, best | selected mode |

History has a segmented **All / Drive / Walk / Run** filter, and every row shows the mode icon.

## Walk and run tuning

Drive mode keeps every previous value. On foot (`ActivityMode.isOnFoot`):

- **Location:** `activityType = .fitness` (drive keeps `.automotiveNavigation`). Accuracy and distance filter are
  unchanged. Still When In Use only, no background modes.
- **Fix filter** (`FixFilter.MotionProfile.onFoot`): teleport limit 12 m/s (about 27 mph, a sprinter's top speed)
  instead of 75 m/s. The acceleration limit is scaled by the same ratio: 12 m/s² × 12/75 = 1.92, rounded to
  **2 m/s²**. Accuracy, staleness and fallback rules and the 3-rejection / 10 s re-anchor are shared. A very hard sprint
  start can drop a fix or two; the re-anchor picks the runner up again.
- **Kalman** (`KalmanTrack.Profile.onFoot`): acceleration noise 0.5 m/s² (drive 2), unseeded velocity σ 3 m/s
  (drive 10), Doppler-seeded σ 1 m/s (drive 2). This smooths a 1–4 m/s path much better than the car tuning (tested).
- **Breadcrumbs:** stored every 5 m of movement instead of 20 m, so crossings, splits and auto-pause have points.
- **Drive rules:** only the no-history time cap changes. It assumes 1 m/s instead of 5 m/s, so a long first walk is not
  cancelled as overdue.

## Auto-pause

`AutoPause` (pure, unit tested) uses the implied speed between consecutive track points, plus the newest accepted fix
as a live tail (standing still adds no points, so the tail is what shows the stop live).

- A pause starts when the speed has been under **0.5 m/s for 5 s**. It is counted from the moment the speed dropped,
  so those 5 s are excluded too.
- It ends when the speed goes above **0.8 m/s**. Speeds between 0.5 and 0.8 m/s keep the current state (hysteresis).
- Paused time is excluded from **moving time** only. The official time (`Drive.duration`, what the ghost, bests and
  stats compare) stays start-to-finish, as for drives, so walks are compared the same way drives are.
- Moving time drives the average pace. The live Elapsed tile shows "Moving m:ss", or **Auto-paused** while stopped.
  The summary's scope row reads "Whole walk · moving 41:20" when auto-pause removed time.

## Pace

`PaceFormat` shows minutes per mile ("12:05 /mi"). Seconds are rounded first, so 11:59.5 shows "12:00", never
"11:60". Speeds that are nil, not finite, negative, or under 0.5 m/s (standing still) show "—" (VoiceOver: "no pace"),
so there is no division by zero and no 4-hour mile.

- **Live screen:** the Distance tile's caption shows the average pace over moving time ("12:05 /mi avg").
- **Summary:** **Avg pace** (over moving time) and **Best pace** replace Average and Top speed. The slowest-stretch
  label is a pace too.
- **Heat map legend:** the colour ramp is still driven by speed, so the fast end is still the fast end. Only the labels
  change: the left (slow) end shows the slowest pace, the right (fast) end the quickest. A slow end at a standstill
  reads **Stopped**.

## Off on foot

- **Drop a marker** is hidden during a walk or run, and when Walk or Run is selected on the Drive tab. The bottom inset
  then only appears while a notice is showing (no blank band).
- Spoken marker warnings and the warning cards are off during a walk or run (and when Walk or Run is selected).
- Siri marker intents stay available. During a walk or run in progress they refuse to drop and say "Markers are off
  during a walk or run." Outside a run they work as before, even with Walk selected. Markers placed by hand on the
  Markers map are unaffected.
- The ghost gap is still spoken by VoiceOver on foot.
