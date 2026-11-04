# Phase 2 group (a): independent re-check

Test Engineer, Nov 4, 2026 (ET). Checked against `docs/phase2-group-a.md` and `docs/test-plan.md` Section 5. No code was edited. Nothing is committed (`git status`: all group (a) work is uncommitted).

## Verdict: **FAIL** (2 blockers). After they are fixed, expect **CONDITIONAL PASS, pending the first Codemagic build.**

The logic work is mostly sound and the claims about removals, tests and counts check out. But two defects in the new code break things Anthony will hit on day one: a phantom auto-start after every manual or geofence-started drive, and a police-report fix-age rule that refuses reports whenever the car is stationary. The first one defeats the stated purpose of blocker 1 (a false start must not block the next real drive).

## Blockers

**B1. Phantom auto-start of the same route right after a drive ends (regression in group a).** Verified by reading and by a probe against the real `Logic/StartDetector.swift`.
- `DriveCoordinator.swift:509-515` (`handle`): `StartDetector.update` runs only while `active == nil`. `StartDetector.swift:22, :25-26`: "inside" is set true when a fix is inside the start circle and only flipped when a later fix is outside. A drive that starts by manual **Start drive** or by the **geofence exit event** (`handleExit`, `:558`) never tells the detector, so `inside[A→B]` stays `true` through the whole drive (the detector is not fed during the drive). When the drive ends at B and `active` becomes nil, the very next fix at B is "outside A's circle after being inside", so `update` returns true and `startDrive(route: A→B, auto: true)` fires **at the destination**.
- Probe: parked at A (`false`), then first fix at B after the drive: **`true`**.
- Effect: a bogus auto drive A→B is active at B. It blocks the real return trip B→A from auto-starting (`startDrive` guard `active == nil`, `handleExit` guard). `noProgress` does not catch it (it is already far from the start). It ends only by: a fix in the end circle after 180 s (arrival check then rejects it as too little distance with a confusing message), the 30 s guard hitting the overdue cap, or the >5 min away rule. Every manual drive (TM2, GH tests) on an auto-detect route triggers it; geofence-started drives trigger it whenever the region event beat the GPS detector.
- Fix (any one): feed the detector on every fix including during a drive (ignore the result while active), or call `startDetector.reset()` and mark `inside = false` in `startDrive` and in `endActiveDriveState`, or require the detector to see the user inside the start circle *after* the previous drive ended. Add a test: parked at A, start externally, finish at B, first fix at B must not start (recommendation T1 below).

**B2. Report fix-age rule refuses reports when the phone is stationary.** `DriveCoordinator.swift:435-446` with `Logic/ReportPolicy.swift:7, :35`; `DriveCoordinator.swift:208` (`distanceFilter = 10`).
- With a 10 m distance filter, CoreLocation delivers no updates while the car is stopped or parked. `lastLocation.timestamp` therefore ages, and after 15 s `decide` returns `.staleFix` ("GPS fix is out of date"). Parked reports (PR1, P0) and reports at a red light will be refused. `manager.location` has the same old timestamp.
- Fix: get a fresh one-shot fix at tap time (`manager.requestLocation()` and log when the delegate answers, with a short timeout), or drop the distance filter while no drive is active, or measure age only when speed shows movement. Keep the 15 s rule for the Siri path only if the same fresh-fix step exists. Add a test for "fix 90 s old, device not moving" (T2).

## High (fix before Gate 3, do not block the Codemagic build)

