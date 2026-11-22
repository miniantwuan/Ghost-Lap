# Walk, run and track modes

Ghost Lap times **Drive**, **Walk/Run** and **Track** sessions. Walk and run are one on-foot mode (older `"walk"` and
`"run"` runs share a ghost). Routes belong to the mode they were created in (`RouteOwnership`: inferred from their
runs, no schema change). Everything that compares runs only compares runs of the **same app mode**. **Track** mode
(6.0) times laps of a closed loop on its own kind of route, a *track*; see `docs/track-mode.md`.

## Choosing a mode

There are three app modes: **Drive**, **Walk/Run**, and **Track**. Walk and run are one on-foot mode.

- A **plain tap** on the center tab bar item opens the Drive tab, as before. The tab's icon and label show the current
  mode (`car.fill` / `figure.walk` / `flag.checkered`). The center-tab label for Walk/Run is **Walk** (`AppMode.tabTitle`)
  so it fits the selected inner capsule on a 6.1" pill; the picker and VoiceOver still say Walk/Run. All five tabs are
  real Buttons.
- **Hold** the center tab (~0.4 s). Drive / Walk/Run / Track chips appear as a small floating capsule just above the
  pill (an overlay, so the bar does not jump). Slide onto a chip (a light selection haptic on each new chip) and lift
  to pick it. The picker disappears the moment you let go. A long press never opens the tab by itself and never starts
  a run. The mode cannot be changed while a session is running.
- Implementation: `RootView` is a `ZStack` of the five tab roots (each kept alive, shown with opacity /
  `allowsHitTesting` / `accessibilityHidden`, and gated by the `rootTabIsActive` environment so hidden tabs do
  not load banners). There is no system `TabView`, so iOS 26 cannot draw a second Liquid Glass bar. `ModeTabBar`
  is a real bottom `safeAreaInset` on the RootView ZStack: an opaque `Theme.background` band (extending into
  the home-indicator safe area) with a floating 66 pt glass capsule inside (24 pt side margins, 8 pt gaps,
  20–22 pt symbols, 10 pt medium labels, one `Capsule` for glass, stroke and clipping, concentric selected
  highlight). NavigationStack inherits that inset, so ads and Drop a marker sit directly above the band.
  On iOS 26, with Xcode 26 / Swift 6.2 (`#if compiler(>=6.2)` and `#available(iOS 26, *)`), the pill uses
  `.glassEffect(.regular, in: Capsule())`; otherwise `ultraThinMaterial`. The center item is a `Button` (tap
  always selects Drive) plus `.simultaneousGesture(LongPressGesture(minimumDuration: 0.4).sequenced(before:
  DragGesture(minimumDistance: 0)))`. After a completed hold, `TabHoldMachine.consumeTapSuppression()` drops the
  Button action so the hold does not also switch tabs. The hold state machine is unit tested. Each chip reports its frame
  into the shared `AppShellModel` (a `GeometryReader` background; no preference), and the hold machine reads them from
  there. The hit test is `ModePickerHitTest` (6 pt slop). Haptics are
  `.sensoryFeedback(.selection)` / `.impact`. `ci/check-tabbar.py` fails if any `Views/*.swift` file uses
  `TabView` or `.tabItem`, or uses `glassEffect` outside `#available(iOS 26`.
- **VoiceOver:** the center tab exposes actions named "Switch to Drive", "Switch to Walk/Run", "Switch to Track".
  The default action opens the tab.
- The mode is stored in `@AppStorage("ghostlane.appMode")` (`AppMode.storageKey`), default Drive. A missing value
  falls back to the older `activityMode` key (walk and run both become Walk/Run). It applies to the whole app: Drive,
  History, Routes, Plan, ghosts and comparisons. The mode menu beside Start is gone.
- **Walk/Run storage:** no schema change. `ActivityMode.matches` treats `"walk"` and `"run"` as the same mode, so
  existing walks and runs share a ghost, best times and History. New on-foot sessions are stored as `"walk"`
  (`AppMode.onFoot.activity.storedRaw`).
