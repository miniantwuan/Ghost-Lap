# Phase 2, group (d): slop Highs (`docs/slop-review.md`) and the copy rule

Nov 4, 2026 (ET). Local only. R4 is committed as `284c592`; group (d) is uncommitted on top of it. Logic tests: **124 pass** (120 before, plus 4 in `GhostLaneTests/GroupDCopyTests.swift`), same in Swift 5 mode. `swiftc -typecheck` of the coordinator, models and Logic against the stubs is clean in Swift 5 and 6. SwiftUI views were not compiled here. `project.pbxproj` regenerated for the one new test file (31 app sources, 10 test sources) and identical on a second run (`cmp`).

## Copy rules applied

- **"ghost"** is the one name for the best run in UI copy, comments and docs strings. "best run", "personal best", "Best", "BEST" and "PB" are gone from the app. Code identifiers (`RouteStats.best`, `wasBest`, `previousBest`, `bestID`, `ghostDrive`) were NOT renamed: they are not copy, tests use them, and renaming adds risk for no visible gain.
- **"beat your best"** replaces "race your best (run/one)" and "race the ghost". Checked: app strings, `Info.plist` (no such copy; the one usage string is the When-In-Use text and stays), `project.yml` (same), `README.md`. There is no App Store text in the repo (no fastlane or metadata folder), so nothing to change there. `RULEBOOK.md` and `TRACKER.md` belong to other agents and were not edited (they already state the rule).

## Slop Highs

| Slop High | Status | Fix (file:line) |
|---|---|---|
| Police **notification** title "Police reported ahead? (n m)" | **Obsolete, nothing to fix** | Group (a) removed all notifications (`DriveCoordinator.swift:~200`: no notification permission is requested). The in-app warning card and the spoken cue replace it, covered by the next row. |
| **Warning card** three lines (`DriveView` headline + summary + disclaimer) | Fixed | Headline `WarningCue.headline(distanceMeters:)` gives "Police spot ~400 m" (rounded down to 100 m, never below 100): `Logic/ReportPolicy.swift:64`, used at `Views/DriveView.swift:334`. Summary is now `SightingAnalyzer.shortSummary` ("3 of last 4 Tue"): `Logic/SightingAnalyzer.swift:225`, `DriveView.swift:338`. The "Based only on your own reports" line is removed from the card; it stays on the Police tab (`SightingsView` note card). Two short lines. |
| **Auto-start notification** "Ghost Lane started / Timing ... Left the start area" | **Obsolete** | No notifications (see above). |
| **"Driving (auto-started)"** | Fixed | Title "Driving" plus a small "Auto" capsule (VoiceOver: "Started automatically"): `DriveView.swift:~178-188`. |
| **Delta** `"+0:45 behind"` | Not changed (copy was already judged "short and good"; the reviewer marked it optional, and group (b) already added the sign plus the "ahead of / even with / behind ghost" caption) | none |
| **"Logs your location and the time"** under Report police | Fixed | "Saves spot + time": `DriveView.swift:357`. |
| **Naming** (several files) | Fixed, see the table below | `DriveView.swift:43, 110, 147, 152, 246, 301, 318`; `RoutesView.swift:132`; `DriveDetailView.swift:5, 50`; `HistoryView.swift:5, 53, 135`; `Logic/DriveSafety.swift:59, 82-83`; comments in `DriveCoordinator.swift:51, 403`, `Models/Drive.swift`, `Models/SavedRoute.swift`, `Logic/RouteStats.swift`; `README.md` (lines 4, 24-25, 168, 170, 205-206). |
| **Info.plist / project.yml When-In-Use string** | Kept as the reviewer said ("Keep it") | none |
| **Info.plist / project.yml Always string** | **Obsolete**: there is no Always key any more (When-In-Use only, group (a)) | none |
| **DriveView permission text** "Choose Always..." | **Obsolete**: it now reads "Choose While Using the App." (`LocationAccessPolicy.permissionMessage`, group (a)) | none |

All Highs are either fixed or obsolete; none was left undone for a reason other than that.