**H1. Legit slow drives are silently deleted; arrived-but-unfinished drives are deleted too.** `Logic/DrivePolicy.swift:135-140, :174`; `DriveCoordinator.swift:359-376` (30 s guard), `:544` (`elapsed > 180`).
- Cap = `max(2.5 × median, median + 20 min)`. Probe: median 30 min gives 75 min; median 10 min gives 30 min. A real 90 minute drive in an accident or snow is cancelled **mid-route** at the cap and never saved. That loses the data that matters most for predictions. Cancelling is not acceptable for a drive that is still moving toward the destination.
- Same cap discards a drive that did reach the destination but never auto-finished: routes under about 3 minutes (the `elapsed > 180` arrival rule at `:544` and `:570` is unchanged), or a drive whose last in-circle fix came before 180 s. With no fix inside the circle later (the 10 m filter means a parked car sends none), nothing finishes it; the guard eventually cancels it. TM9 therefore ends in a deleted drive, not just a manual Stop.
- Fix: before cancelling for `.tooLong`, if the last fix is within `endTolerance` of the destination, finish and save it (ghost-ineligible if suspicious); if still moving toward the destination, keep going (raise the cap or cap only when stationary for N minutes). Replace the fixed 180 s with "has been outside the end circle earlier in this drive, then entered it" (or `max(30 s, 0.4 × median)`).

**H2. Validity rules are vacuous when start and end are the same place (loops).** `DrivePolicy.swift:206-210`. Probe: route with start = end, a 25 s stationary manual drive returns `.complete` (distance rule is 0.6 × straight line = 0; destination check passes because the car never moved). The 61 s ghost bug is still open for loop routes. `returnedToStart` is disabled for routes with straight line ≤ 2 radius (`:181`) and `noProgress` waits 10 min. Fix: also require the track to have gone at least about 2 × radius away from the start (or path ≥ max(0.6 × straight line, 3 × radius)).

**H3. Paused runs still pollute stats and predictions.** `Logic/PredictionEngine.swift` and `Models/SavedRoute.swift:64` (`records` includes every drive); `RouteStats.swift` `average`, `worst`, `count` include them. A paused run's duration includes the away time (up to 5 min). `RouteStats.best` falls back to a paused run when no eligible run exists while `SavedRoute.ghostDrive` returns nil (inconsistent: "best" shows a time, there is no ghost). Fix: exclude `ghostEligible == false` runs from prediction and averages (or mark them), and make the fallback consistent.

**H4. Migration plus `fatalError` (finding 12).** `Models/Drive.swift:20` `var ghostEligible: Bool = true` has a default value, so SwiftData's automatic lightweight migration should add it without issue. `GhostLaneApp.swift:15` still has `fatalError` on container creation, with no `VersionedSchema`, no fallback, and `try? save()` swallowing failures (`DriveCoordinator.swift:327`).
- Severity: **Low today** (no TestFlight build exists yet, so there is no store to migrate from). **Medium to High from the second TestFlight build on**: any model change that does not migrate cleanly means a crash at every launch and no way to recover without deleting the app. Recommend before the first TestFlight upload: replace the `fatalError` with a recovery path (rename the bad store and start fresh, or show a message) and adopt `VersionedSchema` from V1 now. The `ghostEligible` migration itself must still be proven by installing an older build then the new one (DT2 on Codemagic/TestFlight; cannot be tested here).

## Non-blocking items

