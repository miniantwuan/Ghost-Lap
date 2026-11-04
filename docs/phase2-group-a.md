# Phase 2, group (a): the Test Engineer's three blockers, plus the foreground-only design

Written Nov 4, 2026 (ET). Local edits only; nothing was pushed. Line numbers are for the files as they are now.

## Design (from Anthony)

Ghost Lane uses **When In Use location only** and tracks **only while the app is open on screen**. There is no background mode, no Always request, no notifications. Police reports stay on the phone; nothing was added to share or export them.

## Answers to the Test Engineer's section 6 questions

| # | Question | What I chose |
|---|---|---|
| 1 | `UIBackgroundModes` location? | **Removed**, together with `allowsBackgroundLocationUpdates`, `showsBackgroundLocationIndicator` and the Always request (they had to go together or the app would crash). |
| 2 | Keep the notification permission? | **Removed.** Nothing delivers a notification any more (the app is always on screen), so the prompt and `notify()` are gone. Drive results and start cards are already on screen. The police warning is now spoken (see below). |
| 3 | Geofences? | **Kept while the app is open, plus a GPS check as a backup.** The backup (`Logic/StartDetector.swift`) starts a drive when GPS shows you went from inside a route's start circle to outside it. The existing GPS arrival check stays. The backup is not limited by iOS's 20-region cap. |
| 4 | Lock or switch apps mid-drive? | Away **under 15 s**: ignored. **15 s to 5 min**: the drive is **paused**, carries on when the app returns, shows a message, and **can never be the ghost or best run**. **Over 5 min** (or the app was closed and reopened later): the drive **ends and is not saved**. No distance is credited across a pause. |
| 5 | Screen awake? | **While a drive runs, and while the app is open and waiting to auto-start** (some route start within 3 km, or no GPS fix yet). Otherwise normal Auto-Lock applies. |
| 6 | File protection | Left for group (c). |
| 7 | Siri | Group (e). Skipped. |

## Blocker 1: a false start never expires