- **Routes belong to a mode** (`RouteOwnership`, inferred, no stored field): a track (it has a layout) is Track only;
  otherwise the route's modes are the modes of its runs; a route with no runs yet is shown in Drive and Walk/Run (its
  first run assigns it); a historically mixed route is shown in both, and each mode only sees its own runs.
- In Track mode the Drive tab offers only tracks plus a **Free session** chip; **Set up a track** is on the free
  card when there are none. A free session started in Track mode is timed as a free drive (laps need a track layout)
  and filed like any free drive. Auto-start starts the selected mode. Tracks never auto-start, and an auto-start on a
  commute while Track is selected is timed as a drive.
- Siri intents are unchanged (none start a run).

## Stored data: schema V5

- `Drive.activityRaw: String? = nil` is new in `GhostLaneSchemaV5` (`Schema.Version(5, 0, 0)`), reached from V4 by a
  lightweight stage. `nil` and any unknown value mean **drive**, so every existing run stays a drive. A new drive is also
  stored as `nil`. Older walks and runs store `"walk"` / `"run"`; both now count as Walk/Run. New on-foot sessions
  store `"walk"`.
- V4 is frozen at `870043b` in `Models/V4/*V4.swift`, checked by `ci/check-schema-v4.py` (also run by
  `SchemaFreezeTests.testV4ModelsMatchShipped870043b` and the Codemagic step "Check frozen schema V4").
  `ci/check-schema-v3.py` now compares V3 against the V4 snapshot instead of the live files.
- The drive in progress (`ActiveDriveState`) stores `activityRaw` too; older snapshots without it decode as drives.
- Schema V6 (track mode) adds `SavedRoute.trackData` and `Drive.lapData`, both optional; V5 is frozen at `dc3d407`
  (`ci/check-schema-v5.py`). See `docs/track-mode.md`.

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

History shows only the current app mode (the All / Drive / Walk / Run / Track row is gone). A compact sort
menu (Newest, Oldest, Fastest, Slowest, Departure time) sits on the right of the All drives / walks/runs /
sessions section header (`HistorySort`, persisted as `ghostlane.historySort`). The ghost badge is computed from
`RouteStats.bestID`, not from the list order.

**Track** compares laps, not whole sessions: `ModeFiltering` returns, for `.track`, one record per counted lap
(`lapRecords`), lap-based best / average / worst (`stats`), and as the "ghost" the session holding the best lap
(`bestTrackLap`). Runs of other modes never contribute laps, and a route's drives are its own, so laps are only ever
compared within track mode on the same track.

## Walk and run tuning

Drive mode keeps every previous value. On foot (`ActivityMode.isOnFoot`):

- **Location:** `activityType = .fitness` (drive keeps `.automotiveNavigation`). Accuracy and distance filter are
  unchanged. Still When In Use only; like a drive, a walk or run keeps location running in the background only
  while it is being timed.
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

## Track tuning

See `docs/track-mode.md`: `.automotiveNavigation`, best-for-navigation accuracy with no distance filter, the
`FixFilter.MotionProfile.track` (100 m/s, 20 m/s²) and `KalmanTrack.Profile.track` (5 m/s²) profiles, and 2 m
breadcrumb spacing.

## Off on foot and on a track

