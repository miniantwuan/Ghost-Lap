# Phase 2, group (b): UI P0s from `docs/ui-audit.md`, plus the Round 2 fold-ins

Nov 4, 2026 (ET). Local edits only. Group (a) was committed first as `f8302d5`; group (b) is **uncommitted** on top of it.
Logic tests: **95 pass** (84 before; 11 new in `GhostLaneTests/DriveSafetyTests.swift`). `swiftc -typecheck` of the coordinator, models and Logic against stubs is clean in Swift 5 and Swift 6 mode. SwiftUI views, `GhostLaneApp.swift` and `GhostLaneSchema.swift` could not be compiled here.

Only the five P0s were done (no P1/P2). New copy uses "ghost"; nothing was changed in the existing "race your best" strings (group (d) owns that).

## Fold-ins (Test Engineer, Round 2)

| ID | Change | Where |
|---|---|---|
| R2-M2 | `tools/generate_xcodeproj.py` walks the folders, so it already includes every file; it had just not been re-run after `ReCheckFixesTests.swift` was added. Re-run: `ReCheckFixesTests.swift`, `DriveSafetyTests.swift` and the new Logic file `DriveSafety.swift` are all in `project.pbxproj` (fileRef, buildFile, group, Sources). Non-XcodeGen CI now runs all 95 tests. **Re-run `python3 tools/generate_xcodeproj.py` whenever a file is added.** | `GhostLane.xcodeproj/project.pbxproj` |
| R2-M1 | `stallSeconds` 300 -> **1800**. An overdue drive is kept through a standstill jam and cancelled only after 30 min with no 20 m of movement, or at the hard cap. | `Logic/DrivePolicy.swift:133-146`, `:241` |
| R2-U1 | `finishPendingReport()` calls `startTracking()` again after the one-shot `requestLocation()`. | `Services/DriveCoordinator.swift:628-637` |
| R2-L1 | A refused report (immediate, after the 4 s wait, or a bad fix) now shows a snackbar "Nothing logged. <reason>" with an error haptic and a VoiceOver announcement. | `DriveCoordinator.swift:574-580`; `Views/DriveView.swift:310-325` |
| R2-L2 | `GhostLaneSchema.swift` comment rewritten: freeze the shipped shapes as nested copies in V1, put the changed models in V2, add a stage. | `Models/GhostLaneSchema.swift:3-13` |
| R2-L3 | Banner now says routes and history will look empty and nothing recorded will be kept (`StoreRecoveryPolicy.bannerText`). **New drives are blocked** in that state (`startDrive` refuses, including auto-start, with a status message). Reports are still allowed but the banner says they are not kept. | `Logic/DriveSafety.swift` (`StoreRecoveryPolicy`); `GhostLaneApp.swift:15-17, :33`; `DriveCoordinator.swift:133-135, :318-323` |
| Open item | Manual **Stop** away from the destination (or a clearly partial run) now asks: "You stopped before the destination." with **Save anyway (not a ghost)**, **Discard drive**, **Keep driving**. Saved-anyway runs are stored with `ghostEligible = false`, so by the shared H3 filter they count in no best, average, worst, ghost or prediction; the result card says so. No track or impossible speed is still discarded with the reason (no offer). | `Logic/DrivePolicy.swift:55-75, :290-310`; `DriveCoordinator.swift:355-375, :405-440`; `DriveView.swift:200-215, :bottom of resultCard` |

## Group (b): the UI P0s

