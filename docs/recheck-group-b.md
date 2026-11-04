# Re-check of Phase 2 group (b) (UI P0s) and the Round 2 fold-ins

Test Engineer. Wed Nov 4, 2026 (America/New_York). Against `docs/phase2-group-b.md`; group (a) is `f8302d5`, group (b) is uncommitted. No code edited.

## Verdict: **CONDITIONAL PASS (pending Codemagic compile and device/simulator checks)**

No blockers. The five P0s and the six fold-ins do what the audit asked for, as far as can be judged by reading (no SwiftUI compile here). Four Medium issues should be fixed before the device round, because two of them undercut the safety intent of P0-1 and P0-3:

| ID | Sev | Finding | Where |
|---|---|---|---|
| R3-M1 | Medium | Stop (72 pt) is below the fold on an iPhone SE at default text size, and about at the fold on a 6.1" phone. The pinned report area takes about 130 pt (about 215 pt with the snackbar, 300 pt at AX sizes). Estimate, not measured | `DriveView.swift:20-75, 151-217` |
| R3-M2 | Medium | Stop while moving opens the "Save anyway" dialog, and its **Discard drive** button ignores the moving lock. The P0-1 lock can be bypassed in two taps | `DriveView.swift:193-214`, `DriveCoordinator.swift:114-129` |
| R3-M3 | Medium | A double tap on Report replaces the "Police report logged" + Undo snackbar with "Nothing logged. Already logged a moment ago." plus an error haptic and a VoiceOver "Nothing logged". The report **was** logged, and the Undo for it is gone | `DriveCoordinator.swift:577-580` |
| R3-M4 | Medium (device) | `Menu` inside a 2 s `TimelineView` may close while open, or lose taps. Unverified | `DriveView.swift:220-233` |
| R3-L1 | Low | Save-anyway runs are described wrongly: History says "paused run(s) not counted", Drive detail says "Ghost Lane was away during this run" | `HistoryView.swift:59`, `DriveDetailView.swift:67` |
| R3-L2 | Low | A Stop that is discarded for a reason (no track, impossible speed) only sets `statusMessage` in the scroll area, which may be off-screen | `DriveCoordinator.swift:114-129,83-86` |
| R3-L3 | Low | Delta of exactly 0 shows "+0:00" with the "ahead of ghost" caption (sign and caption disagree) | `TimeUtils.signedDeltaString`, `GhostDeltaStyle.isAhead` |
| R3-L4 | Low | The route editor closes itself when a drive auto-starts, so unsaved edits are lost. Acceptable (safer), but say so in the banner | `RouteEditorView.swift:155-158` |

## 1. Tests run by me