- **Drop a marker** is shown only during an active Drive-mode session on the Drive tab, whether it is a route drive
  or a free drive (`MarkerDropVisibility.showsButton(session:tab:)`, judged from the running session's mode). It is
  hidden on the idle Drive screen, on every other tab, and during a walk/run or track session. Drop a marker
  (a 52 pt circle with the `mappin.and.ellipse` symbol, red only for Police) and Stop (a 52 pt capsule, at least
  96 pt wide) sit side by side in the map's bottom-right corner, marker first, 8 pt apart, 16 pt from the right edge
  (`DriveControlMetrics.cornerInset`) and 8 pt above the band. They are a bottom `safeAreaInset` of DriveView's live
  screen with no background: the live map is full bleed behind them, down to the top of the band (only the map
  ignores the bottom container safe area). The Map has no `.contentMargins` (build-29 notes), so the Apple Maps logo
  and Legal link stay at MapKit's default bottom-left, beside the buttons rather than under them.
  `.safeAreaPadding` is not used: it shrank the map's frame (the 08413a1 run). The marker snackbar (tag chips) sits
  above the corner buttons while it is up. RootView stacks the tab content and the tab band in a VStack, so the band has a real, positive height
  (8 pt gap + 66 pt pill + 20 pt to the screen edge, 12 pt without a home indicator) and every tab ends above it;
  there is no negative padding and no manual offset. The hold picker (Drive / Walk/Run / Track) is a RootView
  overlay with a zIndex, above all content and the band; it is in the view tree only while the center tab is held
  (an `if`, not opacity 0) and is gone on release. Every tab root stays mounted, but an inactive root is also parked
  10,000 pt off screen (`RootTabPresentation`), because opacity alone left the Drive root drawn over History, Routes,
  Plan and Markers in the first simulator run (7540dc0).
- **Visual gate.** `GhostLaneUITests` (XCUITest) launches the app with the DEBUG-only `-uitest-demo` argument
  (in-memory demo routes, drives one, two, three and four weeks back at the same time of day so the Drive card has a
  prediction on any weekday or weekend, a segment and markers; the Allow-location card is hidden; `-uitest-free-drive` adds a free drive fed by scripted
  fixes, no GPS). It asserts Stop and Drop a marker are hittable and clear of the tab bar, and that the hold picker
  exists after a REAL hold on the center tab (a plain tap must not show it) and is gone afterwards, that holding and
  sliding onto Walk/Run changes the center tab to Walk (and back to Drive), that the pill's highlight follows each tab
  (the selected button has the selected trait, Drive does not, and the accent pixels agree), that the live map runs behind
  Drop a marker and Stop, and saves PNG screenshots of every main screen. All XCUI calls run on the main thread and every
  test launches its own app. The DEBUG-only `-uitest-hold-linger-ms N` keeps the picker visible N ms after a real hold
  ends (so the main-thread test can look at it); each demo launch also resets the saved mode, so Walk never leaks
  between tests. DEBUG probes `debugState` (RootView: tab, mode, hold, chip frames, render count, recent changes) and
  `debugBarState` (what ModeTabBar's body last rendered) are attached to the tab and mode tests. The 08413a1 probes showed
  RootView re-rendering while ModeTabBar's body never ran again, so the tab, mode, hold machine and chip frames live in
  one `@Observable AppShellModel` (logic in the unit-tested `AppShellState`), injected with `.environment` and read by
  the bar, the content and the picker directly. test11 `BarTracksSelectionA` asserts `bar.tab` follows `root.tab` after
  switching to History, and attaches the `debugState` / `debugBarState` probes. Every scrolling tab root has a bottom
  content margin (`.tabRootScrollMargin()`), and a UI test scrolls History to the end (scoped to `root.history`, so it
  does not swipe a parked inactive root) and checks the last row is above the tab bar. Inactive roots are
  `.accessibilityHidden(true)` and `.allowsHitTesting(false)`.
  Codemagic workflow `ios-ui-screenshots` runs it on a 6.1-inch simulator (no signing); the PNGs, screenshots.zip
  and UITestResults.xcresult are on the build page under Artifacts.
- Spoken marker warnings and the warning cards are off during a walk or run (and when Walk or Run is selected).
- Siri marker intents stay available. During a walk or run in progress they refuse to drop and say "Markers are off
  during a walk or run." Outside a run they work as before, even with Walk selected. Markers placed by hand on the
  Markers map are unaffected.
- The ghost gap is still spoken by VoiceOver on foot.
- **Track mode** is the same: no Drop a marker button, no spoken warnings or warning cards, and Siri marker intents refuse
  during a track session ("Markers are off during a track session."). `ActivityMode.allowsMarkers` is true for Drive only.