| What | Where |
|---|---|
| Rules: cancel an auto-started drive that returns to the start circle (after 90 s), never gets far from the start (10 min), or runs past the cap (2.5 x the route's median time, or median + 20 min; with no history, at least 90 min). Manual drives get only the overdue cap. | `Logic/DrivePolicy.swift` `runningVerdict`, `maxDuration` |
| The check runs on every GPS fix and every 30 s while a drive is active, not only at launch. Overdue is also re-checked when the app returns. | `DriveCoordinator.swift` `runGuard` (371), `startGuardLoop` (359), call in `handle(locations:)`, `setForeground` (154) |
| A cancelled drive is **not saved**, the state is cleared, and the next commute can auto-start. A message says why. | `cancelDrive(reason:)` (337), `endActiveDriveState` |
| The old "12 hours, at launch only" check is gone. A relaunch now resumes a drive only if the last GPS fix was under 5 minutes ago (as a pause), otherwise discards it. | `restoreActiveDrive` (405) |

## Blocker 2: a 61-second drive can become the ghost

| What | Where |
|---|---|
| A drive is saved **only if** its last GPS point is within 1.5 x the circle radius (at least 150 m) of the destination, the GPS track covers at least 60% of the straight-line distance, the time is at least 40% of the route's median time (floor 20 s, so short routes work), and the average speed is plausible (under 70 m/s). Otherwise it is thrown away with a message. | `Logic/DrivePolicy.swift` `completion`; used in `finishDrive` (293) |
| A saved run that was paused is marked `ghostEligible = false`. The ghost, "best" and the "BEST" tag skip it. | `Models/Drive.swift` (`ghostEligible`), `Models/SavedRoute.swift` `ghostDrive`, `Logic/RouteStats.swift`, `DriveDetailView.swift` |
| The flat "60 seconds" rule is gone. | `finishDrive` |
| Existing drives saved by the old build are not re-checked. | n/a |

## Blocker 3: permission and tracking gaps

| What | Where |
|---|---|
| "Allow location" asks the first time, and after a denial it **opens the Settings app** (`UIApplication.openSettingsURLString`). Text and button label follow the state. | `DriveCoordinator.swift` `allowLocationTapped` (136); `Logic/LocationAccessPolicy.swift`; `DriveView.swift` `permissionCard` |
| Always and background tracking removed everywhere (Finding 19): no Always request, no Always string, no background mode. | `DriveCoordinator.swift` (127, 210); `Info.plist` (only `NSLocationWhenInUseUsageDescription` remains, rewritten: "uses your location only while the app is open..."); `project.yml` `info.properties`; `DriveView.swift`; `RouteEditorView.swift` (caption); README. The generator script never wrote the plist, so it needed no change. |
| A short note on the Drive tab: "Ghost Lane tracks your drive only while it is open on screen. If you switch apps or lock the phone, timing stops." | `DriveView.swift` (note under the header); `LocationAccessPolicy.openAppNote` |
| Geofence failures are visible: `monitoringDidFailFor` implemented (code 5 = region limit, with the 20-place explanation), `didFailWithError` no longer swallowed (denied shows a message; the harmless "no fix yet" is ignored), and a pre-check says when more than 10 auto-detect routes exceed the 20-region limit. They show as warning cards on the Drive tab. | `DriveCoordinator.swift` (627, 636, `syncGeofences` 223); `Logic/LocationAccessPolicy.swift`, `GeofenceBudget` |
| An invalid speed (`-1`) is no longer saved as 0. `BreadcrumbPoint.speed` is now optional. | `Logic/GeoMath.swift`; three call sites in `DriveCoordinator.swift` |
| Scene phase: only `.background` counts as away (a pulled-down Control Center no longer stops tracking). | `Views/RootView.swift` |

## Also done (from the Test Engineer's v2 plan)

- **Finding 20, police warning audible while open:** the warning is spoken ("Heads up. Police reported near here before.") with `AVSpeechSynthesizer` on the playback audio session (heard with the silent switch on, lowers music or navigation while speaking). `DriveCoordinator.swift` `speak` (492); text in `Logic/ReportPolicy.swift` `WarningCue`. Once per spot per 20 minutes, as before. The wording itself belongs to group (d).
- **Report debounce and fix age:** a second tap within 10 s at the same spot (150 m) is ignored with a message; a GPS fix older than 15 s is refused. `Logic/ReportPolicy.swift`; used in `reportPolice` (435). The Drive tab shows the message. Undo is not done (UI group).

## Tests

`cd ci/logic-tests && swift test`: **64 of 64 pass** (the 24 old tests unchanged, plus 40 new in `GhostLaneTests/DrivePolicyTests.swift`: completion rules incl. the 61 s drive and short routes, running guard, pause rules and ghost eligibility, no distance across a pause, speed -1, start detector, arming, report debounce and fix age, permission actions, geofence budget). Also builds clean with `-swift-version 6`.
(The test plan says 25 existing tests; the repo has 24.)

## Typechecked without Xcode

`DriveCoordinator.swift`, the three models and all of `Logic/` typecheck with Swift 6.2 on Linux, in Swift 5 and Swift 6 mode, with no errors or warnings. That used **hand-written stand-ins** for CoreLocation, UIKit, AVFoundation and SwiftData (SwiftData macros stripped), so it proves the logic, isolation and my own use of the API, not that the real Apple signatures match. The stand-ins deliberately omit the Always and background-update APIs, so it also proves the file does not use them. `@Observable` and the nonisolated delegate hops were checked by the real compiler.

## Unverified without Xcode (first Codemagic build will tell)

- The real signatures of `monitoringDidFailFor`, `AVAudioSession.setCategory(_:mode:options:)`, `UIApplication.open`, `FetchDescriptor`, and the new SwiftData property `ghostEligible` (needs a store migration if a build with the old model is already installed: it has a default, so a lightweight migration is expected).
- All SwiftUI edits (`DriveView`, `RootView`, `RouteEditorView`, `DriveDetailView`).
- That region monitoring delivers events to a When In Use app while it is open (the GPS backup covers start; arrival is already GPS-based).
- Spoken cue volume and ducking on a real phone with music or Maps playing.

## How to test each fix on a real drive (all parked or hands-free, app open and mounted, screen awake)

1. **False start (TM3, TM5).** Scratch route, app open. Leave the start circle, drive away from the destination for 1 km, come back and park inside the start circle. Within about 90 s of being back, the drive cancels with "came back to the start" and nothing is saved. The next real trip auto-starts. Variant: leave the start circle and stay put for 10 minutes: "never got far" cancels it. (The 12-hour variant is covered by the unit tests.)
2. **61 s drive (TM8, GH6).** Scratch route: Start drive, Stop after 61 s while parked. Message: "did not reach the destination", nothing saved, no ghost. Then do one real full drive: saved, and it becomes the ghost.
3. **Pause rules (AS2, AS3, AS6).** Manual Start. Switch to Maps for about 5 s: nothing happens. Switch for about 2 min: on return a message says Ghost Lane was away, timing carried on, and the finished run shows the "can't be your ghost" line and no BEST tag. Away for more than 5 min (or force-quit and reopen after 5 min): the drive ends, message, nothing saved. Do these parked.
4. **Permissions (PM1, PM2, PM5).** Fresh install: prompt shows only While Using, with the new wording, and no second "Always" prompt later. Choose Don't Allow: the card says to open Settings, the button reads "Open Settings" and opens the Settings app.
5. **Geofence errors.** On a scratch install create 11 auto-detect routes: the Drive tab warns that only 10 are watched. (With one extra, a start-circle exit still starts a drive through the GPS backup.)
6. **Audible warning (PR8).** With a pattern saved, drive toward the spot with the app open: you hear the spoken cue once; music or Maps ducks briefly.
7. **Screen awake (AS1).** The screen does not dim while armed (within 3 km of a route start) or driving.
8. **Report tap guards (PR3, PR5).** Parked: double tap gives one entry and a message; with Location Services off or just after boot (no fresh fix) you get a message and no entry.

## What the Test Engineer should specifically re-check

- **AS1:** after a drive ends the screen only relaxes if no route start is within 3 km. For a return-trip route whose start is the car's current spot, the screen stays awake while the app is open there. Decide if that is acceptable.
- **TM9 / short routes:** the "elapsed > 180 s" rule for auto-arrival (Finding 4) was not changed in the first pass; it is **replaced** in the re-check pass (see "Re-check fixes", H1).
- **Start time basis** (Finding 2) is unchanged.
- The `DS5` simulator restart test: a relaunch within 5 minutes now resumes as a **paused** run (not ghost eligible); after 5 minutes it is discarded with a message.
- Older docs still describe Always (`docs/compliance-review.md`, `docs/privacy-review.md`, `docs/build-readiness.md` sections 1 and 2). I did not edit another role's findings; `build-readiness.md` has a note at the top.
- SC1 static check: no `requestAlways`, `allowsBackgroundLocationUpdates`, `UIBackgroundModes` or Always string remains in `GhostLane/`, `project.yml`, `tools/`, `codemagic.yaml` or the README. The only remaining mentions of "Always" are the status mapping (`.authorizedAlways`, in case iOS reports it from an earlier grant) in `DriveCoordinator.swift`.

## Re-check fixes (Nov 4, 2026, ET; response to `docs/recheck-group-a.md`)

Local edits only, nothing committed or pushed. Logic tests: **84 pass** (was 64; 20 new in `GhostLaneTests/ReCheckFixesTests.swift`, plus one changed assertion, see "Test changes"). `swiftc -typecheck` of `DriveCoordinator` and the models against stubs is clean in Swift 5 and Swift 6 mode. SwiftUI files and `GhostLaneApp.swift`/`GhostLaneSchema.swift` could not be typechecked here (need real SwiftUI/SwiftData).

| Item | What changed | Where |
|---|---|---|
| **B1** phantom auto-start | The `StartDetector` is now fed on **every** fix, including during a drive (result ignored while a drive is active), so it always knows the car left the start circle. Also `markStarted(routeID:)` is called in `startDrive` (button, geofence exit, GPS), marking the start circle as left. Both layers, because either alone is enough. The 60 s foreground re-sync no longer resets the detector. | `DriveCoordinator.swift:312` (`markStarted`), `:609` (feed), `StartDetector.swift:34` |
| **B2** report fix age | `ReportPolicy.decide(now:fix:speed:lastReport:)`: a fix up to 15 s old is fine; up to 120 s old is fine if its speed was <= 1 m/s (no new fixes arrive while parked, 10 m filter). Otherwise (`noFix`/`staleFix`, `needsFreshFix`) the tap calls `manager.requestLocation()` and waits up to 4 s; the report is logged when the fix arrives (`handle` -> `finishPendingReport`), else refused with the message. `reportPolice()` returns `.logged / .pending / .refused`; the toast and success haptic now come from `onChange(of: lastReportAt)` so they fire for delayed reports too. | `ReportPolicy.swift:10-12, :40-50`; `DriveCoordinator.swift:494-548`; `DriveView.swift:239-247, :264` |
| **H1** legit overdue drives | Overdue (past cap) now: at the destination -> `.finishAtDestination` (finished and saved, not deleted); still moving (new breadcrumb within 5 min) -> kept, up to a hard cap of max(2 x cap, 4 h); stalled (no movement 5 min) or past hard cap -> cancelled. The fixed 180 s arrival rule is gone: `DrivePolicy.hasArrived` finishes as soon as the car is in the end circle **and** `completion` would pass (min time = max(20 s, 0.4 x median), 60% of the straight-line distance, not too fast). Used on every fix, on the geofence enter event, and by the 30 s guard (a parked car sends no more fixes, so the guard finishes it). Typical time now uses clean runs only. | `DrivePolicy.swift:85, :120-128, :205-225, :270-290`; `DriveCoordinator.swift:415-440, :656-670` |
| **H2** loop routes | Route is a loop when start-to-end < 1 x radius. Saving then also needs: path >= 2 x radius, farthest point >= 1 x radius from start, and >= 60 s actually moving (>= 1 m/s between breadcrumbs). Fails as `tooLittleDistance`. | `DrivePolicy.swift:115-120, :164-180, :257-264` |
| **H3** one filter | `DriveRecord.countable(_:)` (ghostEligible only) is used by `RouteStats` (count, average, best, worst; `nil` if no clean run, so no "best" without a ghost), `PredictionEngine`, `averageByWeekday`, `SavedRoute.records` (so the typical time and all views), and `ghostDrive`. History says "N drives counted (M paused runs not counted)" and the chart skips paused runs. | `RouteStats.swift:13, :35-47`; `PredictionEngine.swift:68`; `SavedRoute.swift:58-67`; `HistoryView.swift:59, :73` |
| **H4** no more `fatalError` | `GhostLaneSchemaV1` + empty `GhostLaneMigrationPlan` (add V2 + a stage when a model changes in a non-lightweight way). Launch tries: saved store via migration plan -> in-memory store plus a visible orange banner ("could not open its saved data, this session is temporary ... saved data was left untouched") -> error screen. The files on disk are never deleted or renamed. | `GhostLaneApp.swift:12-77`; `Models/GhostLaneSchema.swift` |
| **AS1** screen timeout | `ScreenAwakePolicy`: while only armed (waiting at a route start) the screen stays on for 12 min after the last movement (fix moved >= 20 m) or after opening/returning to the app; then Auto-Lock applies. A drive in progress always keeps it on. A timer re-checks when the timeout is due (no fixes arrive while parked). | `StartDetector.swift` (bottom); `DriveCoordinator.swift:200-218` |
| Pauses decode | `ActiveDriveState` moved to `Logic/ActiveDriveState.swift` with a tolerant decoder (`pauses`, `lastFixAt`, `points`, `distanceMeters` optional). | `Logic/ActiveDriveState.swift:36-48` |
| Live distance across a pause | New pure `ActiveDriveState.appendFix`; the live distance skips the jump across a pause, same as the saved distance. | `ActiveDriveState.swift:51-64`; `DriveCoordinator.swift:621` |
| Network error card | Code 2 now reads "No network right now (Airplane mode?). GPS timing still works; this clears on its own." (still shown, cleared by the next fix; no "code" text). | `LocationAccessPolicy.swift:55` |
| Debounce `syncGeofences` | Route edits still call `syncGeofences()` (always rebuilds, resets detector). Foreground only rebuilds if the last rebuild is over 60 s old and no drive is running, and does not reset the detector. | `DriveCoordinator.swift:240-262, :167` |

### Test changes
- `testPausedRunCannotBeBestOrGhost` (my own test from the first pass) asserted `count == 2` and that a paused-only route still shows a "best". Both contradict H3 and were changed to `count == 1`, `excludedCount == 1`, and `RouteStats(drives: [paused]) == nil`. The 24 original tests are untouched.
- `testOverduePastTypicalCancelsAnyDrive` still passes unchanged (its drive has been standing still for 30 min, so it is cancelled); the T3 behaviors are tested separately.

### New tests (`ReCheckFixesTests.swift`, 20)
T1/B1: first fix at B after a manual or externally started drive does not start (x3, incl. back-to-back A->B then B->A). T2/B2: stationary phone accepts a 90 s old fix, rejects moving/unknown/over 2 min, debounce still applies. T3/H1: overdue and moving is kept; stalled is cancelled; hard cap; overdue at the destination is finished and saved. T4/H2: stationary loop rejected, real loop accepted, jitter-only loop rejected. T5: short route (600 m, 150 s) finishes on arrival, early pass of a long route does not, parked arrival works. T6/H3: stats and prediction ignore paused runs; no stats when all are paused. T7: live distance equals saved distance across a pause. T8: old snapshot decodes. AS1: screen policy. Network message. (T9 is the H1 tests above.)

### Behaviors to know about
- Manual **Stop** far from the pin still discards the drive (not changed; "Save anyway (not a ghost)" is an open suggestion).
- A report tap with no usable fix waits up to 4 s; the status line says "Getting a fresh GPS fix..." and then logs or says why not.
- Overdue-but-moving drives can now run up to 4 h or 2 x cap before being cancelled; a false start that keeps driving is still caught by `noProgress`/`returnedToStart` (auto starts) earlier.
- The screen-awake clock restarts when the app is opened, so after 12 idle minutes the screen can sleep, then wakes normally.

### Unverified (no Mac)
`requestLocation()` delivery to `didUpdateLocations` with updates already running; `onChange(of:)` in `DriveView`; `Schema(_:version:)` + `ModelContainer(for:migrationPlan:)` and the `VersionedSchema` conformance compile; in-memory fallback banner layout; the `ghostEligible` migration from an older install (DT2). `docs/compliance-review.md` and `docs/privacy-review.md` still describe Always and background (not edited; PM's call).

### Re-check list for the Test Engineer
B1: TM1/TM2 manual and auto drive on an auto-detect route, then wait at B for 2 min: no new drive; then the return trip auto-starts. B2: PR1/P0 parked report right after stopping and after 3 min parked (expect ~1-4 s wait then logged); a report while driving; airplane mode report. H1: TM9 short route finishes by itself; a 90 min slow drive is kept; parked 2 min inside the end circle after a long route finishes. H2: loop route, stationary Start then Stop at 30 s is rejected. H3: History/Plan/Drive with a paused run. H4: force a store failure (e.g. temporarily rename a model property in a debug build) and confirm banner not crash. AS1/BT5: park 15 min with the app open; screen sleeps. GP3/GP4 airplane mode card.