| Check | Result |
|---|---|
| `cd ci/logic-tests && swift test` (Swift 6.2, Linux) | **PASS 95/95, 0 failures** |
| Swift 6 language mode build of package and tests (`-swift-version 6`) | Builds clean (running forced Swift 6 tests still crashes in SwiftPM's generated runner, as in round 1; not project code) |
| Tests unchanged | `git diff f8302d5 -- GhostLaneTests` is empty (committed tests untouched). Against the pre-phase-2 commit `29e68c1` the 24 originals (GhostComparer, PredictionEngine, SightingAnalyzer, TestSupport) have no diff. The only new test file is `DriveSafetyTests.swift` (11 tests, all additions). No assertion was weakened or removed |
| pbxproj lists every Swift file | Script check over `GhostLane/` (28 files) and `GhostLaneTests/` (7 files): each has exactly one `PBXFileReference` and is in the right Sources phase. App target has 28, test target has 7 (`DrivePolicyTests`, `DriveSafetyTests`, `GhostComparerTests`, `PredictionEngineTests`, `ReCheckFixesTests`, `SightingAnalyzerTests`, `TestSupport`). No test file is in the app target. `git diff` of the pbxproj against HEAD is exactly 12 added lines (3 new files x 4 entries). **R2-M2 confirmed fixed.** Note: the generator is deterministic (two runs give identical bytes) |
| SC1 (no Always/background keys, `requestAlways`, `UIBackgroundModes`, `NSLocationAlways`) and SC2 (no `URLSession`, `ShareLink`, `UIActivityViewController`, `fileExporter`, notifications) over `GhostLane/`, `project.yml`, `codemagic.yaml` | **PASS**, zero hits |

Process note: while checking the generator I ran `python3 tools/generate_xcodeproj.py --help`; the script ignores arguments and **rewrote `project.pbxproj`**. Rerunning gives identical bytes, and the diff against HEAD is exactly the 12 expected lines, so the file should match the Developer's. Developer: please compare with your copy (`git diff` or `cmp`) before committing. I made no other edits outside docs.

## 2. Fold-ins

| ID | Verdict | Notes |
|---|---|---|
| R2-M2 | **Fixed** | See above |
| R2-M1 | **Fixed** | `stallSeconds = 1800` (`DrivePolicy.swift:146`), used at `:241`: overdue and not at the destination is cancelled only after 30 min without 20 m of movement, or past the hard cap. Test `testOverdueStandstillJamIsKeptUntilTheStallWindow` covers keep at 4400 s and 5500 s, cancel at 5900 s |
| R2-U1 | **Fixed (code)** | `finishPendingReport()` calls `startTracking()` after the one-shot (`DriveCoordinator.swift:628-637`), guarded by `isAuthorized` and foreground or drive. Still needs the device check (PR1/PR9) |
| R2-L1 | **Fixed, with R3-M3 caveat** | Refused report: snackbar "Nothing logged. <reason>" (5 s), error haptic (`onChange(of: reportNotice)`), VoiceOver announcement |
| R2-L2 | **Fixed** | Comment now correctly says to freeze the shipped shapes as nested copies in V1 and put the new shapes in V2 |
| R2-L3 | **Fixed** | Banner text from `StoreRecoveryPolicy.bannerText` says routes and history will look empty and nothing recorded is kept. `startDrive` (manual and auto) refuses on a temporary store (`DriveCoordinator.swift:317-323`) with a status message. Reports are still allowed on the throw-away store, which is covered by the banner; acceptable |
| Open item (Stop away from pin) | **Works, with R3-M2** | `requestStop` uses `DrivePolicy.completion`. `.save` and `.discard` finish at once, `.offerSaveAnyway` shows the dialog. Only `didNotReachDestination` and `tooLittleDistance` can be saved anyway (`canSaveAnyway`); no-track, too-short and impossible-speed runs cannot |

**Save anyway is excluded from everything.** `finishDrive(forceSave:)` stores the run with `ghostEligible = !savedAnyway && ...` (`DriveCoordinator.swift:92-95`), so `DriveRecord.countable` removes it from `RouteStats` (best, average, worst, count), `PredictionEngine`, `SavedRoute.ghostDrive`, `typicalDuration`, the History chart, and `wasBest` is false. `testRunSavedAnywayIsNeverCountedOrGhost` covers the stats side. The result card shows the note "Saved, but not counted ...". Only the labels are wrong (R3-L1).

## 3. The five P0s against `ui-audit.md`

| P0 | Audit asked | Meets? |
|---|---|---|
| P0-1 | Only a big Stop (72 pt, large) on the card; Discard behind "..." and a `confirmationDialog`; block while moving | **Yes** for the card: Stop `minHeight: 72`, `.controlSize(.large)`; Discard in a 44 pt menu, confirmation "Discard this drive?" with "Keep driving", disabled when a fix is at most 10 s old and speed is at least 2 m/s (`DriveSafety.isMoving`); an old or missing fix never locks it. **Gap: R3-M2** (Stop dialog Discard is not locked) |
| P0-2 | Pin the report button outside the scroll with `safeAreaInset(.bottom)`, opaque background | **Yes** (`DriveView.swift:65-75`). The snackbar sits above it inside the same inset, so the button stays in place when the snackbar appears (the inset grows upward). Warnings and the result card stay in the scroll area, which is what the audit allowed |
| P0-3 | Undo (snackbar, at least 60 pt, about 5 s), debounce, bottom feedback, failure in the snackbar, VoiceOver announcement, cancellable timer | **Yes** (Undo `minHeight: 60`, 6 s, refused 5 s, `.task(id: notice.id)`, `AccessibilityNotification.Announcement`, 10 s / 150 m debounce plus the pending guard). The old top toast and uncancelled sleep are gone. **Gap: R3-M3** |
| P0-4 | Disable "+", Edit, Delete, Create return trip while a drive is active, say why, apply the guard to the editor | **Yes** (`RoutesView`: all four disabled, `delete` and `createReturn` also guarded, banner "Pull over to edit routes...", editor dismisses on appear and on a drive start). The audit said "ideally speed too"; the Developer gated on drive state only, which the audit accepts as the base fix. Deleting the active route no longer silently cancels the drive. Other typing paths (Police and History swipe-delete) are P1, not in scope |
| P0-5 | Delta is the hero (72 pt heavy, signed, ahead/behind caption), stopwatch demoted, `@ScaledMetric`, not color alone | **Yes** (`DriveView.swift:164-179`): `heroSize` 72 scaled with Dynamic Type, `minimumScaleFactor(0.6)`, signed text plus "ahead of ghost" / "behind ghost" caption, spoken label "N seconds ahead of / behind your ghost", stopwatch `.title`. Minor R3-L3 |

## 4. Safety lens

- **Nothing pops up on its own.** The Stop dialog appears only after a deliberate Stop tap; the Discard dialog only after menu then tap. A drive ending by itself clears any open offer (`endActiveDriveState` sets `stopOffer = nil`). The snackbar appears only after a report tap. Good.
- **Stop while moving (R3-M2).** The Stop button is deliberately never disabled, which makes sense: at the end of a drive it is the one primary action, and a mis-tap on a big button is recoverable ("Keep driving" is the cancel role, and tapping outside also keeps driving). But a Stop tap mid-route opens a modal sheet with a destructive option on a moving car, and that Discard skips the lock the card enforces, so "disabled at 2 m/s or more" does not really hold. Recommendation: when `coordinator.isMovingNow` and the stop decision would be `offerSaveAnyway`, do not open the dialog; show a short snackbar "Pull over to stop" instead (or hide the Discard button in the dialog while moving). Stop at the destination (`.save`) should stay instant.
- **Undo while moving.** Undo is one large tap, no typing, no confirm, visible for 6 s only, directly above the Report button. It is the audit's own ask and is acceptable as a passenger action. It is not a thing the driver should do; the plan's rule stays: reports are Passenger, or Hands-free once the Siri intent exists (group e must offer a spoken "undo"). Because the Report button is pinned and does not move when the snackbar appears, a quick second tap lands on Report (debounced), not on Undo. That is good, but see R3-M3 for what the second tap does to the snackbar.
- **Undo and debounce.** `undoLastReport` deletes only the sighting identified by `lastReportID`, then clears `lastReportAt`, `lastReportPoint` and the id. Sequences: Report, Undo, Report logs again at once (intended); Report, Report within 10 s refuses the second (`duplicate`); Report, Undo, Undo does nothing the second time (id nil). No rapid duplicate logs are possible, and `testDoubleTapIsStillGuardedAndUndoClearsTheGuard` covers it. The only defect is the message overwrite in R3-M3.
- **Tunnel edge.** A stale fix (more than 10 s) unlocks the Discard menu while moving, so in a tunnel Discard is available (two taps plus confirm). Intended trade-off ("never locked by an old fix"); noted only.

## 5. SwiftUI and iOS 17 API review (by reading; not compiled)

| Item | Assessment |
|---|---|
| `@ScaledMetric(relativeTo: .largeTitle) var heroSize = GhostDeltaStyle.heroPointSize` (a `Double`) | Compiles: `ScaledMetric<Value: BinaryFloatingPoint>`. `.font(.system(size: heroSize, ...))` takes `CGFloat`; the implicit Double to CGFloat conversion (Swift 5.5+) covers it. If the compiler complains, declare `heroPointSize` as `CGFloat` |
| `.confirmationDialog("Discard this drive?", isPresented:, titleVisibility:)` on the header `HStack` | Valid, and correctly attached to a sibling view, not to the `Menu` (the usual cause of a dialog that never shows) |
| Second `confirmationDialog(_, isPresented: Binding, titleVisibility:, presenting: coordinator.stopOffer)` with `actions: { offer in }` and `message: { _ in }` | Valid signature. Binding setter calls `dismissStopOffer` on dismissal, harmless after a button action. Two dialogs on two different views in one card is fine |
| `Menu` inside `TimelineView(.periodic(from: .now, by: 2))` | Compiles. Runtime risk R3-M4: the body re-runs every 2 s; if SwiftUI rebuilds the menu while it is open, it can close or drop the tap. A safer design: put `isMovingNow` behind a `@State var moving` refreshed by the existing 30 s clock `onReceive` (shorten it) or a 2 s `Timer.publish` `onReceive`, so the `Menu` is not inside a timeline |
| `safeAreaInset(edge: .bottom)` on the `ScrollView` inside `NavigationStack` inside the tab | Valid; the inset sits above the tab bar. Same pattern already used in `RoutesView` |
| `.task(id: notice.id)` in the snackbar | Valid and cancels when the id changes or the view disappears; the `if Task.isCancelled` re-check is correct. Returning to the tab restarts the timer, so a stale snackbar disappears |
| `.onChange(of: coordinator.reportNotice) { _, notice in }` | Valid (iOS 17, `ReportNotice` is `Equatable`). Attached to the report button inside the inset, which is always present on the Drive tab. Haptic and announcement only fire while the Drive tab is on screen (fine for now; group (e) must announce by speech) |
| `AccessibilityNotification.Announcement(String).post()` | Real iOS 17 API |
| `RouteEditorView` `.onChange(of: coordinator.active != nil) { _, driving in }` | Valid; `coordinator` and `dismiss` exist in that view (`:9,:11`) |
| `#Predicate<PoliceSighting> { $0.id == id }` capturing a local `let id` | Valid pattern (same as `fetchRoute`). `PoliceSighting.id` must be a stored property; it is used elsewhere |
| `decision != .accept` in `reportPolice` | `ReportPolicy.Decision` is `Equatable` (`ReportPolicy.swift:20`) |

## 6. Small iPhone fit (estimate from the view code)

iPhone SE (375 x 667), default text size, an active drive with a ghost:
- Visible scroll height = 667 minus top (status + nav bar + large title about 116) minus tab bar 49 minus pinned inset (button about 113 + padding 16, so about 130) = **about 370 pt**. With the snackbar it is **about 290 pt**.
- Content above the Stop button: padding 16 + "Race your best run" header 28 + open-app note about 32 + route picker about 50 + card header 44 + delta 86 + caption 24 + stopwatch 34 + distance 17 + gaps. The Stop button starts around **y = 450 pt**, so it is **below the fold by about 80 pt (more with a warning card)**. The scroll view works, so it is reachable, but the primary manual action is hidden at first glance.
- Larger text: at XL the hero scales to about 85 pt (still fits width thanks to `minimumScaleFactor(0.6)`; "+99:59" at 78 pt is about 290 pt wide, inside the 311 pt card). At AX sizes the report button grows (title and the caption wrap): inset about 190 pt, about 300 pt with the snackbar, leaving **roughly 190 pt of scroll area** on an SE. Nothing overlaps (the inset is a real safe-area inset, not an overlay), but the scroll area becomes a letterbox.
- On a 6.1" phone (about 390 x 844) the visible area is about 485 pt, and Stop (starts about 450, 72 pt tall) is partly cut off at default size too.

Suggested fix for R3-M1 (cheap, no logic): while a drive is active, hide the idle clutter (the "Race your best run" header, the open-app note and the route picker, since the route cannot change mid-drive anyway); use `.navigationBarTitleDisplayMode(.inline)`; cap the report button's Dynamic Type (`.dynamicTypeSize(...DynamicTypeSize.xxxLarge)`) and drop its caption at accessibility sizes. Then Stop fits on an SE without scrolling at default size.

## 7. What is and is not run

| Test | Status |
|---|---|
| DL1 logic tests (95/95), SC1, SC2, pbxproj membership | **PASS** |
| DS2, DS5, DS6, DS7, DT1-DT3 (compile with real SwiftUI/SwiftData) | **Not runnable here** (no Mac). Codemagic |
| UI1-UI5 (simulator, needs Xcode): add these checks to UI1-UI5 on Codemagic or a Mac: open the "..." menu and wait 10 s (R3-M4); Stop button visible without scrolling on iPhone SE at default and XL text (R3-M1); double tap Report: the first snackbar stays with Undo (R3-M3); Stop mid-route (simulated moving location): no Discard offered (R3-M2); AX5 layout; VoiceOver announcements; the editor closes on a drive start | **Not run** |
| Field: PR1, PR9 (R2-U1: breadcrumbs keep updating after a report; Passenger), Save anyway on a real short run (Parked), temporary-store banner (debug build) | **Not run** |

## 8. What happens next

1. Developer: R3-M1 to R3-M3 (R3-M4 and the L items optional); commit group (b).
2. I re-run `swift test` (expect 95 plus any new tests) and SC1/SC2, and re-read the changed views.
3. Anthony pushes to Codemagic; a clean compile and the UI checks above move this to **PASS**.