- **Live distance across a pause.** `DriveCoordinator.swift:528-530` adds the straight-line jump across the gap to `state.distanceMeters` (shown on the drive card). The saved distance is correct (`Breadcrumbs.length(of:excluding:)`), so the claim "no distance credited across a pause" holds for saved drives only. Compute the live distance the same way.
- **`ActiveDriveState.pauses` is non-optional** (`DriveCoordinator.swift:20`). Synthesized `Decodable` requires the key, so a snapshot written by the earlier build fails to decode and the stale key lingers in UserDefaults. Harmless (no build is installed); make it optional or add a custom decoder.
- **AS1 (screen awake while armed): acceptable with one change.** `updateIdleTimer` (`:196-200`) keeps the screen on while any auto-detect route start is within 3 km and the app is open. After parking at work, the return trip's start is under you, so the screen stays on all day if the app is left open (battery, heat, OLED wear). Judgment: keep it, but add a timeout (for example, allow Auto-Lock after 10 to 15 minutes without movement or drive, or only while charging) and say so in BT/AS tests. Re-test AS1 and BT5 after.
- **TM9 / short routes:** see H1. The Developer is right that the 180 s rule was not part of this group; the new overdue cancel makes it worse, so it must be handled with H1.
- **DS5 / relaunch behavior:** matches the plan. Terminate and reopen within 5 minutes resumes as a **paused**, ghost-ineligible run; later than 5 minutes ends it unsaved with the message. In the plan this is DS7 (terminate) and AS6; DS5 is the background-and-return run. Pause start is measured from the last GPS fix (`:425`), so a stationary stretch before the kill is counted as away time; fine, but record it.
- **Manual Stop far from the pin discards the drive** (`finishDrive` rejects outside 1.5 × radius, min 150 m). A big lot or a different entrance can lose a real run. Consider a confirm-while-parked "Save anyway (not a ghost)".
- **`didFailWithError` code 2 (network)** shows "Location problem (code 2)" (`Logic/LocationAccessPolicy.swift:357-365`). It is common in Airplane mode and clears on the next fix; add code 2 to the ignore list to avoid a scary card during GP3 and GP4.
- **`syncGeofences` runs on every inactive/active toggle** (`setForeground(true)`, `:154-165`), re-registering regions and resetting the detector, including mid-drive. Not harmful today; it will interact with B1 if the fix is "reset on foreground". Restrict to route changes and the first foreground.
- **Docs still say Always:** `docs/compliance-review.md` (lines 13, 21, 36-43, 68, 92-96) and `docs/privacy-review.md` (finding 2's reason for avoiding `.complete`, finding 6 "background setup matches"). They describe a state the app no longer has. For the PM: refresh or mark as superseded. Not a group (a) code blocker, since none of it ships in the app. `build-readiness.md` has a note at the top.

## Claim-by-claim check

| Developer claim | Result |
|---|---|
| 64/64 logic tests pass | **Confirmed.** `swift test` run here (Swift 6.2): DrivePolicy 24, LocationAccessPolicy 6, ReportPolicy 5, StartDetector 5, GhostComparer 5, PredictionEngine 11, SightingAnalyzer 8 = 64, 0 failures |
| 24 old tests unchanged | **Confirmed.** `git diff GhostLaneTests` is empty; the 3 old test files and `TestSupport.swift` keep their Oct 28 timestamps; the only new test file is `DrivePolicyTests.swift` (untracked). No assertion weakened. Logic changes the old tests exercise are additive: `GeoMath.swift` (`speed` optional, `length(of:excluding:)` default), `RouteStats.swift` (`ghostEligible` default true) |
| Swift 6 clean | **Compiles clean** with `-swift-version 6` (no warnings from project code; only SwiftPM's generated runner warns). **Running** tests with Swift 6 forced crashes in SwiftPM's generated test runner (`Could not cast value of type '@Sendable ...'` at `GhostLaneTests.swift:112`, before any test starts). That is a Linux/SwiftPM runner artifact of forcing the flag, not project code |
| Finding 19: Always and background removed together | **Confirmed.** SC1 below. No entitlements file exists |
| Blocker 1 rules (90 s return, 10 min no progress, 2.5× median, manual only overdue) | **Confirmed** in `DrivePolicy.runningVerdict`; checked every fix (`handle`), every 30 s (`startGuardLoop`) and on foreground (`setForeground`). "Auto-start resets after cancel" holds for detector-started drives only: see B1 |
| Blocker 2 ghost validity | **Confirmed** (`completion`, `ghostDrive`, `RouteStats`, `DriveDetailView`). Gaps: H2 (loops), H3 (stats fallback) |
| Finding 5 | **Confirmed**: Settings link, `monitoringDidFailFor` (correct signature), error codes match `CLError.Code`, region pre-check, speed `-1` to nil |
| Finding 20 spoken warnings | **Confirmed** `AVSpeechSynthesizer`; `notify()` and `UserNotifications` gone (grep). API use looks valid: `setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])`, `setActive(false, options: .notifyOthersOnDeactivation)`, `UIApplication.open(url)`, `openSettingsURLString` |
| Debounce and fix age | **Debounce confirmed. Fix age is broken for a stationary phone: B2** |
| Lifecycle (15 s / 5 min, relaunch rules) | **Confirmed** (`applyReturn`, `restoreActiveDrive`). `.inactive` correctly counts as on screen (`RootView.swift:22,25`) |
| Screen awake | **Confirmed**; see AS1 note |

## Compile-risk review (no Xcode here)

Read `DriveCoordinator.swift`, the models and the SwiftUI edits against the real APIs. I found **no definite compile errors**. Specific checks:
- `locationManager(_:monitoringDidFailFor:withError:)` signature matches (`CLRegion?`). `didFailWithError` and `CLError.code.rawValue` fine.
- `AVSpeechSynthesizerDelegate.speechSynthesizer(_:didFinish:)` as `nonisolated` hop to the main actor: fine. `duckOthers` also implies mixing with other audio; `.voicePrompt` is the right mode for speaking over navigation, CarPlay and Bluetooth. Real ducking and volume still need a device check.
- `CLMonitor` is not used; `CLCircularRegion` and `startMonitoring(for:)` are the classic APIs and valid. Whether region events reach a When In Use app while the app is open is unverified (the GPS detector backs up start; arrival is GPS-based).
- `UIApplication.shared.isIdleTimerDisabled` is assigned from `@MainActor` code; fine. `Task { [weak self] ... self?.runGuard() }` inherits the main actor; fine.
- `@Observable` plus `NSObject`, `private let speech`, tuple-array `@ObservationIgnored` property: fine.
- New `Drive`/`SavedRoute` members and `FetchDescriptor`/`#Predicate` usage unchanged in kind. SwiftUI edits are plain (`ForEach(coordinator.issues, id: \.self)`, button titles).
- `project.pbxproj`: hand-edited; I checked that every new file (4 Logic files, `DrivePolicyTests.swift`) has a file reference, a build file, a group entry and a Sources-phase entry, no duplicate IDs, no dangling references.
- Not verifiable here: SwiftData macros, actual SwiftUI type-check, simulator behavior.

## Section 5 group (a): tests run

| Test | Result |
|---|---|
| DL1 (`ci/logic-tests`) | **PASS** 64/64 (Swift 6.2, Linux) |
| DL7 (new pure rules) | **Partial.** Validity, false-start expiry, pause and distance-across-pause present and tested. Missing: short-route finish, loop validity (H2), detector-after-external-start (B1) |
| SC1 | **PASS.** Full-repo grep (excluding `.git`, `ci/logic-tests/.build`, `docs`, `TRACKER`, `RULEBOOK`) for `always|requestAlways|allowsBackgroundLocationUpdates|showsBackgroundLocationIndicator|UIBackgroundModes|background`: zero hits for the keys and APIs. Remaining hits are benign: `ALWAYS_SEARCH_USER_PATHS` (pbxproj, generator), `Color`/`.background` and `listRowBackground` styling, `LaunchBackground`, comments saying there is no background tracking, `backgroundedAt` variable, README sentences that say keep the app open, and read-only mapping of `.authorizedAlways` (`DriveCoordinator.swift:87,97`; `LocationAccessPolicy.swift`) in case iOS reports Always from an earlier grant. Info.plist and project.yml carry only `NSLocationWhenInUseUsageDescription` (accurate, "only while the app is open"). No `.entitlements` file. No references to removed APIs (`notify(`, `UNUserNotification`, `hasAlwaysAuthorization`) remain |
| SC2 (no share/network/export code) | **PASS** zero hits |
| DS2, DS5, DS6, DS7, DT3 | **Not runnable here** (no Mac). Required on Codemagic / TestFlight |
| Field: TM3, TM4, TM8, GH6, PM1, PM2, PM5, AS5 | **Not run** (need a car and a device). Code-level prediction: TM3, TM8, GH6, PM5, AS5 should pass; **TM1, TM2, GH tests will expose B1**; PR1 will expose B2 |

## Recommended extra tests (not written; Developer to add in `GhostLaneTests/`, Logic must be pure)

- T1. Detector after an external start: parked at A, manual or geofence start, finish at B, first fix at B must not start; and A→B then B→A back-to-back state machine.
- T2. ReportPolicy with a stationary phone (fix 90 s old, speed 0) accepts or asks for a fresh one-shot fix.
- T3. DrivePolicy: median 30 min, drive at 80 min still moving toward the destination is kept and saved (ghost-ineligible if desired); at-destination overdue drive is saved, not cancelled.
- T4. Loop route (start = end): a 25 s stationary drive is rejected; a real loop is accepted.
- T5. Short route (about 600 m, 150 s): arrival finishes without a manual Stop.
- T6. `RouteStats` and `PredictionEngine` exclude paused runs; "best" and `ghostDrive` agree when only paused runs exist.
- T7. Live distance across a pause equals saved distance (extract a pure `append(fix)` helper).
- T8. `ActiveDriveState` decodes an older snapshot without `pauses`.
- T9. Existing `testOverduePastTypicalCancelsAnyDrive` codifies H1; replace with the T3 behavior.

## What happens next

1. Developer fixes B1 and B2 (H1 to H4 strongly recommended in the same pass), adds T1 to T3 at least.
2. Re-run `cd ci/logic-tests && swift test` and SC1; I re-check B1, B2.
3. Then push to Codemagic (Anthony's call): DS1, DS2, DS5, DS6, DS7 and DT1 to DT3 decide the final verdict. A clean Codemagic compile and those simulator tests move this to PASS.

---

# Round 2 (re-check of the Developer's fixes for B1, B2, H1 to H4, AS1)

Date: Wed Nov 4, 2026 (America/New_York). No code edited. Nothing committed.

## Round 2 verdict: **CONDITIONAL PASS (pending Codemagic and device checks)**

B1 and B2 are fixed. H2, H3, H4 and AS1 are fixed. H1 is only partly fixed (Medium, see R2-M1). **No blockers.** Three things must happen before this counts as a clean PASS:

1. Add `ReCheckFixesTests.swift` to the Xcode test target (R2-M2). It is missing from the checked-in `project.pbxproj`, so Codemagic would not run the 20 new tests.
2. Decide R2-M1 (stall window), a one-line change.
3. Codemagic compile plus DS/DT tests, and the device tests in the table at the end.

## 1. Tests run by me

| Check | Result |
|---|---|
| `cd ci/logic-tests && swift test` (Swift 6.2, Linux) | **PASS 84/84, 0 failures** (24 originals, 40 in DrivePolicyTests, 20 in ReCheckFixesTests) |
| 24 originals unchanged | **Confirmed.** `git diff --stat -- GhostLaneTests` is empty for GhostComparerTests, PredictionEngineTests, SightingAnalyzerTests and TestSupport (they are unchanged against HEAD). The only edit is inside the untracked `DrivePolicyTests.swift`, which is the Developer's own file |
| The one changed assertion, `testPausedRunCannotBeBestOrGhost` (`DrivePolicyTests.swift:182-193`) | **Legitimate, not weakening.** Old test: paused-only drives fell back to the paused run as best. That contradicts H3 ("a paused run is excluded from every number"). New test is stricter: it asserts `count == 1`, `excludedCount == 1`, and `RouteStats(drives:[paused]) == nil`. The original check (best is the normal run, not the faster paused one) is kept |
| SC1 (no Always, `requestAlways`, `allowsBackgroundLocationUpdates`, `UIBackgroundModes`, `NSLocationAlways`) over `GhostLane/` and `project.yml` | **PASS**, zero hits |
| SC2 (no `URLSession`, `ShareLink`, `UIActivityViewController`, `fileExporter`, `UNUserNotification`) | **PASS**, zero hits |
| Probes against the real Logic files (`/tmp/probe`, `swiftc`) | Results in sections 2 to 6 |

## 2. B1 (phantom start at the destination): **FIXED**

Code: `DriveCoordinator.handle` (`:605-616`) feeds `StartDetector.update` on every foreground fix, also during a drive, and only honours the result when `active == nil`. `startDrive` calls `markStarted`. `handleExit` (geofence start) goes through `startDrive`, so it is covered too.

Probe (detector driven exactly as the coordinator drives it, routes A→B and B→A):

| Sequence | Result |
|---|---|
| Manual start at A, fixes at A, 400 m, mid, arrive B, drive finishes, first fix at B, second fix at B | **No auto start** (B1 gone) |
| Then leave B (500 m out) | **B→A auto-starts** (return trip works) |
| Geofence-start at A, mid, B, finish, fix at B | **No auto start** |

Notes:
- `rebuildGeofences(resetDetector: true)` on an authorization change (`:675`) clears detector memory. That only loses a "seen inside" flag, so it can cause a missed auto start, never a phantom one. Fine.
- The detector now also learns "inside" while a drive runs, so after a `returnedToStart` cancel at A the next departure auto-starts. Good.

## 3. B2 (stationary report refused): **FIXED**

`ReportPolicy` probe:

| Fix age, speed | Decision |
|---|---|
| 5 s, 20 m/s | accept |
| 60 s, 0 m/s | accept |
| 119 s, 0.5 m/s | accept |
| 130 s, 0 m/s | needs fresh fix (`staleFix`) |
| 20 s, 15 m/s (moving) | needs fresh fix |
| 60 s, speed unknown | needs fresh fix |
| 60 s stationary, duplicate 3 s ago, same spot | `duplicate` |

Flow review (`DriveCoordinator.swift:494-548`, `:599`):
- **Pending is never silently lost.** `requestFreshFixForReport` sets `pendingReport`, calls `requestLocation()`, and starts a 4 s timeout. Either `handle()` receives the fix and calls `finishPendingReport()` (line 599, after `lastLocation` is updated), or the timeout calls it. Both end in `reportPolice(allowFreshFix: false)`, which logs with the best available fix or refuses with a message. It cannot loop.
- **No double log.** A second tap during pending returns `.pending` and does nothing (`guard !pendingReport`). Anything logged afterwards goes through the 10 s / 150 m debounce, which is evaluated at decision time, so tap, pending, log, tap again inside 10 s gives "duplicate".
- Report timestamp is the decision time (tap + 1 to 4 s), location is the fresh fix. Fine for pattern grouping.
- Nuance: after the car stops, the last delivered fix often has speed above 1 m/s (it was the last 10 m step), so a parked report usually takes the pending path anyway (1 to 3 s wait), not the 120 s path. Works, only slower. Not a defect.
- Refused after pending (timeout, or a fresh fix with accuracy above 100 m that `handle` drops at `:590`): the `statusMessage` is set but **no error haptic or toast** (the haptic only runs in `DriveView` when the immediate call returns `.refused`). Low (R2-L1): a user who tapped while parked and looked away gets no feedback beyond the status line.
- UX: during pending the status line says "Getting a fresh GPS fix...", and the success toast and haptic now fire from `onChange(of: lastReportAt)` (`DriveView`), so they cover both paths and cannot double fire.

## 4. H1 (overdue drives): **PARTLY FIXED**, one Medium remains

Probe (median 30 min, cap 75 min, hard cap 4 h):

| Case | Result |
|---|---|
| Overdue (77 min), still moving, mid-route | keep (the H1 fix works) |
| Overdue at destination | finish and save |
| Below cap, stalled 30 min | keep |
| **Overdue (77 min), no 20 m movement for 400 s, mid-route (standstill jam)** | **cancel(.tooLong), drive deleted** |

**R2-M1 (Medium, non-blocking): the 5-minute stall rule can delete a legitimate drive.** `DrivePolicy.swift:124` (`stallSeconds = 300`), used at `:219`. It only applies once the drive is past `2.5×` the median, but that is exactly when a real jam or accident exists, and a 5 min standstill (rail crossing, accident, a gas stop) is common. Also `points.last.t` only advances when the car moves 20 m or more, so a long red light after the cap counts as a stall. Recommendation, either of:
- keep while the app is open until the hard cap (drop the stall cancel entirely; the screen is on and the user can press Stop), or
- raise `stallSeconds` to 1800 (30 min) or more.

Either is a one-line change plus the existing H1 tests. Not a blocker because it needs both an overdue drive and a full 5 min standstill, and the failure is a lost run, not a wrong stat.

Still open (Developer already lists it): a manual Stop far from the destination pin discards the drive. Behaviour is unchanged and acceptable if the message is clear; I did not re-check the wording.

## 5. H2 (loops): **FIXED**

| Case | Result |
|---|---|
| Loop route (start = end), 25 s stationary at the pin | rejected, `tooLittleDistance` |
| Real short loop, 1.2 km square block, 211 s | complete (198 s moving) |
| Out 200 m and back (inside the 250 m circle) | rejected (too little distance); acceptable, it is below the radius-based thresholds |
| `hasArrived` 5 s after starting a loop route | false (no instant finish) |

## 6. H3 (one filter): **FIXED**

`DriveRecord.countable` (`RouteStats.swift:13`) is used by `RouteStats.init` (`:37`), `averageByWeekday` (`:52`), and `PredictionEngine.init` (`:68`). `SavedRoute.records` (`SavedRoute.swift:66`) is the countable list, and it feeds `PlanView:41`, `DriveView:113`, and `typicalDuration` (`DriveCoordinator:377`). `SavedRoute.ghostDrive` (`:61`) filters `ghostEligible`. `DriveCoordinator:341,357` use `route.stats` and `drive.ghostEligible`. `HistoryView:73` charts eligible drives only and shows "N counted (M paused not counted)". If every run is paused, `stats` is nil, the tiles and chart hide, and the drive list still shows. No call site uses raw `route.drives` for a statistic. `RoutesView:97` and `DriveDetailView:49` only show a plain drive count or a UI flag (fine, cosmetic).

## 7. H4 (SwiftData store): **FIXED, API-correct by reading; not compiled here**

`Models/GhostLaneSchema.swift`, `GhostLaneApp.swift:48-62`:
- `enum GhostLaneSchemaV1: VersionedSchema` with `static let versionIdentifier = Schema.Version(1,0,0)` and `static var models: [any PersistentModel.Type]` matches the protocol.
- `enum GhostLaneMigrationPlan: SchemaMigrationPlan` with `schemas = [V1]` and `stages = []` is valid (one schema, no stages).
- `Schema(models, version:)` and `ModelContainer(for: schema, migrationPlan: Plan.self)` are real iOS 17 initializers. The in-memory fallback `ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))` is also real. `fatalError` is gone; files on disk are not touched.
- Caveat for the future, not today: V1 points at the live top-level classes. When V2 is added, V1 must keep the old class shapes (nested copies), otherwise the migration cannot work. The comment in the file says to copy "the changed models into" V2, which is the wrong direction for a staged migration. Doc fix only (R2-L2).
- Fallback risk (the user thinks data is lost, or writes data that is discarded): banner text is "Ghost Lane could not open its saved data, so this session is temporary: drives and reports you record now will be lost when the app closes. Your saved data was left untouched. Updating the app may fix this." It is persistent (top `safeAreaInset`) and honest, and it says the data is untouched. Two gaps (R2-L3, Low): it does not say that routes and history will look empty in this session, and the app lets the user start drives and log reports into the throw-away store (and group (e) Siri reports would do the same with no banner on screen). Suggest adding "You will not see your routes and history until this is fixed", and when `storeProblem != nil` have Start/Report show a one-line confirm or be disabled.
- DT2 (relaunch with a store created by an older build) is still **not runnable here**. No older released build exists, so there is nothing to migrate from. Real risk is only a future schema change.

## 8. AS1 (screen awake): **OK**

`ScreenAwakePolicy` probe: armed and 11 min since movement is awake, 13 min is not, an active drive for 3 h is awake. `updateIdleTimer` sets `isIdleTimerDisabled` from the policy, schedules one `idleWatch` task for the remaining time, re-runs the check when it fires, and the watch is replaced on each fix and on `setForeground`. After a drive ends, `endActiveDriveState` re-evaluates. The clock starts at app open (`lastMovementAt = Date()`) and resets only on at least 20 m of movement. Minor: `.inactive` to `.active` flips (Control Center, a banner) restart the 12 min clock; harmless.

## 9. `requestLocation()` while `startUpdatingLocation` is running

Apple allows it; the delegate gets one `didUpdateLocations` and the one-shot is delivered through the same callback, which `handle` already routes. In a tunnel it fails with `locationUnknown`, which `LocationAccessPolicy` filters, so the 4 s timeout refuses cleanly. **Unverified (device only, R2-U1):** whether the continuous updates keep flowing after the one-shot delivers (some developers report they stop). If they do, a police tap would silently stop breadcrumbs and the ghost mid-drive. Cheap insurance for the Developer: call `startTracking()` again at the end of `finishPendingReport()`. Test: PR1 or PR9, tap Report in a moving car as a passenger, then confirm the ghost delta and breadcrumbs keep updating for 2 minutes.

## 10. Regressions looked for

No functional regression found in `DriveCoordinator.handle`, `runGuard`, `handleEnter`, `finishDrive`, `restoreActiveDrive`, `DriveView`, `HistoryView`, `GhostLaneApp`. Details:
- `runGuard` and `handle` both call `hasArrived`; it is idempotent (the first `finishDrive` clears `active`).
- `runGuard` uses the last known fix if no new fix arrives (parked car): intended, saves the drive at the last fix time.
- **R2-M2 (Medium, CI gap): `GhostLaneTests/ReCheckFixesTests.swift` is not in `GhostLane.xcodeproj/project.pbxproj`** (`DrivePolicyTests.swift` and the other tests are). `codemagic.yaml` uses the checked-in project unless `USE_XCODEGEN=1`, so Codemagic would run only 64 of the 84 tests and the B1, B2, H1, H2, AS1 regression tests would silently not run. Fix: add a `PBXFileReference`, `PBXBuildFile`, group child and Sources entry (copy the `DrivePolicyTests` lines), or set `USE_XCODEGEN=1`. `GhostLaneSchema.swift` and `ActiveDriveState.swift` are in the project.
- `test-plan.md` counts: "64 after group (a)" is now stale; it is 84 after the re-check fixes. I have updated the number below.

## 11. Findings list (Round 2)

| ID | Sev | Finding | Where |
|---|---|---|---|
| R2-M1 | Medium | 5 min stall cancels an overdue legit drive in a standstill jam | `DrivePolicy.swift:124,219` |
| R2-M2 | Medium | `ReCheckFixesTests.swift` missing from the Xcode test target, 20 tests would not run on Codemagic | `project.pbxproj` |
| R2-L1 | Low | Pending report refused or timed out: no error haptic or toast | `DriveView` report action, `DriveCoordinator.swift:541-548` |
| R2-L2 | Low | Migration comment says copy models to V2; V1 must keep the old shapes | `GhostLaneSchema.swift:3-5` |
| R2-L3 | Low | Fallback banner does not say history looks empty; recording is allowed into a throw-away store | `GhostLaneApp.swift:54,71-80` |
| R2-U1 | Unverified | One-shot `requestLocation` may stop continuous updates; add a `startTracking()` after it | `DriveCoordinator.swift:531` |
| Open | Low | Manual Stop far from the pin discards the drive | (Developer's open item) |

## 12. What is and is not run

| Test | Status |
|---|---|
| DL1 logic tests, SC1, SC2 | **PASS** (84/84) |
| B1, B2, H1, H2, AS1 logic probes | **PASS** except R2-M1 |
| DS2, DS5, DS6, DS7, DT1 to DT3 (compile with real SwiftUI and SwiftData, simulator, migration) | **Not runnable here** (no Mac); Codemagic after R2-M2 |
| Field: TM1, TM2 (auto start and return trip), PR1, PR9 (report with `requestLocation`, R2-U1), AS5, GH6, a store-fallback check | **Not run** (need a device, and a car with a passenger or parked). Code-level expectation: pass |

## What happens next

1. Developer: R2-M2 (pbxproj) and R2-M1 (stall window); optionally R2-L1 to L3 and R2-U1.
2. I re-run `swift test` (expect 84 plus any new) and SC1/SC2.
3. Anthony pushes to Codemagic. Clean compile plus DS/DT passing moves this to **PASS**.
