# Re-check: Phase 2 round 3 fixes (group b, R3) and group (c) privacy Mediums

Test Engineer. Wed Nov 4, 2026 (America/New_York). Against `docs/phase2-group-b.md` (R3 section) and `docs/phase2-group-c.md`.
Tree: `299a01d` (group b) plus uncommitted R3 fixes and group (c). No code edited; the only file I wrote is this one.
All builds and tests ran in a copy at `/tmp/gl-copy` (the generator was also run only there). Swift 6.2 on Linux. No Xcode: SwiftUI, SwiftData, CoreLocation, UIKit and file protection were **read, not compiled or run**.

## Verdict: **CONDITIONAL PASS** (pending Codemagic simulator and device checks)

No blockers. Every R3 fix and every group (c) item is in the code and does what the write-up says **except where noted below**. Four Mediums should be fixed before the device round, because they touch the exact things the fixes were meant to protect (a finished drive must not be lost, Discard must not work while moving, and the schema/store claims):

| ID | Sev | One line |
|---|---|---|
| R4-M1 | Medium | "finish after unlock using the last fix time" does not hold: the return-to-screen handler marks the run paused (or cancels it after 5 min) **before** the deferred finish runs |
| R4-M2 | Medium | The "no Discard while moving" lock is UI-only and 2 s stale. Dialogs opened at a standstill keep a live Discard button once the car moves |
| R4-M3 | Medium | `GhostLaneSchemaV1` is the live class, the plan has no stages, and its comment says new defaulted properties "migrate automatically". Not safe once a store of an older shape exists |
| R4-M4 | Medium (conditional) | The store moved to a new path and the old `default.store` is neither migrated nor deleted. If any earlier build ever ran on a device, its GPS history stays unprotected and in backups |

Low: R4-L1 to R4-L8 (below). Open from the Security Tester and still open: PrivacyInfo.xcprivacy (needs a generator change, see section 6).

## 1. Claim 1: tests and typecheck