| P0 | Change | Where |
|---|---|---|
| **P0-1** Discard next to Stop | The active card now has one big **Stop** (full width, 72 pt tall, `.controlSize(.large)`). **Discard** moved to a small "..." menu in the card header (44 pt target), it asks "Discard this drive?" with a confirmation dialog, and it is **disabled while the car is moving** (fresh fix, speed >= 2 m/s; an old or missing fix never locks it, so a parked car is never stuck). The menu re-checks every 2 s. | `DriveView.swift:149-215, :218-232`; `Logic/DriveSafety.swift` (`isMoving`, `canDiscard`); `DriveCoordinator.swift:438-443` (`isMovingNow`) |
| **P0-2** Report button moves | `reportButton` is no longer in the scroll content. It is pinned with `.safeAreaInset(edge: .bottom)` (above the tab bar, opaque background), with the snackbar directly above it. It is a bit shorter (14 pt padding instead of 22; caption kept) so it takes less of the screen. Warnings and the result card stay in the scroll area. | `DriveView.swift:62-75`, `reportButton` |
| **P0-3** Report undo, double tap, feedback | `ReportNotice` (working / logged with **Undo** / refused) shown in a bottom snackbar above the button: Undo is a 60 pt-tall button, visible 6 s (refusals 5 s). New `coordinator.undoLastReport()` deletes the sighting just logged, clears the debounce (so the driver can report again immediately) and refreshes patterns. Double-tap guard: the existing 10 s / 150 m debounce plus the pending guard (a second tap during the one-shot fix wait does nothing). Failure shows "Nothing logged. <reason>" in the same snackbar (replaces the footnote). Timer is `.task(id: notice.id)`, which is cancelled when the notice changes, so a second report cannot hide its own snackbar early. VoiceOver announcement posted ("Police report logged. Double tap Undo to remove it."). Old top toast and its un-cancelled `Task.sleep` removed. | `Logic/DriveSafety.swift` (`ReportNotice`); `DriveCoordinator.swift:56-60, :555-640`; `DriveView.swift:300-380` |
| **P0-4** Route editing mid-drive | While `coordinator.active != nil`: the "+" button, Edit, Delete and Create return trip (swipe, context menu) are disabled, `delete`/`createReturn` also guard, a banner says "Pull over to edit routes. Routes are locked while a drive is being timed.", and an open `RouteEditorView` dismisses itself when a drive starts (or opens while one runs). Deleting the active route no longer silently cancels the drive (it is blocked). Gate is the drive state, as asked; not speed. | `Views/RoutesView.swift:14, :36-57, :71, :84-94, :135, :142`; `Views/RouteEditorView.swift:154-158`; `Logic/DriveSafety.swift` (`canEditRoutes`) |
| **P0-5** Ghost delta size | When there is a ghost delta it is the hero: 72 pt heavy rounded (`@ScaledMetric`, scales with Dynamic Type, `minimumScaleFactor(0.6)`), signed `+m:ss` / `-m:ss`, with the caption "ahead of ghost" / "behind ghost" in green or red (not color only). The stopwatch is demoted to `.title`, distance to a footnote line, the `timer` icon is gone. VoiceOver reads "N seconds ahead of / behind your ghost". With no ghost yet (first run) the 54 pt stopwatch stays the big number. | `DriveView.swift:160-195`; `Logic/DriveSafety.swift` (`GhostDeltaStyle`) |

## How to test

Logic (Linux): `cd ci/logic-tests && swift test` -> 95/95. New tests (`DriveSafetyTests.swift`): discard blocked only with a fresh moving fix; routes locked; delta caption and 72 pt; report notice kinds and durations; double tap duplicate and the cleared guard after Undo; temporary store blocks drives and banner wording; Stop at the destination saves, halfway offers Save anyway, no track or impossible speed discards; a saved-anyway run is excluded from stats; the standstill-jam cases (4400 s and 5500 s keep, 5900 s cancels).

On a device or simulator (needs Codemagic or a Mac):
1. **P0-1:** start a drive (simulated location moving). The card shows only Stop plus a "..." menu. While moving the menu is greyed. Stand still for about 10 s, open "...", Discard drive, confirm dialog appears; "Keep driving" keeps it. Stop must be easy to hit one-handed.
2. **P0-2:** with warnings and a result card showing, and with the largest Dynamic Type, the report button stays at the bottom in the same place and the scroll area scrolls behind it.
3. **P0-3:** tap Report: snackbar with Undo for 6 s, success haptic. Tap Undo: sighting gone from the Police tab and the next tap logs again at once. Double tap within 10 s: "Nothing logged. Already logged a moment ago." and an error haptic. Airplane mode or no GPS: "Nothing logged..." after up to 4 s. Two reports 3 s apart: the second snackbar is not cut short. VoiceOver: announcement and Undo reachable.
4. **P0-4:** start a drive, go to Routes: banner shown, "+", Edit, Delete, Create return trip disabled. Open the editor, then trigger a drive start: editor closes.
5. **P0-5:** on a route with at least 3 drives, the delta is huge and signed during the drive; check ahead (green) and behind (red) and at the largest text size (no truncation to "...").
6. **Save anyway:** start a manual drive, Stop after 1 min far from the end pin: the dialog appears; Save anyway puts a run in History marked not counted, the ghost and best are unchanged; Discard and Keep driving behave. Stop at the pin saves normally with no dialog.
7. **R2-L3:** force a store failure in a debug build: orange banner with the new text, Start drive does nothing except a status line; auto-start the same.
8. **R2-U1:** PR1/PR9: report in a moving car (as a passenger), then confirm the ghost delta and breadcrumbs keep updating for 2 min.

## Unverified (no Mac)

- All SwiftUI: the two `confirmationDialog`s (one on the header row, one on the Stop button; `presenting:` form), `safeAreaInset` above the tab bar inside `NavigationStack`, `Menu` inside `TimelineView`, `@ScaledMetric` with a `Double`, `AccessibilityNotification.Announcement` (iOS 17), `.onChange(of: coordinator.active != nil)` in the editor, layout at large Dynamic Type, and whether 72 pt plus the card fits small screens without scrolling.
- `Predicate<PoliceSighting>` in `undoLastReport` (same pattern as `fetchRoute`).
- Whether the pinned button plus snackbar leaves enough room on an iPhone SE class screen.
- `requestLocation()` plus `startTracking()` interplay (R2-U1) on a device.

