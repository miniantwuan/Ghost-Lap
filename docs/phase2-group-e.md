# Phase 2, group (e): hands-free "Report police" App Intent

Nov 10, 2026 (ET). Local only, **not committed** (Compliance reviews it against Ohio's single-touch rule first). Group (d) is `726fc60`. `TRACKER.md` was not edited. Logic tests: **128 pass** (124 before, plus 4 in `GhostLaneTests/GroupETests.swift`), same in Swift 5 mode. `swiftc -typecheck` of the coordinator, models, Logic and the new intent against stubs (including a new AppIntents stub) is clean in Swift 5 and 6. SwiftUI views were not compiled here. `project.pbxproj` regenerated (32 app sources, 11 test sources) and identical on a second run (`cmp`).

## What changed

| Item | Change | Where |
|---|---|---|
| **App Intent** | One intent, title "Report police in Ghost Lane". No parameters, no extra intents, no widgets. `openAppWhenRun = true` (see below). `perform()` calls `DriveCoordinator.shared.performReportPoliceIntent()`, which uses the existing `reportPolice` path (`ReportPolicy`: 10 s debounce, 15 s fix age, 2-minute stationary allowance). The Siri dialog is the spoken string only. | `Intents/ReportPoliceIntent.swift:13-21` |
| **App Shortcut phrase** | `AppShortcutsProvider` (`GhostLaneShortcuts`) registers the single phrase `"Report police in \(.applicationName)"` (becomes "Report police in Ghost Lane"). | `ReportPoliceIntent.swift:24-36` |
| **Spoken / dialog result** | Short confirmation ("Police report logged") or a refusal reason (no GPS, stale GPS, already logged, locked, not ready). Never a coordinate, address or place name. If a fresh fix is needed, the intent waits up to 5 s for the existing pending-GPS path to finish so Siri speaks the final result, not "Getting a fresh GPS fix...". A report already waiting on GPS is left to finish (no second `requestLocation`). | `Logic/ReportPolicy.swift:69-102` (`ReportIntentSpeech`); `DriveCoordinator.swift:728-739` |
| **Lock guard** | `reportPolice` refuses with a visible/spoken reason while protected data is unavailable. It does **not** queue a pending report for later (there was no existing pending-report-on-unlock pattern, unlike `PendingFinish`; inventing one could log the wrong place after unlock). The button and Siri share this guard, so a write is never silently dropped. A missing container also refuses with a reason instead of a silent `.refused`. | `DriveCoordinator.swift:680-688`; rule in `ReportIntentSpeech.canWrite` (`ReportPolicy.swift:76`) |
| **Spoken warning cue** | Dropped the leading "Heads up". It now says "Police reported near here before." | `ReportPolicy.swift:61` |

### Why `openAppWhenRun = true`

Ghost Lane is foreground-only: When In Use location, no background mode, and the SwiftData store uses `NSFileProtectionComplete`. A report needs a usable GPS fix and a writable store. Running the intent in the background (`openAppWhenRun = false`) would often have no fresh location and, while the phone is locked, no store access.

So Siri opens the app, then the same code path as the on-screen button runs.

**When the phone is locked:** iOS asks to unlock before opening the app (Face ID or passcode — system unlock, not an in-app control). After unlock the report runs. If protected data is still unavailable, Siri says "Unlock your phone to log a report." and nothing is written.

## Single-touch notes for Compliance (ORC 4511.204)

This is not legal advice. It describes what the code does so Compliance can judge it against Ohio's rule.

- **Voice path (this group), ORC 4511.204(B)(11) voice-operated / hands-free.** The driver says "Report police in Ghost Lane" (or runs the shortcut from Siri / the Action Button / a steering-wheel Siri button). **Zero in-app touches.** No confirm sheet, no parameter prompt, no map, no typing. Siri speaks and shows a short dialog: "Police report logged" or a refusal reason. If the app opens, the existing Drive-tab snackbar also appears (logged + Undo, or the refusal); looking at it is not required to finish the report.
- **On-screen button (already shipped).** Still one tap on the pinned Report button, no confirm. That is the (B)(8) "single touch on a mounted device" fallback, not a new touch from this group.
- **Locked phone.** The intent does not run in the background while locked (by design, see above). iOS prompts to unlock to open the app. Face ID may complete without a tap; a passcode needs taps on the system UI. After that, no further in-app tap is needed. If the report still cannot be written, the refusal is spoken and nothing is saved (SI3: never a silent drop). Whether a mounted, locked phone with "Allow Siri When Locked" plus Face ID is truly zero-touch is **unverified on a device**.
- **What the user hears / sees.** Confirmation: "Police report logged". Refusal examples: "No GPS fix yet. Try again in a moment.", "GPS fix is out of date. Try again in a moment.", "Already logged a moment ago.", "Unlock your phone to log a report." None of these include coordinates. A duplicate while the Undo snackbar is up stays visually quiet on screen (same as a second button tap) but Siri still gets a spoken reason from `reportNotice` / `alreadyLogged`.
- **Undo.** There is no undo intent (none was asked for). Undo remains the on-screen snackbar, meant to be used while parked or by a passenger.

## Tests (`GhostLaneTests/GroupETests.swift`, 4)

Lock guard refuses even if a "logged" notice is present; spoken confirmation and refusal mapping for accept / noFix / staleFix / duplicate / info / nil notice; every spoken string is checked for coordinate-like decimals, "latitude", "longitude" and "°"; spoken warning cue no longer contains "Heads up". Existing `ReportPolicy` tests for debounce and fix age are unchanged.

## Unverified (needs Xcode / a device / Compliance)

- Real AppIntents compile of `ReportPoliceIntent.swift` (Linux used a hand-written AppIntents stub). Shortcuts listing (SI1) and Siri phrase recognition (SI2) cannot be proven here.
- Locked-phone behaviour (SI3): whether iOS always prompts to unlock when `openAppWhenRun` is true, and whether Face ID on a mounted phone counts as no touch.
- App not frontmost / Maps or CarPlay in front (SI4): the intent should open Ghost Lane, then report. Not run here.
- Spoken confirmation over car Bluetooth / steering-wheel Siri (SI6, SI9).
- A pending fresh-fix that takes the full 4 s: Siri should wait and then speak the final result; not timed on a device.
- Race if Siri invokes the intent after a reboot before `AppStore` has opened the container: the user hears "Ghost Lane is not ready yet." rather than a silent drop.