## Copy, before and after

| Where | Before | After |
|---|---|---|
| Drive header | Race your best run. | Beat your best. |
| Drive empty state | ...Ghost Lane will time every run and race your best one. | ...Every drive gets timed, and your fastest becomes the ghost to beat. |
| Ready card | Your ghost (best run): 23m 10s | Your ghost: 23m 10s |
| Ready card, no drives | No drives on this route yet. Start one and Ghost Lane will learn your commute. | No drives yet. Start one to set your first ghost. |
| Result card title | New personal best | New ghost |
| Result card | Previous best 23m | Previous ghost 23m |
| Save-anyway note | ...never counts toward your ghost, best, average or predictions. | ...never counts toward your ghost, average or predictions. |
| Not-counted detail | ...can't be your ghost and is not in your averages / ...can't be your ghost or best run. | ...can't be your ghost and is not in your averages / ...can't be your ghost. |
| History stat tile / list badge | Best / BEST | Ghost / GHOST |
| Routes row | Best 23m | Ghost 23m |
| Drive detail toggle | Show ghost (best run) on map | Show ghost on map |
| Live card title | Driving (auto-started) | Driving + "Auto" tag |
| Warning card | Heads up: ~400 m ahead / Reported near here on 3 of the last 4 Tuesdays, usually 7:00 AM - 8:00 AM. / Based only on your own reports. | Police spot ~400 m / 3 of last 4 Tue |
| Report button subtext | Logs your location and the time | Saves spot + time |
| README | ghost "to race against"; "best / average / worst"; "best run drawn as a ghost line" | ghost "to beat"; "ghost / average / worst"; "the ghost drawn as a line" |

## Test changes

No existing test asserted any of the changed copy (the full suite passed unchanged after the edits). New: `GroupDCopyTests` (4): warning headline rounding and the "~100 m" floor; short summary text; no banned names ("best run", "personal best", "race the ghost", "race your", "PB") in the user-facing strings in Logic; the privacy manifest parses with tracking false, no domains, nothing collected and only UserDefaults `CA92.1`.

## Extra item from Anthony: location is not collected

`GhostLane/PrivacyInfo.xcprivacy`: `NSPrivacyCollectedDataTypes` is now an empty array (the Precise Location entry is removed). Kept: `NSPrivacyTracking` false, `NSPrivacyTrackingDomains` empty, UserDefaults `CA92.1`. The file was parsed with Python `plistlib` after the edit (valid), and `GroupDCopyTests.testPrivacyManifestSaysNothingIsCollected` parses it on every test run. This matches the R5-L5 suggestion: the App Store Connect privacy label should be "Data Not Collected" so the label and the manifest agree. `docs/phase2-group-c.md` has a pointer to this.

## R5 Lows folded in

- **R5-L2 (merge pending finishes): done.** `DriveCoordinator.swift:~415`: when a finish that waited for the unlock is followed by a new finish request while unlocked, both go through `PendingFinish.merged`: earliest arrival, Save anyway if either asked, first reason kept. Covered by the existing merge test; the coordinator path itself is not unit-testable here.
- **R5-L1 (persist the pending finish in `ActiveDrive.json`): NOT done, deliberately.** It is not a one-liner, and persisting cannot work as described: a pending finish only exists while the phone is locked, and with complete file protection the snapshot cannot be written then (and once unlocked, the finish runs at once). The workable fix is the other half of R5-L1: on restore, check the stored last fix against the destination before applying the away rule. That is a separate change; left for the R5 pass.
- All other R5 Lows untouched.

## Re-check

- Read every Drive-tab state (idle, no drives, driving manual and auto, result, warning card) on a small iPhone: the "Auto" tag fits next to "Driving", the warning card is two lines, and no old name ("best run", "Best", "personal best") appears.
- History: the third stat tile and the list badge read "Ghost"/"GHOST" and still mark the same run the ghost.
- Xcode compile of the edited views (not compiled here).
- Xcode Privacy Report shows no collected data types, and the App Store Connect label says "Data Not Collected".