## Not done on purpose (P1/P2 or outside the brief)

Contrast of the report button, status message clearing (P1-9), delete confirmations in History/Police (P1-8), Siri or Action Button report, Reduce Motion, driving mode, speed-based locking of route editing, the "race the ghost" copy.

## R3 fixes (round 3 re-check, `docs/recheck-group-b.md`)

Group (b) was committed as `299a01d` before these. The R3 changes are uncommitted. Logic tests after R3 and group (c): **106 pass** (95 + 5 new R3 tests in `DriveSafetyTests.swift` + 6 in `ProtectedStorageTests.swift`; one of my own earlier assertions changed, see R3-L3).

Before the commit: `git diff f8302d5 -- project.pbxproj` was exactly the 12 expected lines (3 files x 4 entries); regenerating gave a byte-identical file (`cmp`). `tools/generate_xcodeproj.py` now prints usage for `-h/--help` and exits 2 on any other argument without writing anything.

| ID | Fix | Where |
|---|---|---|
| **R3-M1** Stop above the fold | While a drive is active the header, the open-app note and the route picker are hidden (the route cannot change mid-drive; they return when idle) and the title is inline. The report button is now compact: icon plus two text lines in one row, `minHeight: 68`, Dynamic Type capped at `xLarge` for that button only. Pinned area = 68 + 12 padding = **80 pt** without the snackbar (target 90). | `Views/DriveView.swift:26-36, :44-47, :60-66, reportButton` |
| **R3-M2** no Save anyway dialog while moving | `DriveSafety.stopAction(decision, moving:)`: a Stop that saves, or can only discard, stays instant; the "Save anyway?" question is blocked while moving and shows the snackbar "Pull over to stop. Stopping here would not save a normal run." (same moving lock as Discard, same `isMovingNow`). | `Logic/DriveSafety.swift` (`StopAction`); `DriveCoordinator.swift` `requestStop` |
| **R3-M3** duplicate tap | A duplicate is silent: the "logged + Undo" snackbar stays, no error haptic, no announcement (`ReportNotice.showsRefusal`). Other refusals still show. | `DriveSafety.swift` (`showsRefusal`); `DriveCoordinator.swift` `reportPolice` |
| **R3-M4** Menu in TimelineView | The Discard `Menu` is a plain view; `@State moving` is refreshed by a 2 s `Timer` `onReceive` outside the menu and only changes state when the value flips. | `DriveView.swift` (`movingClock`, `discardMenu`) |
| **R3-L1** labels | New `Drive.savedAnyway` (default `false`, so lightweight migration). `NotCountedReason`: "Not counted (stopped early)" vs "Not counted (paused)", used in the History row, the History summary ("N drives counted (1 stopped early, 2 paused not counted)") and the drive detail text. | `Models/Drive.swift`; `Logic/DriveSafety.swift` (`NotCountedReason`); `HistoryView.swift`, `DriveDetailView.swift` |
| **R3-L2** discard reason | A Stop that discards for a reason shows it in the snackbar (error haptic and announcement), as well as `statusMessage`. | `DriveCoordinator.swift` `finishDrive` |
| **R3-L3** delta 0 | `GhostDeltaStyle.state`: under half a second either way is `.even`: "0:00" (no sign), caption "even with ghost", neutral color, spoken "Even with your ghost". `signedDeltaString(0)` returns "0:00". The earlier test that said `isAhead(0)` is true was mine and is changed to false; the original `signedDeltaString` tests (+0:45, -1:12) are untouched. | `Logic/TimeUtils.swift:63`; `DriveSafety.swift` (`GhostDeltaStyle`) |
| **R3-L4** editor closed | Draft is not kept (a sheet over the Drive screen would hide Stop). The Routes banner now adds "A drive started, so the route editor was closed. Unsaved edits were not kept." and Routes closes any open sheet itself when a drive starts. | `RoutesView.swift` (`editorClosedByDrive`, `onChange(of: locked)`); `DriveSafety.editorClosedMessage` |

How to test (device): UI1-UI5 plus: open "..." and wait 10 s with the menu open (stays open); Stop button visible without scrolling on an iPhone SE at default size during a drive; double tap Report (first snackbar stays, no error buzz); Stop mid-route while moving (snackbar, no dialog); Stop parked mid-route (dialog); a level delta; a saved-anyway run and a paused run in History and in the detail screen; start a drive with the editor open.

Unverified: all SwiftUI above (inline title switching, `dynamicTypeSize(...)` on a label, `onChange(of: locked)` closing sheets, actual pinned height).