| Check | Result |
|---|---|
| `cd ci/logic-tests && swift test` | **PASS 106/106, 0 failures.** Per suite: DrivePolicy 24, DriveSafety 16, GhostComparer 5, LocationAccessPolicy 6, PredictionEngine 11, ProtectedStorage 6, ReCheckFixes 20, ReportPolicy 5, SightingAnalyzer 8, StartDetector 5 |
| Count arithmetic | 95 before + 5 new DriveSafety (`testLevelWithGhostShowsZeroAndEvenCaption`, `testStopWhileMovingNever...`, `testDuplicateTapIsSilent...`, `testNotCountedLabels`, `testEditorClosedMessage`; 11 to 16) + 6 ProtectedStorage = 106. Matches the claim |
| Package build and tests, Swift 5 mode (`-Xswiftc -swift-version -Xswiftc 5`) | Clean |
| Package build and tests, Swift 6 mode (`... 6`; verbose log shows `-swift-version 6` on the targets) | Clean (build only; forced Swift 6 test *execution* crashes in SwiftPM's runner as in earlier rounds, not project code) |
| Typecheck of `DriveCoordinator`, models, views, `GhostLaneApp` | **Not reproduced by me.** They need CoreLocation, SwiftData, UIKit. The Developer's stub typecheck is not in the repo. Codemagic is the first real compile of the group (c) SwiftData and UIKit calls |

**Test diffs.**
- Against `29e68c1`: `GhostComparerTests`, `PredictionEngineTests`, `SightingAnalyzerTests`, `TestSupport` have **no diff** (the 24 originals: 5 + 11 + 8). `git diff 29e68c1 --numstat -- GhostLaneTests` shows 0 deleted lines in every file. The three other test files were added after that commit (additions only).
- Against `299a01d` (committed group b): the only modified test file is `DriveSafetyTests.swift`. Complete list of changed or removed assertions: **exactly one**.
  - `DriveSafetyTests.swift:35` (`testGhostDeltaCaptionAndSize`): `XCTAssertTrue(GhostDeltaStyle.isAhead(0))` became `XCTAssertFalse(GhostDeltaStyle.isAhead(0))`. It was the Developer's own test, and the new semantics (a level delta is neither ahead nor behind) justify it. Neighbouring assertions are unchanged: `isAhead(-12)` true, `isAhead(0.5)` false, captions "ahead of ghost" / "behind ghost".
  - Nothing removed. 5 tests added in this file; `ProtectedStorageTests.swift` is new and untracked, so git does not diff it.

## 2. Claim 2: build hygiene

- `git diff f8302d5 -- project.pbxproj`: 20 added lines (5 files x 4 entries: BuildFile, FileReference, group child, Sources-phase line): `DriveSafety.swift`, `DriveSafetyTests.swift`, `ReCheckFixesTests.swift` (the 12 lines already in commit `299a01d`) plus `ProtectedStorage.swift`, `ProtectedStorageTests.swift`. `git diff 299a01d` is exactly the 8 uncommitted lines for the two group (c) files. No deletions.
- Files on disk vs pbxproj: 29 app sources (`GhostLane/**.swift`) and 8 test sources (`GhostLaneTests/*.swift`). Each has exactly one `PBXFileReference`. The app Sources phase lists 29 files and the test Sources phase lists 8, with the right membership. `ProtectedStorage.swift` is in the app target only; `ProtectedStorageTests.swift` is in the test target only. **PASS.**
- Generator (only in `/tmp/gl-copy`): `--help` prints usage, exit 0, file md5 unchanged. `--bogus`, `-h extra`, `foo bar`: exit 2, usage on stderr, md5 unchanged. No argument: "Generated project with 29 app sources, 8 test sources", exit 0, output `cmp`-identical to the working-tree pbxproj and to the real repo file. **PASS.** I did not run it in `/workspace/GhostLane`.

## 3. Claim 3: R3 fixes

### R3-M1 Stop above the fold: **Met on paper (estimate, not measured)**
Hidden while driving: header, open-app note, route picker (`DriveView.swift:26-32, 46-48`). Inline title (`:71`). Report row `minHeight: 68` (`:341`), `.dynamicTypeSize(...xLarge)` on that button only (`:343`). Pinned inset = 6 + 68 + 6 = **80 pt** (`:78-87`). With the snackbar: + 8 spacing + 76 (Undo 60 + 16 padding, `:381, :386-387`) = **164 pt**.

Card content from the top of the scroll view to the bottom of Stop, default text (Large), active drive with a ghost:
16 scroll padding (`:67`) + 16 card padding (`Theme.swift:21`) + 44 header row (`:240`) + 14 + hero 72 pt line ~86 + 2 + caption title3 ~24 (= 112) + 14 + stopwatch title ~34 + 14 + distance footnote ~18 + 14 + Stop 72 (`:211`) = **368 pt**. (The 14 pt gaps are the card's `VStack(spacing: 14)`.)

| Device | Top bar | Fold line (screen height - tab/home - pinned) | Stop bottom | Margin, no snackbar | Margin, snackbar up |
|---|---|---|---|---|---|
| iPhone SE 375x667, default | 20 + 44 = 64 | 667 - 49 - 80 = 538 (454 with snackbar) | 64 + 368 = **432** | **+106 pt** | **+22 pt** |
| iPhone SE, xLarge (hero scales to ~76 pt, line ~91; content ~383; Stop stays 72; report row stays 68) | 64 | 538 / 454 | 64 + 383 = **447** | **+91 pt** | **+7 pt (tight, likely clipped)** |
| 6.1" 393x852 (Dynamic Island), default | 59 + 44 = 103 | 852 - 83 - 80 = 689 (605) | 103 + 368 = 471 | +218 pt | +134 pt |
| 6.1", xLarge | 103 | 689 / 605 | 486 | +203 pt | +119 pt |

Reading: Stop is above the fold on an SE at default and xLarge when no snackbar is showing, and with the snackbar at default size. At xLarge with the snackbar up (about 6 s after a report) it is at the edge. Button chrome of a `.large` bordered-prominent button (0 to ~20 pt around the 72 pt label) is not in these numbers. If a geofence/location issue card is also showing (~80 to 90 pt) the SE margin without snackbar is ~20 pt and Stop is clipped with the snackbar. Only the report button is Dynamic-Type-capped: the hero and stopwatch keep scaling, so at roughly AX4 and above Stop will spill below the fold on an SE (rough extrapolation). The old estimate was 450 pt to the top of Stop and 130 pt pinned; the new numbers are about 295 pt (= 360 - 64) and 80 pt. Needs the simulator check (below).

### R3-M2 Stop while moving: **Partially met, see R4-M2 and R4-L5**
`DriveSafety.stopAction` (`DriveSafety.swift:41-47`): `.save` and `.discard` finish instantly, `.offerSaveAnyway` while moving is `.blockedMoving`. `DriveCoordinator.requestStop` (`:437-445`) shows the snackbar "Pull over to stop. Stopping here would not save a normal run." via `reportNotice` (error haptic and announcement from the report button's `onChange`). Test `testStopWhileMovingNeverOpensSaveAnywayButSavesAndDiscardsStayInstant` covers the three decisions.

Every path that can discard or end a drive:

| Path | Moving check? | Verdict |
|---|---|---|
| Stop, decision `.offerSaveAnyway` | yes (`blockedMoving`) | OK |
| Stop, decision `.save` | n/a (saves) | OK, by design |
| Stop, decision `.discard` (noTrack, tooShort, impossiblyFast) | **none**: finishes instantly with one tap, irreversible | R4-L5 |
| Stop with the route gone (`requestStop` guard, `:420`) calls `finishDrive()` | none | edge, same as above |
| "..." menu then "Discard drive..." then confirm (`DriveView.swift:236, 171-173`) | menu `.disabled(moving)` only; `moving` is `@State` refreshed every 2 s, starts `false`; the dialog's Discard button calls `coordinator.cancelDrive()` which has no check | R4-M2 |
| "Save anyway?" dialog, Discard button (`DriveView.swift:223`) | dialog is only opened when not moving, but it stays open if the car starts moving; button calls `cancelDrive()` unchecked | R4-M2 |
| Save anyway (`saveStopOfferAnyway`) | saves, not destructive | OK |
| Automatic: `runGuard` cancel (false start, runaway, stall), `applyReturn` over 5 min, `restoreActiveDrive` gap, arrival finish | automatic, by policy | OK, not user input |
| Delete/edit the active route | blocked by `RoutesView` while a drive is active (group b) | OK |

### R3-M3 duplicate tap: **Met**
`reportPolice` (`DriveCoordinator.swift:599-604`): for `.duplicate`, `ReportNotice.showsRefusal` is false, so `reportNotice` is not assigned. The haptic and the VoiceOver announcement are both triggered only by `.onChange(of: coordinator.reportNotice)` (`DriveView.swift:352-364`), so no notice change means no haptic and no announcement; the `.task(id: notice.id)` timer and the Undo for the original stay. `reportPolice` has no other caller that haptics. Ordering in `ReportPolicy.decide`: a stale or missing fix is judged before the duplicate rule, so a duplicate tap on a moving phone with an old fix would request a fresh fix and show "Getting a fresh GPS fix..." in place of the Undo (edge, only when the fix is older than 15 s and the phone is not stationary). Gap: R4-L4 (no feedback at all between 6 s and 10 s).

### R3-M4 Menu out of the TimelineView: **Met in structure, device check needed**
The Discard `Menu` is a plain view (`DriveView.swift:234-244`). The only `TimelineView` left is the stopwatch (`:256`), a sibling, so its 1 s tick re-renders only itself. The 2 s `Timer.publish(...).autoconnect()` (`:15`) with `.onReceive` (`:73-76`) only assigns `moving` when the value flips, so it invalidates the body only then (when moving starts the menu is disabled, which is the point). Not re-rendering the parent is therefore satisfied for this timer. Still re-rendering the Menu's parent: the existing 30 s `clock` (`:17, :72`) assigns `now` every tick, which re-runs `DriveView.body`, and `coordinator.active` is re-assigned on every GPS fix. Rebuilt with the same identity, an open Menu normally stays open, but that is unproven (device check). Timer invalidation: `.autoconnect()` publishers are cancelled when the subscriber goes away. `DriveView` lives inside a `TabView` and is not removed while the app runs, so the 2 s timer runs for the whole foreground session, even with no drive (cheap, but see R4-M2/R4-L6 for the stale `moving`).

### R3-L1 `savedAnyway` and labels: **Met**
- `Drive.savedAnyway: Bool = false` (`Drive.swift:23`), initializer default `false`, set from `finishDrive` (`DriveCoordinator.swift:392-395`).
- Labels: `NotCountedReason.stoppedEarly.label` = "Not counted (stopped early)", `.paused.label` = "Not counted (paused)" (`DriveSafety.swift:67-83`), used in the History row (`HistoryView.swift:123-127`), summary "(1 stopped early, 2 paused not counted)" (`:59-62`) and detail (`DriveDetailView.swift:67`). Test `testNotCountedLabels`. A `savedAnyway` run is always `stoppedEarly`, even if it was also paused (the first rule wins). Fine.
- Still excluded from best, average, worst, ghost and predictions: `ghostEligible: !savedAnyway && policy.isGhostEligible(...)` (`DriveCoordinator.swift:392`) so `Drive.record.ghostEligible` is false, and `DriveRecord.countable` / `RouteStats` / `PredictionEngine` / `SavedRoute.ghostDrive` use that flag (verified in the round 2 re-check, untouched, and `ReCheckFixesTests.testRunSavedAnywayIsNeverCountedOrGhost` still passes). `wasBest` requires `ghostEligible`. The new field is display-only; nothing keys stats on it.
- **Schema change in V1 (the question).** See R4-M3. Short answer: for this build there is no store-open risk, because the store now opens at a **new path** (`Application Support/GhostLane/GhostLane.store`), so no existing on-device store of the old shape is ever opened. Beyond this build, adding a defaulted property to a class that `GhostLaneSchemaV1` points at is not covered by the plan: SwiftData's staged-migration step compares the on-disk model hash with the hash of each schema in `schemas` and, with no match, fails with "Cannot use staged migration with an unknown model version" (documented in developer forums; I could not run it here). In this app that failure falls into the in-memory fallback with the banner: the old file is untouched (no data destroyed), but the user sees empty history and drives are blocked. Whether a one-schema plan with `stages: []` would instead infer a lightweight migration is **unverified**; the code comment at `GhostLaneSchema.swift:12` asserts it with no test. A `Bool` with a default is lightweight-eligible in Core Data, but that is not the same as passing the plan's hash match.

### R3-L2 discard reason in the snackbar: **Met**
`finishDrive` rejection branch sets `reportNotice = ReportNotice(kind: .refused, message: why.message)` (`:383-384`), giving the error haptic and announcement, plus `statusMessage`. It replaces a visible Undo snackbar, acceptable. It also fires for automatic finishes that get rejected (`runGuard` `.finishAtDestination`), which can buzz unprompted; rare.

### R3-L3 delta under 0.5 s: **Met, both signs and the boundary**
`GhostDeltaStyle.state`: `abs(delta) < 0.5` is `.even` (`DriveSafety.swift:93-96`); `signedDeltaString` drops the sign when the rounded total is 0 (`TimeUtils.swift:67`). I traced: +0.49 and -0.49 give "0:00" and "even with ghost"; +0.5 gives "+0:01" and behind; -0.5 gives "-0:01" and ahead (`Double.rounded()` rounds half away from zero), so the number, the sign and the caption always agree. Test covers 0, ±0.4, 0.49, ±0.5. Nit: spoken text for 0.5 to 1.49 s says "1 seconds" (grammar), `DriveSafety.swift:114-115`.

### R3-L4 editor-closed banner: **Met**
`DriveSafety.editorClosedMessage` "A drive started, so the route editor was closed. Unsaved edits were not kept." is appended to the Routes banner (`RoutesView.swift:97-99`); `onChange(of: locked)` closes sheets (`:63-71`) and the editor also dismisses itself. The banner exists only while a drive is active and the Routes tab is on screen; a driver on another tab never sees it (cosmetic).

## 4. Claim 4: group (c) privacy

| Requirement | Verdict | Evidence |
|---|---|---|
| Store in `Application Support/GhostLane/`, `NSFileProtectionComplete`, re-applied after open incl. `-wal`/`-shm` | **Met in code, unproven on device** | `ProtectedStorage.swift:25-31, 44-56, 58-64, 107-117`; `GhostLaneApp.swift:36-41`. `reapply()` is **non-recursive**: see R4-L2 |
| Folder failure falls back to the in-memory store with the banner, never an unprotected location | **Met for create failure, partly for others** | `GhostLaneApp.swift:36, 47-52`: only a thrown `createDirectory` falls back. A failed protection or exclusion call returns `false` and is ignored (R4-L2) |
| Folder and files excluded from backup; `cloudKitDatabase: .none` | **Met in code** | `ProtectedStorage.swift:119-131`, `GhostLaneApp.swift:38-39` |
| Snapshot in `ActiveDrive.json`, complete protection; old UserDefaults key deleted every launch, old snapshot dropped | **Met in code** | `ProtectedStorage.swift:74-82` (`.atomic` + `.completeFileProtection` on iOS), `DriveCoordinator.swift:144` (`removeLegacyDefaults()` in `configure`), `:555-570`. `configure` is called only if a container exists (`GhostLaneApp.swift:21-23`), so if even the in-memory store fails the key is not deleted (R4-L7) |
| Place-search region on a 0.25 degree grid; nothing else sends precise coordinates | **Met** | `SearchPrivacy.coarsened` (`ProtectedStorage.swift:144-150`), used at `RouteEditorView.swift:219-224`. Grep for `URLSession|ShareLink|UIActivityViewController|fileExporter|Transferable|NSItemProvider|UIPasteboard|CloudKit|MFMail|NWConnection|WebKit|.csv|.gpx`: the only code hits are `cloudKitDatabase: .none` and `MKLocalSearch` (allowed). No `CLGeocoder`, `MKDirections`, `MKMapItem`, `Link`, `openURL`. Map tiles still go to Apple for whatever area `Map` shows (route editor, drive detail, police map with `UserAnnotation`); that is inherent and disclosed only in `docs/`, not in the app (R4-L8) |
| `finishDrive` waits while protected data is unavailable, then finishes after unlock using the last fix time | **NOT met as claimed** | `DriveCoordinator.swift:362` blocks correctly, but the resume order defeats it: **R4-M1** |
| Snapshot saved on `protectedDataWillBecomeUnavailable` | **Met** | `DriveCoordinator.swift:132-135` and again in `setForeground(false)` (`:197-200`, skipped if already locked) |

### KEY RISK: SwiftData and snapshot access while the phone is locked
I traced every entry point. Protected data is checked in only two places (`finishDrive`, `persistActiveDrive`); everything else relies on `try?`.

| Entry point | While locked | Crash risk | Data loss risk |
|---|---|---|---|
| `didUpdateLocations` -> `handle(locations:)` | Appends points to `active` **in memory** (`:709-717`), so fixes that arrive in the few seconds around the lock are kept in the in-memory state. `persistActiveDrive` is skipped. `fetchRoute` returns nil (fetch throws, swallowed), so the arrival check and `runGuard` quietly do nothing | No (no `try!`, no force unwrap) | No while the process lives. Killed while locked = loses up to ~14 unsnapshotted points (the snapshot from `willBecomeUnavailable` stays) |
| Location updates **after** lock | `setForeground(false)` calls `stopUpdatingLocation` and there is no background mode, so no fixes are collected while locked. "Buffered fixes" only means the window before suspension | n/a | By design a gap, handled as a pause (`pauseVerdict`) |
| Region callbacks `didExit/didEnterRegion` -> `handleExit/handleEnter` | `fetchRoute` nil, so nothing starts or finishes. Cannot arrive when suspended anyway | No | An end-circle entry in that window is dropped; the GPS arrival check or guard picks it up later (but see R4-M1) |
| 30 s guard task / `runGuard` | Route fetch nil, returns. Task is suspended with the app | No | No |
| `finishDrive` | Returns at the top; the drive stays active (before the `defer`, so no state is cleared) | No | **Yes, see R4-M1** |
| `persistActiveDrive` | Skipped; but `pointsSincePersist = 0` is reset **before** the guard (`:544`), so the counter says "saved" when it was not (R4-L3) | No | Stale snapshot after unlock for up to 15 points |
| `rebuildGeofences` / `refreshPatterns` | Read errors become `[]`: `rebuildGeofences` would stop all `gl-` region monitoring and clear `armedRoutes` (`:278-292`), `refreshPatterns` would clear warnings (`:666`). Only reachable if called while locked, e.g. `setForeground(true)` before the unlock completes or a late authorization callback | No | Auto-start silently off until the next rebuild (R4-L3) |
| Report tap, Undo, Stop, Discard | Need the screen on, so unlocked | n/a | n/a |
| Notifications and background tasks | None exist (no `UNUserNotificationCenter`, no `BGTask`; SC1 below) | n/a | n/a |
| SwiftData autosave on scene change | `mainContext` autosave may try to write when the scene goes to background right after the lock; the app has no pending edits at that moment (all saves are explicit and immediate), so nothing to lose. If it does fail the error is swallowed | Unknown (device) | Unknown |
| App launch while locked | `openStore` does not wait for `isProtectedDataAvailable`; an unreadable store lands in the in-memory fallback with the "temporary data" banner (files untouched). No background launch mode exists, so this needs a prewarm or an odd launch | No | No (files untouched), but a scary banner |
| `cancelDrive` / `endActiveDriveState` | Deletes `ActiveDrive.json`: deleting a directory entry should not need the file key (unverified on device) | No | No |

Also relevant: Complete protection with an **open** SQLite connection is the classic setup that produces SQLite `disk I/O error` (code 10) or `authorization denied` when the device locks, including in apps that remain running (reports on GRDB, Amplify, Core Data forums). Those are errors, not crashes, unless the caller uses `try!` (this app does not). The Developer's own fallback (`completeUnlessOpen`) is the same fix those reports recommend. My view: keep Complete only if the device lock test (below) is clean for SwiftData reads after unlock and the "arrival right before lock" test passes; otherwise change the one constant to `completeUnlessOpen` as the Developer already planned.

**SC1: PASS.** `grep -rn -i "always|requestAlways|allowsBackgroundLocationUpdates|UIBackgroundModes|showsBackgroundLocation" GhostLane project.yml codemagic.yaml`: no `NSLocationAlways...` key, no `requestAlwaysAuthorization`, no `UIBackgroundModes`, no `allowsBackgroundLocationUpdates`. The hits are the enum cases `.authorizedAlways` / `LocationAuthState.always` (read only) and comments. `Info.plist` has only `NSLocationWhenInUseUsageDescription`. Both background settings are removed, so they agree. Copy: `LocationAccessPolicy.openAppNote` "tracks your drive only while it is open on screen. If you switch apps or lock the phone, timing stops." No string promises background tracking.
**SC2: PASS.** Zero hits touching sightings, drives or locations. Allowed and listed: `MKLocalSearch` (`RouteEditorView.swift:217, 227`) and map tiles. No App Intent file exists yet.
SC3 note (group d, not in this scope): "geofence" is still user-visible in `DriveDetailView.swift:64` and `RouteEditorView.swift:148`.

### Privacy-review findings the Developer calls obsolete or open
- **Finding 2, premise (Complete would break background GPS writes): agree it is obsolete** (no background location mode). Its recommendation (protect the store explicitly) is what group (c) implements, but the replacement premise ("the app is suspended anyway, so Complete costs nothing") is not proven: see the key-risk table and R4-M1. Keep finding 2 itself open until the device checks pass; do not mark it closed.
- **Finding 4 (lock-screen notification text): agree obsolete.** No notification code or permission remains (`requestPermissions` asks only for When In Use). Re-open only if group (e) adds spoken or visual Siri output.
- **Finding 6 (background setup matches the strings): agree obsolete.** SC1 shows the plist, `project.yml` and code now agree on foreground-only.
- **Finding 5 (PrivacyInfo.xcprivacy, Low): agree still open, and it is a Gate 1 item** (test plan SC4 and DT4, Section 6). `find . -name '*.xcprivacy'` finds nothing. UserDefaults is used (`@AppStorage`, `selectedRouteID`), so declare `NSPrivacyAccessedAPICategoryUserDefaults` with `CA92.1`, `NSPrivacyTracking` false, no collected data types. I found no file-timestamp, disk-space or boot-time API calls, so those categories look unnecessary. Practical catch: `tools/generate_xcodeproj.py` hard-codes the app Resources phase to `Assets.xcassets` only (`:131`), so a manifest dropped into `GhostLane/` would be on disk but **not bundled** unless the generator is extended (XcodeGen picks it up automatically; the checked-in pbxproj, the primary path, does not).

## 5. New findings

### Mediums

**R4-M1. A drive that arrived right before the lock is paused or dropped, not finished with the last fix time.**
- Evidence: `DriveCoordinator.swift:362` (`finishDrive` returns while locked), `:182-196` (`setForeground(true)`: `applyReturn(from: away)` at `:187` runs **before** `runGuard()` at `:194`), `:206-224` (`applyReturn`: away over 15 s appends a pause, over 300 s calls `cancelDrive(.trackingGap)`; `DrivePolicy.swift:202-206`). There is no `protectedDataDidBecomeAvailable` observer (only `...WillBecomeUnavailable`, `:132`).
- Effect: park, the arrival fix lands in the lock window, `finishDrive` is skipped. After unlock: away 15 s to 5 min saves the run later as "Not counted (paused)" and never a ghost; away more than 5 min **discards the completed drive**. The Developer's doc says it finishes after unlock "using the last fix time"; that only holds for a lock shorter than 15 s.
- Fix: remember a blocked finish (`pendingFinishAt = arrival`), and on `protectedDataDidBecomeAvailable` and at the top of `setForeground(true)` (before `applyReturn`) call `finishDrive(arrival: pendingFinishAt ?? lastFixDate)`. Also ignore pauses that start at or after the arrival time when deciding `isGhostEligible`. Add a pure test in `Logic` (pause after arrival does not make the run ineligible). Add the device test "lock right at arrival".

**R4-M2. The Discard lock while moving is UI-only and up to 2 s late.**
- Evidence: `DriveView.swift:14` (`moving` starts `false`), `:15, :73-76` (refreshed every 2 s), `:243` (`.disabled(moving)`), `:171-173` and `:223` (dialog Discard buttons call `coordinator.cancelDrive()` with no check), `DriveCoordinator.swift:464-469` (`cancelDrive` has none; `isMovingNow` is only used by `requestStop`).
- Effect: (a) after the app opens or a drive starts, Discard is enabled until the first tick; (b) open "Discard this drive?" or "Save anyway?" at a light, the car pulls away, the destructive button still works; (c) a user can open the menu in the 2 s lag and confirm.
- Fix: put the rule in the coordinator (`discardByUser()` refuses with the "Pull over" snackbar when `isMovingNow`), use it from both dialog buttons, set `confirmDiscard = false` and call `dismissStopOffer()` when `moving` flips to true, and initialise `moving` from `coordinator.isMovingNow` in `.onAppear`.

**R4-M3. `GhostLaneSchemaV1` is the live class and the comment promises automatic migration.**
- Evidence: `GhostLaneSchema.swift:12-13` ("Adding a property WITH a default value ... needs none of this: SwiftData migrates it automatically"), `:14-19` (V1 = `SavedRoute.self, Drive.self, PoliceSighting.self`), `:21-24` (one schema, `stages: []`), `Drive.swift:21-23`.
- Effect: the first release written at the new path becomes "V1" with whatever shape it has. Any later edit of a live class changes the hash of "V1" while old stores carry the old hash, so the plan's version match fails (no match found, "unknown model version"), the app falls into the in-memory fallback and users see an empty app although the files are intact. Lightweight inference for a one-schema plan is unverified and the comment states it as fact.
- Fix: before the first build reaches a device with the new path, freeze the **current** shape as nested `@Model` copies inside `GhostLaneSchemaV1` and point the live typealiases at them (this is what the comment's own steps 1 to 3 say), change the comment, and for the next change add V2 plus a `.lightweight` stage. Add a Codemagic test that creates a store with the V1 shape and reopens it with V2 in the plan.

**R4-M4 (conditional). The previous store `default.store` is orphaned, not migrated or deleted.**
- Evidence: `GhostLaneApp.swift:36-39` (new URL); no code mentions `default.store`; Developer doc says "no earlier build is installed".
- Effect: if any TestFlight or device build of `f8302d5`/`299a01d` or earlier ever ran, its drives, routes and police reports are invisible in the new build, and the old GPS data stays in `Application Support/` with default protection and **in backups** (privacy findings 2 and 3 still true for that data). The test plan's DT2 and PS1 expect an install over a previous build.
- Fix: confirm with Anthony whether any build was installed. If none, delete `default.store*` and `.default_SUPPORT` at launch to be safe. If any was, copy the data once into the new store and then delete the old files, or tell him the data is gone.

### Lows

- **R4-L1. Duplicate tap leaves no feedback in a 4 s window.** `DriveSafety.swift:152-157` (snackbar 6 s) vs `ReportPolicy.swift:14` (debounce 10 s): a second tap at 6 to 10 s is silently refused with nothing on screen. Fix: when `reportNotice` is nil, show a quiet "Already logged" notice (no haptic, no announcement).
- **R4-L2. Protection and backup-exclusion failures are ignored, and `reapply` is not recursive.** `GhostLaneApp.swift:36` treats `prepare()` as success unless `createDirectory` throws; `ProtectedStorage.swift:48-49` return values are dropped; `:50-56, :59-64` use `contentsOfDirectory` without recursion. SwiftData keeps `@Attribute(.externalStorage)` breadcrumb blobs (`Drive.swift:17`) in a hidden `.GhostLane_SUPPORT/_EXTERNAL_DATA/` folder next to the store; created after the first save, so it is not covered by the launch-time loop and depends on inheriting the parent's class. Fix: on iOS require `report.completeProtection && report.excludedFromBackup` before using the folder (else fall back to the in-memory store), walk the folder recursively (`enumerator`) in `prepare`/`reapply`, call `reapply()` again after `finishDrive` saves, and assert `.protectionKey` on one blob file in the device check.
- **R4-L3. Skipped writes and reads while locked look like success.** `DriveCoordinator.swift:544` resets `pointsSincePersist` before the lock check, so after unlock the next snapshot waits for 15 new points; `:290` and `:666` turn failed reads into `[]` (geofences stopped, warnings cleared). Fix: reset the counter only after a successful write, persist on `protectedDataDidBecomeAvailable`, and make `rebuildGeofences`/`refreshPatterns` return early when `!UIApplication.shared.isProtectedDataAvailable`.
- **R4-L4 (launch while protected data is unavailable).** `GhostLaneApp.openStore` does not check `isProtectedDataAvailable`; an unreadable store shows the temporary-data banner. Fix: if unavailable, wait for `protectedDataDidBecomeAvailable` before opening. Device check only.
- **R4-L5. Stop while moving can still discard a long run in one tap.** `DriveSafety.swift:44` returns `.finishNow` for every `.discard` reason, including `impossiblyFast` (one bad GPS fix) and `tooShort` (`DrivePolicy.swift:301-305`). Fix: treat any non-`.save` decision while moving as `.blockedMoving`, or at least route `impossiblyFast`/`tooShort` through a keep-driving prompt after the car stops.
- **R4-L6. The 2 s moving timer runs for the whole foreground session.** `DriveView.swift:15, :73-76`. Fix: gate the closure on `coordinator.active != nil` and reset `moving` to false at drive end.
- **R4-L7. Legacy-key cleanup is skipped if no container exists.** `GhostLaneApp.swift:21-23` calls `configure` (which calls `removeLegacyDefaults`) only when `opened.container` is non-nil. Fix: call `ProtectedStorage.removeLegacyDefaults()` once in `GhostLaneApp.init`.
- **R4-L8. Disclosure and simulator test.** (a) The note under the search field covers the search only; map tiles for the viewed area still go to Apple (inherent), disclosed only in `docs/phase2-group-c.md`. Say so in the privacy copy/App Privacy label. (b) `ProtectedStorageTests.swift:26-28` asserts `report.completeProtection` under `#if os(iOS)`, which is also true for the **simulator**, while `ProtectedStorage.swift:37` documents "always false off iOS (the simulator ... ignore file protection)". Whether `setAttributes(.protectionKey)` succeeds on the simulator is unknown, so Codemagic could fail this test for no real reason. Fix: `#if os(iOS) && !targetEnvironment(simulator)`.

## 6. Pending: not proven on Linux (do **not** count as passes)

**Codemagic simulator run (compile and tests):**
1. Real compile of `GhostLaneApp.swift` (`ModelConfiguration(schema:url:cloudKitDatabase:)`, `ModelContainer(for:migrationPlan:configurations:)`), `DriveCoordinator` (UIKit notifications), all R3 views; Swift 6 warnings.
2. `xcodebuild test`: 106 logic tests plus the Darwin-only assertions in `ProtectedStorageTests`: backup-exclusion on the folder and on `GhostLane.store`, `-wal`, `-shm` (`#if canImport(Darwin)`); the `.complete` assertion is iOS-only and may be meaningless on the simulator (R4-L8).
3. Simulator UI checks: Stop above the fold on iPhone SE (3rd gen) during a drive at default and xLarge, with and without the snackbar (R3-M1 numbers above); open "..." and leave it 35 s (R3-M4); double tap Report (first snackbar and Undo stay, no buzz); Stop with a simulated moving location (snackbar, no dialog); Stop parked mid-route (dialog); level delta; saved-anyway and paused runs in History and detail; start a drive with the editor open; first-run on an unmigrated store (new path created, folder present).

**Real device (only a phone proves protection):**
1. Class of `GhostLane/`, `GhostLane.store`, `-wal`, `-shm`, `ActiveDrive.json`, `.GhostLane_SUPPORT/_EXTERNAL_DATA/*`: `attributesOfItem[.protectionKey] == .complete`; all flagged excluded from backup; backup or Devices container download contains nothing from `Application Support/GhostLane/`; UserDefaults has no `ghostlane.activeDrive`.
2. **Lock tests:** start a drive and lock for 20 s, unlock: drive carries on as paused, no store errors, History still readable. Lock for 6 min: drive ends with the message, nothing saved by mistake. **Lock right as the car enters the destination circle (R4-M1), unlock after 30 s and after 6 min**: the run must finish with the arrival time, not paused and not dropped. Tap Report and press the side button at once. Watch Console for `disk I/O error` / `authorization denied` while the app is open and locked; if present switch to `completeUnlessOpen`.
3. Force a store failure: banner, drives blocked, no files created outside `GhostLane/`. Reboot, do not unlock, then open the app after unlock.
4. Route editor search with App Privacy Report: the request region centre is a grid point (a code read already shows it; the Privacy Report shows only domains).
5. Field tests from the plan still due for these groups: PR11, PS5, PM1/PM2, DT2 (install over a previous build; relevant to R4-M3 and R4-M4), UI1 to UI5 parked, AS1 to AS3.

## 7. Next
1. Developer: R4-M1 and R4-M2 first (both are small, and M1 needs a pure-logic rule plus a test); R4-M3 before any build reaches a phone at the new path; R4-M4 after Anthony confirms whether an earlier build was ever installed; R4-L items optional except R4-L8(b), which can break the Codemagic run.
2. Add `PrivacyInfo.xcprivacy` and the generator change (Gate 1, SC4).
3. I re-run `swift test` (expect 106 plus new tests), SC1/SC2, the pbxproj file comparison and the generator check in a /tmp copy, and re-read the changed code. Anthony pushes to Codemagic; a clean compile plus the checks in section 6 move this to PASS.

---

# R4 re-check (Wednesday Nov 4, 2026, America/New_York)

Scope: the R4 work (uncommitted) on top of group (c) `bba7566`. Fresh copy in `/tmp/gl-copy` (deleted and re-copied) for tests and for the generator; nothing was run in the repo.

## Verdict: CONDITIONAL PASS

No blockers and no mediums. Every R4-M1..M4 and R4-L1..L8 claim holds in code and in the 120 logic tests. The condition: the items under "Pending" (a real Xcode compile of the SwiftData schema and the views, plus device checks) have to pass before this is called done. They cannot be proven on Linux. Eight new Low findings (R5-L1..L8) are listed below. None blocks the next group.

## 1. Tests
- `swift test` (Swift 6.2 toolchain, Linux, package `ci/logic-tests`): **120 of 120 pass, 0 failures** (106 existing + 14 new in `R4FixesTests.swift`). Built clean in Swift 5 and Swift 6 language mode.
- Diff against `29e68c1` (the 24 original tests): **zero changed lines. The 24 originals are untouched.**
- Diff against `bba7566`: only 2 existing tests changed. Every removed or changed line:

| # | File | Change | Judgement |
|---|------|--------|-----------|
| 1 | `DriveSafetyTests.swift` | test renamed `testStopWhileMovingNeverOpensSaveAnywayButSavesAndDiscardsStayInstant` to `testStopWhileMovingOnlyASaveIsInstant` | Legitimate. The old name described the old behaviour. Nothing refers to it. |
| 2 | `DriveSafetyTests.swift` | `stopAction(.discard(.noTrack), moving: true)` expected `.finishNow`, now `.blockedMoving`; 3 assertions added | Legitimate and stricter. It is the deliberate R4-L5 change: a Stop that would discard is refused while moving. The new asserts cover the other discard reasons and the not-moving case (still `.finishNow`). |
| 3 | `ProtectedStorageTests.swift` | guard `#if os(iOS)` became `#if os(iOS) && !targetEnvironment(simulator)` (line 26) | Legitimate (the simulator ignores file protection, so the assertion was a false fail), but it **narrows** the check. See R5-L6: the `.complete` assertion now runs on no CI target. |

- No assertion deleted. No `XCTSkip` or `XCTExpectFailure` added. No weakened tolerance.
- Quality of the 14 new tests: pure-logic tests are good (PendingFinish merge, `pausesBefore`, `canDiscard`, legacy-store removal scope, recursive `reapply`, `Throttle`, `isSecure`). Two are shallow (R5-L6): `testAwayAfterArrival...` only tests `shouldRun` and not the order inside `setForeground`, and `testDiscardIsRefused...` tests the pre-existing `canDiscard`, not `cancelDrive(byUser:)`.

## 2. Typecheck and project file
- My own stubs (`/tmp/rc-tc`, with the real nested `GhostLaneSchemaV1` structure, typealiases and `GhostLaneCurrentSchema`, not the Developer's fake enum): Logic + Models + `DriveCoordinator` + `AppStore` typecheck **clean in Swift 5 and Swift 6 mode**. The earlier Swift 6 complaint about `versionIdentifier` was my stub's non-Sendable `Schema.Version`. It is gone once the stub is Sendable (the real type is). `@Model`/`@Query`/`#Predicate` macros, SwiftUI views and `GhostLaneApp` are NOT compiled (no SDK); stubs only prove names, types and concurrency.
- Generator run in `/tmp/gl-copy` only: "31 app sources, 9 test sources". Output is byte-identical (`cmp`) to the checked-in pbxproj, and identical again on a second run. `--bogus` exits 2. Repo pbxproj unchanged.
- File list vs disk: 31 and 9 match exactly, none missing or extra, tests in the test target, app files in the app target.
- `PrivacyInfo.xcprivacy`: PBXFileReference (`text.xml`), in the app group, and in the app target's **Resources** phase (lines 11, 91, 218, 321). The Resources phase holds `Assets.xcassets` and `PrivacyInfo.xcprivacy`.
- XcodeGen `project.yml`: the `GhostLane` folder source includes the manifest, and XcodeGen puts unknown file types in Resources. This is only a fallback path (primary is the checked-in pbxproj). Unverified here (no xcodegen).

## 3. Medium fixes
**R4-M1 PendingFinish: PASS in code.**
- `runPendingFinish()` runs first in `setForeground(true)` (DriveCoordinator.swift:171), in `protectedDataBecameAvailable`, and in `runGuard` (line 572, which returns right after). `applyReturn` (line 230) runs only when `pendingFinish == nil`, so an arrived drive is never judged by the away rule.
- Pauses starting at or after the arrival are ignored (`DrivePolicy.pausesBefore`, `<` so exactly-at-arrival counts as after; a pause spanning the arrival still counts). Points after the arrival are dropped (`PendingFinish.points(upTo:)`). Tested.
- Double finish: foreground and `protectedDataDidBecomeAvailable` back to back cannot double-finish. Everything is `@MainActor`, the first run clears `pendingFinish`, the second sees `shouldRun` false (`driveActive` false). The deferred branch returns before the `defer` that ends the drive.
- Kill: the pending finish is **not** persisted (no field in the snapshot). See R5-L1.
- Stale pending plus a fresh finish while unlocked: arrival, `forceSave` and `reason` are not merged on that path. See R5-L2.

**R4-M2 `cancelDrive(reason:byUser:)`: PASS.**
- Refuses when speed >= 2 m/s on a fix at most 10 s old (`DriveSafety.canDiscard`, "fresh" = 10 s). A stale or missing fix allows the discard (tunnel or no signal: the person is not provably moving). Documented trade-off, see R5-L8.
- All user discards go through it: the Discard buttons use `byUser: true` (DriveView, both dialogs), and `stopAction` returns `.blockedMoving` instead of discarding (R4-L5). The automatic cancels in `runGuard`/`applyReturn` correctly bypass it (not a user action).
- `refreshMoving()` runs on appear (DriveView.swift:244) and on a 2 s clock. The Save-anyway/Discard dialogs close when moving starts (`onChange(of: moving)`).
- Remaining unguarded path: `requestStop()` with a route that no longer exists calls `finishDrive()` (DriveCoordinator.swift:484 to 486), which is not a discard by the user and cannot be reached by an ordinary tap. See R5-L8.

**R4-M3 schema: CONDITIONAL (needs a real compile).**
- `GhostLaneSchemaV1` lists all three models (`SavedRoute`, `Drive`, `PoliceSighting`). Models are nested via `extension GhostLaneSchemaV1 { @Model final class ... }`. Typealiases in `GhostLaneCurrentSchema` resolve for every use: `#Predicate` (DriveCoordinator 369, 714), `FetchDescriptor` (336, 761), `@Query` (Plan/Drive/Routes/History/Sightings views) and relationship key paths (my stub typechecks `\Drive.route` and `\SavedRoute.drives` in nested context). The container is opened with `Schema(versionedSchema: GhostLaneCurrentSchema.self)`.
- Web research: nesting `@Model` classes inside a `VersionedSchema` enum is the documented pattern in WWDC23/24 sessions and in community write-ups, usually shown with the class body inline. The "declare in an extension of the enum" form is also used in community samples, plus typealiases to the latest version (Hacking with Swift and forum posts). Apple's docs do not state it explicitly, so treat as valid but unproven for this project until Xcode compiles it. Known risk areas to watch: macro expansion in an extension of an enum, `#Predicate` through a typealias, and the entity name (`GhostLaneSchemaV1.SavedRoute` vs `SavedRoute`; entity names are the unqualified type names, so the store should be fine).

**R4-M4 legacy store: PASS.**
- `removeLegacyDefaultStore(in:)` runs only inside `if storage.reapply().failed == 0` after the new container opened (AppStore.swift:60 to 62). It removes only `default.store`, `-wal`, `-shm` and `.default_SUPPORT` in Application Support, and the new store lives in `Application Support/GhostLane/GhostLane.store`, a different folder and file name, so it cannot be reached. Tested (new store and an unrelated file survive; second call removes nothing).
- It is an irreversible delete with no migration. Fine if no build with real data was ever installed (the Developer says none). See R5-L7.

## 4. Lows and privacy finding 5
- L1 quiet "Already logged": PASS (`.info` kind, `duplicateNotice` returns nil while a snackbar is up, no haptic, auto-clears). The `switch notice.kind` in DriveView handles `.info`.
- L2 recursive `reapply`: PASS (enumerator at any depth, hidden files included, returns visited/failed; `isSecure` needs complete protection AND backup exclusion on device; AppStore falls back to the in-memory store with a banner). Caveats R5-L3 and R5-L4.
- L3 counters reset after a successful write, reads skipped while locked: PASS.
- L4 AppStore waits for protected data: PASS (`.waitingForUnlock` phase, observer, store opened once).
- L5 `stopAction` blocked while moving: PASS (see test change 2).
- L6 timer only during a drive: PASS in effect. The 2 s `Timer.publish` is still created, but `refreshMoving` does nothing without an active drive.
- L7 legacy-key cleanup in init: PASS (`AppStore.init` runs it on every launch).
- L8 note mentions map tiles: PASS (`SearchPrivacy.note`), and the test guard is fixed (but see test change 3).
- Privacy finding 5, manifest: valid plist (parsed with `plistlib`), `NSPrivacyTracking` false, no tracking domains, precise location not linked and not tracking, purpose App Functionality, UserDefaults `CA92.1` (correct for `@AppStorage`/`UserDefaults` of the app's own data).
- Other required-reason APIs: grep of `GhostLane/` finds no file timestamp APIs (`creationDate`, `modificationDate`, `attributesOfItem`, `stat`), no `systemUptime`/`mach_absolute_time`, no disk-space keys, no `UIDevice`/keyboard APIs. The new recursive `reapply` passes `includingPropertiesForKeys: nil` and reads only `isExcludedFromBackup`, which is not a required-reason API. So UserDefaults is the only category needed. Apple frameworks (SwiftData, MapKit) declare their own.

## 5. Regressions
- SC1 (no Always, no background modes, no `requestAlways`, `allowsBackgroundLocationUpdates`): still PASS. `Info.plist` has only `NSLocationWhenInUseUsageDescription`.
- SC2 (no network, share, export, notification, geocoder, CloudKit APIs): still PASS. The only network use is Apple Maps search/tiles, as documented.
- New code that writes to the store or snapshot while locked: none found. Active-drive persistence, geofence rebuild and pattern refresh are all guarded by `protectedDataAvailable`. The only unguarded new activity is the file-attribute pass in `reapplyProtectionIfDue` (R5-L4). Forward note for group (e): any App Intent / Siri report path writes with `reportPolice`, which has no lock guard, so it must be given one first.

## New findings (all Low)
**R5-L1 Pending finish is lost if the app is killed before it runs.** `PendingFinish` is memory only; `restoreActiveDrive` (DriveCoordinator.swift:640 to 660) then treats the old snapshot as a return from away (`applyReturn(from:)`, line 660) and can cancel a drive that had already arrived. Needs lock at arrival, a kill, and a later launch. Fix: persist `arrival` (and `forceSave`) in the active-drive snapshot once unlocked, or on restore check the last fix against the destination before applying the away rule.

**R5-L2 Stale pending finish plus a new finish while unlocked does not merge.** DriveCoordinator.swift:404 to 418: the unlocked branch uses `pendingFinishFix` but the `arrival` parameter (later), and `forceSave`/`reason` of the first request are dropped. Fix: run `PendingFinish.merged(existing:new:)` on this path too and use the merged arrival.

**R5-L3 One transient failure causes a false in-memory fallback.** AppStore.swift:60: any `failed > 0` from `reapply()` discards the container that opened fine. The item list is taken before the attribute calls, so a `-wal`/`-shm` file SQLite removes in between counts as failed. Fix: do not count items that no longer exist, retry once before falling back.

**R5-L4 Re-apply throttle has no trailing run and no lock check.** DriveCoordinator.swift:631: a save within 60 s of the previous re-apply (for example a report, then a drive finish) is skipped and nothing runs afterwards that session, so a new external-data file waits until the next launch (it inherits the folder class, so the exposure is small). Also `reapplyProtectionIfDue` does not check `protectedDataAvailable`; a lock between the save and the pass would produce failures and a spurious `protectionIssue`. Fix: schedule one deferred re-apply when throttled, skip while locked, and do the walk off the main thread.

**R5-L5 Manifest declares precise location as collected.** PrivacyInfo.xcprivacy:9 to 20. Nothing leaves the phone except coarse search text to Apple Maps, so by Apple's definition the app collects nothing. Declaring it conflicts with an App Store Connect label of "Data Not Collected". Fix (decision for Anthony): use an empty `NSPrivacyCollectedDataTypes` array and the matching "Data Not Collected" label, or keep both consistent the other way. Keep the manifest and the label identical.

**R5-L6 Test coverage gaps.** R4FixesTests.swift:37 to 43 does not test the order of `runPendingFinish`/`applyReturn`, and `byUser` refusal in `cancelDrive` has no test. ProtectedStorageTests.swift:26 now never runs the `.complete` assertion anywhere (neither CI simulator nor Linux). Fix: extract the foreground ordering into a pure function (like `stopAction`) and test it; add one device test or a manual device-check line for protection class.

**R5-L7 Irreversible legacy-store deletion.** AppStore.swift:62 deletes `default.store` and its siblings with no backup. Safe only if no build with real data was ever installed. Fix: Anthony confirms that once (open question from round 3, answer not on record), or move the files to `GhostLane-old` for one release.

**R5-L8 Discard allowed with a stale or missing fix.** `canDiscard(speed:fixAge:)` returns true when the last fix is older than 10 s. A user in a tunnel with a moving phone can discard. It is the documented trade-off, and the alternative traps people with no GPS. Also `requestStop()` with a missing route calls `finishDrive()` at DriveCoordinator.swift:484. Fix: optional, leave as is and keep the note, or treat a fix up to 30 s old as fresh.

## Pending for Codemagic and device (not counted as passes)
1. A real Xcode build of the app and test targets (macros `@Model`, `#Predicate`, `@Query`, views, `GhostLaneApp`, `AppStore` against the real SwiftData API: `ModelContainer(for:migrationPlan:configurations:)`, `ModelConfiguration(schema:url:cloudKitDatabase:)`, `ModelContext.didSave`). Swift 6 mode concurrency warnings in the views.
2. Nested-`@Model`-in-extension compiles, and a fresh install creates the store and fetches work.
3. `PrivacyInfo.xcprivacy` appears in the built `.app` (check the archive).
4. Device: store files have `NSFileProtectionComplete` (`.store`, `-wal`, `-shm`, `_EXTERNAL_DATA`) and are excluded from backup; the in-memory fallback banner appears if protection fails; the app shows "waiting for unlock" on launch after reboot before first unlock.
5. Device: lock the phone at arrival, then unlock: the drive saves with the right arrival time and no pause is recorded. Repeat with a force-kill in between (R5-L1).
6. Device: the Discard button and Stop are refused while driving (simulate with a location replay at 10 m/s) and work when stopped.
7. Xcode Privacy Report on the archive (Xcode > Product > Archive > Generate Privacy Report) matches the App Store Connect label (R5-L5).

## Git status at the end of this re-check
Only `docs/recheck-group-c.md` was written by me. All other modified and untracked files predate this re-check (the Developer's R4 work). No commits, no pushes, generator run only in `/tmp/gl-copy`.
