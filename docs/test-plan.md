# Ghost Lane: Real-Drive Test Plan (v2)

Owner: Test Engineer. v1 Nov 4, 2026; v2 Nov 4, 2026 (ET), updated for Anthony's product decisions: **track only while the app is open, When In Use location only, no Always prompt; police reports stay on the phone (no sharing); "beat your best" copy with the Ghost name kept; hands-free Siri reporting via App Intents (group e, built after a to d).** Local-only; nothing here changes code. Thresholds are proposed starting values; adjust after the first session.

Where the intended behavior is not yet defined (for example, what a mid-drive phone lock does), the test checks that the behavior is **consistent, stated in the app, and never produces bogus time or distance**, whichever way the Developer chooses (see Questions in Section 7).

## 0. SAFETY (read first, non-negotiable)

1. **Anthony never touches the phone while the car is moving.** No tapping, no looking down to read it, no unlocking, no Settings. Not at red lights either.
2. Every in-car step carries one tag:
   - **P = Parked**: car stopped, in park, parking brake on or engine off. Screenshots and taps only happen here.
   - **PX = Passenger**: a passenger does the tapping, timing, or note-taking. The driver does not.
   - **HF = Hands-free**: phone mounted, app open and everything pre-set while parked, nothing touched until parked again. Siri and car Bluetooth are allowed (voice only; Siri tests only after group e ships).
   - **D = Desk**: no car (XCTest, simulator, static checks, TestFlight install checks).
3. **Pre-departure checklist (parked, every field test):** phone in a mount that does not block the view and is plugged in unless it is a battery test; **Ghost Lane open on the Drive tab with the route selected** (tracking only works while the app is open); screen awake; Driving Focus noted; navigation set by Siri or entered before moving, or running on CarPlay's display (Apple Maps on the phone screen would push Ghost Lane out of the foreground); reference recorder running (see 0.5); battery % screenshot (battery tests).
4. **Post-drive:** park, then capture screenshots and notes. No "quick check" at a light. If a screen must be read mid-drive for a test, that test is PX or is dropped.
5. **Reference capture without touching the phone:** a second phone or dashcam on its own mount recording video with a visible clock (started while parked), or a passenger with a stopwatch calling out landmark names. Pre-scout 3 to 5 landmark split points (overpasses, exit signs, named intersections). Timestamps come from the video afterwards.
6. Obey traffic laws on every test. Never speed or drive erratically to hit a number. Do not run deviation or tunnel tests on unfamiliar or rural roads, in bad weather, or when tired.
7. **Calls:** only an incoming call, answered via car Bluetooth or steering-wheel button, or left unanswered. Anthony never dials. A friend is asked to call at a known time.
8. **No passenger available?** Do not improvise. PX tests are deferred, or replaced as noted in each row (usually: parked variant plus simulator replay). Mark the test "deferred: no passenger" in the results table; it does not count as pass.
9. **Police reports while moving:** until group (e) ships and SI-P0 tests pass, the driver does not report while driving. Report tests are Parked or Passenger only. After (e) ships, the same field tests may run Hands-free by voice.
10. Any unsafe moment (distraction, near miss) stops the test, is logged as a safety issue, and goes to the Developer as P0.

## 1. How to run, and evidence rules

- Tiers: **Tier 0 (no car)** first, then field. Field drives are spent only on what a simulator cannot prove.
- Anthony has no Mac, so tooling is Codemagic (`simulator-build` runs `xcodebuild test`, saves `TestResults.xcresult`) and the logic package. Simulator steps that need a person at a Mac (or XCUITest the Developer adds) are marked **[Mac]**; if neither exists they are deferred, not silently skipped.
- **`ci/logic-tests` (what it is):** a Swift package (`Package.swift`) whose `Sources/GhostLane` is a symlink to `GhostLane/Logic` and `Tests/GhostLaneTests` is a symlink to `GhostLaneTests/`. Run `cd ci/logic-tests && swift test` (works on Linux or a Mac, no Xcode needed). It covers **only the pure logic in `GhostLane/Logic`**: 95 tests after Phase 2 groups (a) and (b): the 24 original (GhostComparer 5, PredictionEngine 11, SightingAnalyzer 8, unchanged) plus 40 in `GhostLaneTests/DrivePolicyTests.swift` plus 20 in `GhostLaneTests/ReCheckFixesTests.swift` plus 11 in `GhostLaneTests/DriveSafetyTests.swift`; re-run independently, 95/95 pass, see `recheck-group-a.md` and `recheck-group-b.md`, see `recheck-group-a.md`. It does not see `DriveCoordinator`, SwiftData, views or App Intents. Any new rule that should be logic-tested (drive validity, debounce, fix age, pause/gap handling) must live in `GhostLane/Logic` as a pure function, with tests in `GhostLaneTests/`.
- The app has no log or GPX export (by design for reports: see PR10). Evidence is screenshots taken parked (Drive Detail map/duration/distance/avg speed, History, Police tab, iOS Settings pages), reference video, **Settings > Privacy & Security > App Privacy Report** (network domains and location accesses per app), TestFlight crash reports.
- Results table per session: ID, date, build number, pass/fail/deferred, numbers, evidence file names.
- Use a **scratch route** (short loop near home) for destructive tests (GH6, TM3 to TM5, TM8). Delete its drives afterwards from History.

## 2. Tier 0: no-car tests

### 2a. Logic tests (XCTest; run with `ci/logic-tests` and on Codemagic)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| DL1 · D · P0 | `cd ci/logic-tests && swift test`; and Codemagic `simulator-build` on the same commit | All tests pass in both (95/95 after groups a and b; the 24 original unchanged) | Terminal output; `TestResults.xcresult` |
| DL2 · D · P0 | New GhostComparer test (needs Dev): path that overlaps itself, live position > 400 m from forward window | Cursor does not jump to a later lap; delta within ±5 s or nil | Test output |
| DL3 · D · P1 | New GhostComparer test (needs Dev): 20 m-spaced breadcrumbs at 5 and 30 m/s with a 60 s stop | Error ≤ 2 s at 5 m/s, ≤ 1 s at 30 m/s; stop never causes a jump larger than the stop | Test output |
| DL4 · D · P1 | New PredictionEngine tests (needs Dev): 1, 2, 3, 10 drives; one 5-hour outlier; DST day; weekend query with only weekday data | No crash; weekend-only-weekday returns nil; outlier moves prediction ≤ 10% (expected to fail today, Finding 11) | Test output |
| DL5 · D · P1 | New SightingAnalyzer tests (needs Dev): 2 reports same spot within 5 s; centroid drifting across a rounding boundary; midnight window | Duplicates do not raise `hits`; cluster id stable as reports are added (expected to fail, Finding 9); midnight handled | Test output |
| DL6 · D · P1 | New SwiftData test, in-memory (needs Dev; **not** runnable in `ci/logic-tests`, only on Codemagic): delete route with 3 drives; delete one drive | Cascade deletes; ghost choice updates | xcresult |
| DL7 · D · P0 | New pure-logic rules (needs Dev; must be in `GhostLane/Logic`): **drive validity** (reached start and end circles, distance ≥ 50% of start-to-end straight line, ≥ 60 s); **false-start expiry**; **short-route finish**; **gap handling** (no distance or time credited across a gap > N s when the app was not frontmost) | 61 s manual drive is rejected as ghost; false start cancelled by return to start circle or timeout; route < 3 min can finish; no bogus distance across a pause | Test output |
| DL8 · D · P0 | New pure-logic rules (needs Dev): **report debounce** (second report within 10 s at same spot ignored or flagged), **fix-age** (reject or flag fix older than 15 s), **undo last report** | Duplicates collapse; stale fix refused; undo removes only the last | Test output |

### 2b. Static and copy checks (no build needed; run from the repo root, the PM or Test Engineer reads results)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| SC1 · D · P0 | Inspect `GhostLane/Info.plist`, `project.yml`, `DriveCoordinator.swift`: `grep -rn -i "always\|requestAlways\|allowsBackgroundLocationUpdates\|UIBackgroundModes" GhostLane project.yml` | No `NSLocationAlwaysAndWhenInUseUsageDescription`; no `requestAlwaysAuthorization`; no string promising background tracking ("in the background", "even with the app closed", "wakes", "Always"); `NSLocationWhenInUseUsageDescription` present and accurate. `UIBackgroundModes` and `allowsBackgroundLocationUpdates` **must agree**: both present or both removed (see Question 1; `allowsBackgroundLocationUpdates = true` without the mode raises an exception) | grep output pasted in results |
| SC2 · D · P0 | `grep -rn -E "URLSession\|ShareLink\|UIActivityViewController\|fileExporter\|Transferable\|NSItemProvider\|UIPasteboard\|CloudKit\|MFMail\|NWConnection\|WebKit\|\.csv\|\.gpx" GhostLane`; check any new App Intent file | 0 hits touching sightings, drives or locations (MapKit search and map tiles allowed and listed); no result value from an App Intent that returns coordinates | grep output |
| SC3 · D · P1 | `grep -rn -i "personal best\|best run\|race your\|geofence" GhostLane`; read Drive/History/Routes/Police tab strings | "Ghost" is the name of the racer; wording is "beat your best" where Anthony specified; no leftover "personal best" / "best run" / "Race your best run"; no "geofence" jargon; no exclamation marks in notifications | grep output |
| SC4 · D · P1 | Privacy manifest and storage: `find . -name "*.xcprivacy"`; read store setup in `GhostLaneApp.swift` | `PrivacyInfo.xcprivacy` present (UserDefaults `CA92.1`); store protection class and backup policy match the decision (group c) | find output |

### 2c. Simulator (Codemagic, or [Mac])

Commands: `xcrun simctl privacy booted grant location <bundle-id>` (When In Use), `xcrun simctl privacy booted reset all`, `xcrun simctl location booted start --speed=<m/s> lat,lon lat,lon ...`, `... run "Freeway Drive"`, `... clear` (dropout), `xcrun simctl launch booted com.apple.Preferences` (send app to background), `xcrun simctl terminate`, `xcrun simctl io booted screenshot`, `xcrun simctl get_app_container booted <bundle-id> data`. The route must exist in the app: create once by hand [Mac], or the Developer adds a launch-argument seed or XCUITest. Bundle ID is still a placeholder.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| DS1 · D · P0 | Fresh simulator → launch | Launches; Drive tab "No route" state; no crash in 30 s | Screenshot |
| DS2 · D · P0 | Route A→B ≈ 10 km, autoDetect on, When In Use, **app in foreground the whole time** → `simctl location start --speed=20` from inside A to inside B | Drive starts ≤ 60 s sim time after A-circle exit; auto-finishes ≤ 15 s after B-circle entry; exactly 1 Drive saved; duration within ±10 s of waypoint math | Drive Detail screenshot; sqlite row count |
| DS3 · D · P1 | Same route, second run at speed 22 | Ghost delta negative and ends within ±5 s of true difference | Screenshots start/mid/end |
| DS4 · D · P1 | Mid-run `location clear` 90 s, then resume | No crash; delta returns ≤ 30 s after; drive finishes; no distance credited as a straight jump > 300 m | Screenshots |
| DS5 · D · P0 | Mid-run send the app to background (launch Settings) for 120 s of simulated movement, then return | Follows the documented behavior (paused or ended): clear on-screen message on return; **no bogus distance or time** (distance unchanged across the gap ±20 m; elapsed not silently including the gap) | Screenshots before/after |
| DS6 · D · P0 | `simctl privacy reset all`, launch, tap Start drive (and the Allow location button) [Mac] | Only the When In Use system prompt ever appears; **no "Change to Always" prompt** at any step | Screenshots of every prompt |
| DS7 · D · P1 | Mid-run `simctl terminate`, relaunch | Documented behavior (discarded, or ended with message); no phantom active drive; no bogus time | Screenshots, UserDefaults plist |

### 2d. UI P0 checks from `ui-audit.md` (no car; run in the simulator [Mac] or TestFlight parked)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| UI1 · P · P0 | Active drive card (P0-1) | Discard is not next to Stop at equal size; Discard needs a confirmation; Stop is large (≥ 72 pt tall) | Screenshot |
| UI2 · P · P0 | Active drive on iPhone SE and a Max-size sim and largest Dynamic Type (P0-2) | Report police is on screen without scrolling in all three | Screenshots |
| UI3 · P · P0 | Report tap (P0-3) | Visible confirmation, undo available for ≥ 5 s, second tap within 10 s does not add a duplicate (links to PR3, SI8) | Screenshots |
| UI4 · P · P0 | Try to edit the route or its circles while a drive is active (P0-4) | Editing blocked or clearly disabled while driving | Screenshot |
| UI5 · P · P0 | Mounted phone, parked, driver seat: look for 1 second, read the ghost delta (P0-5) | Delta readable in one glance and is the largest status text (delta is not smaller than the stopwatch); sign and words present, not color alone | Photo from driver seat |

### 2e. TestFlight build checks

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| DT1 · D · P0 | Codemagic `testflight` → App Store Connect → install on Anthony's phone | Build number higher than previous; installs; launches; no processing error or warning email | TestFlight screenshot |
| DT2 · D · P0 | Install over previous build (second build onward) | Routes, drives, reports intact; no launch crash (Finding 12) | Before/after screenshots |
| DT3 · D · P0 | Fresh install; trigger location prompt | Only the When In Use prompt; text matches `NSLocationWhenInUseUsageDescription`; no mention of background | Screenshot |
| DT4 · D · P1 | Read built plist (unzip ipa, or Codemagic artifact) | Matches SC1 result; no encryption prompt; privacy manifest present | Plist excerpt |
| DT5 · D · P2 | After first field day | TestFlight crash/feedback tab empty or triaged | Screenshot |

## 3. Tier 1: field tests

### 3.1 Drive timing, app open (TM)

Tracking only runs while the app is open. All HF timing runs start with Ghost Lane open on the Drive tab, screen awake. Reference: video timestamp at each circle edge. "Start error" = recorded departure minus reference crossing. The recorded start is the time the exit event is delivered (`DriveCoordinator.swift:374`), not the crossing.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| TM1 · HF · P0 | Home → work, autoDetect on, When In Use, app open on Drive tab at the driveway, phone mounted, screen awake. 5 runs over a week | Start error ≤ 45 s median, never > 120 s; stop ≤ 15 s after end-circle crossing; 1 drive saved per trip (5/5); screen stayed on for the entire trip | Screenshots parked: Drive Detail ×5; video |
| TM2 · P · P0 | Parked at start: tap Start drive, wait 120 s with a stopwatch app next to it, tap Stop | Duration within ±2 s of stopwatch; on-screen stopwatch within 1 s | Photo of both |
| TM3 · HF · P0 | False start: scratch route, app open. Leave the start circle, drive 1 km away from the destination, return and park inside the start circle | No saved drive; no lingering "Driving" state 10 min after returning (expected to fail today, Finding 1); next real trip auto-starts | Drive tab screenshot; History |
| TM4 · P · P0 | After TM3, and next morning: close the app, reopen, check Drive tab; then run the real commute | No phantom active drive; real commute timed as its own drive within ±15 s; no entry > 2× typical in History | Screenshots |
| TM5 · HF · P1 | Walk (app open, phone in hand) 300+ m from start circle and back | No saved drive and no lingering state (same expected failure as TM3) | Screenshots |
| TM6 · HF · P1 | Route with a traffic light inside or on the edge of the end circle, and one within 300 m of start. Stop at both | Light after leaving start circle does not start a second drive; end finish only on entering the end circle; exactly 1 drive | Drive Detail; video |
| TM7 · HF · P1 | Route that passes within the end radius early (parallel road) after 3+ min | Drive does not finish early (or record where and how far) | Drive Detail map |
| TM8 · P · P1 | Scratch route: Start, Stop after 61 s; Start, Stop after 50 s | 50 s: not saved, message; 61 s: **not accepted as a drive that can be the ghost** if it did not reach start and end (see GH6) | Screenshots |
| TM9 · P · P1 | ~1 mile route (under 3 min), HF with app open | Records whether auto-stop happens; manual Stop parked works; duration correct (Finding 4) | Screenshot |
| TM10 · P · P1 | At arrival, tap Stop after auto-stop already saved | No crash, no duplicate drive | History |

### 3.2 Ghost race accuracy (GH)

Pre-scout landmarks L1..L4. Run A is the ghost; run B races it. A second phone records video of the road and Ghost Lane screen. Reference delta at Lk = time of B at Lk minus time of A at Lk. Copy wording (Ghost name, "beat your best") is checked in SC3; pass criteria below use the numbers only.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| GH1 · P · P0 | First ever drive on a route (HF, app open); then the second drive | First: no ghost delta, no crash, saved. Second: ghost time visible at start | Screenshots |
| GH2 · HF · P0 | Runs A and B, same route and time of day, video both. Compare displayed delta at L1..L4 and finish | Displayed delta within ±5 s of reference at every split, ±3 s at finish; final delta ≈ (duration B − duration A) ±3 s | Video frames; Drive Detail ×2 |
| GH3 · HF · P1 | B hits a red light A didn't | Delta change across the stop ≈ stop length ±10 s; no jump larger than the stop; delta may freeze while stopped (Finding 11) | Video |
| GH4 · HF · P1 | Legal, planned detour ~600 m (> 400 m off path), rejoin | Delta neutral while off path; recovers ≤ 30 s after rejoin to within ±10 s of expected; no permanent jump | Video; map |
| GH5 · P · P1 | Compare Drive Detail distance with trip meter (reset parked) or map route length | Within ±3% | Photo of trip meter |
| GH6 · P · P0 | Scratch route: manual Start, Stop after 61 s | The 61 s drive does not become the ghost or "new best" (expected to fail today, Finding 3); delete it afterwards | Screenshot of next Start screen |
| GH7 · HF · P1 | Run A auto-started, run B manual-started from inside the start circle, same driving | Same-point delta at 1 km ≤ 10 s off truth; document start-basis bias (Finding 2) | Video |
| GH8 · HF · P2 | Loop crossing the route twice | Delta never jumps > 30 s at the crossing | Map |

### 3.3 Leave-time prediction (LP)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| LP1 · P · P1 | After ≥ 10 real drives: note prediction shown parked before each departure (screenshot) and the saved actual | MAE ≤ 8% of duration or ≤ 3 min, whichever is larger; ≥ 80% of actuals within the shown "±" | Predicted-vs-actual table |
| LP2 · P · P1 | Drive at 3 time bands (e.g., 6:30, 8:00, 17:00); screenshot Leave tab before each | Predictions differ by band in the direction of actuals; leave-later advice matches ±5 min on ≥ 2 of 3 | Screenshots |
| LP3 · P · P1 | Cold start: view prediction with 0, 1, 2, 3 drives | 0: no-drives state; 1 to 2: low confidence or sample count shown, no false precision (currently "±0s", Finding 11); drive 2 within ±25% | Screenshots |
| LP4 · P · P1 | Saturday query with only weekday drives | No weekday data used | Screenshot |
| LP5 · P · P1 | Delete an outlier drive in History | Prediction returns within 5% of pre-outlier | Before/after |
| LP6 · P · P2 | Leave-later advice spot-check 3 days | Never shows a later arrival than leaving now | Screenshots |

### 3.4 One-tap police reports (PR)

Reports stay on the phone and are never shared. Tap-based tests are P or PX. After group (e) ships, run PR2, PR8 and PR9 again as Hands-free using the SI tests.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| PR1 · P · P0 | Parked at a known address with clear sky; tap Report once | Confirmation + haptic; entry on Police tab; coordinates within 30 m; timestamp within 2 s of a clock | Screenshots |
| PR2 · PX · P0 | Passenger taps at a pre-agreed landmark, 3 times. No passenger: defer; run PR1 + DS2 instead | Each entry within 100 m at ≤ 45 mph; timestamp within 3 s of call-out on video | Video; Police tab |
| PR3 · P · P1 | Double-tap < 1 s, then two taps 5 s apart | ≤ 1 entry per 10 s at the same spot, or undo offered (today 2 entries, Finding 8) | Police tab |
| PR4 · P · P1 | Swipe-delete a report | Entry gone; pattern/warning from it gone | Screenshots |
| PR5 · P · P1 | Reboot indoors, open app, tap Report before a fresh fix (or Location Services off) | "No fix" feedback or entry within 100 m; never an entry at 0,0 or hours-old (Finding 7) | Screenshots |
| PR6 · P · P1 | Two reports ~150 m apart; two ~600 m apart | First pair one cluster; second pair separate | Police tab map |
| PR7 · P · P2 | Pattern end-to-end on a scratch install: set date to 2 prior Tuesdays (Set Automatically off), report at same spot each, restore Automatic. Prefer DL5 and the real two-week wait | "2 of last 4 Tuesdays" pattern appears, window ≥ 30 min | Screenshots; remember to restore the date |
| PR8 · HF · P1 | With a pattern: drive toward the spot in its window, app open and mounted | Warning at ≤ 2 km, once per 20 min; **audible** (the app is always foreground now, so a banner never shows: Finding 10) | Video with audio |
| PR9 · PX · P1 | During a timed drive, passenger reports 3 times | Drive duration unaffected (±3 s); distance unaffected | Drive Detail |
| PR10 · P · P0 | **No share/export/upload path.** Open the Police, History, Drive Detail, Routes screens: long-press every row, swipe every row, open every toolbar and menu; try Edit > select > any action | No Share, Export, Copy, Send, Message or Mail action anywhere; deletion only | Screenshots of every menu |
| PR11 · P · P0 | **Local only (network).** Turn on Settings > Privacy & Security > App Privacy Report > Record App Activity a week before; use the app normally including ≥ 10 reports; also run one session with Airplane mode and Wi-Fi off | App Privacy Report lists no network domains for Ghost Lane other than Apple map/search services; nothing contacted at report time; report works identically offline | App Privacy Report screenshots |

### 3.5 App state and screen: foreground only (AS)

Replaces all background/locked/app-closed tracking tests. Intended behavior: tracking runs only while the app is open and the screen is awake. If the app leaves the foreground mid-drive, the drive follows the documented choice (paused with the gap marked, or ended with a message), and on return the app says what happened. No bogus distance or time in any case.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| AS1 · HF · P0 | **Keep screen awake while mounted.** App open, armed (waiting to auto-start) and driving, 30+ min total, Auto-Lock setting left as is | Screen never dims or locks while armed or driving; 5 min after the drive ends (parked, app open) Auto-Lock resumes within the system setting + 1 min | Video of the mount; Auto-Lock setting screenshot |
| AS2 · P · P0 | **Lock mid-drive.** Manual Start, wait 60 s, press side button, wait 120 s, unlock | Documented behavior; clear on-screen message of what happened; distance unchanged across the gap (±20 m); elapsed not silently including the gap, or shown labeled; no saved drive with gap time as drive time | Screenshots before/after |
| AS3 · P · P0 | **App switch mid-drive.** Manual Start, switch to Maps for 2 min, return | Same as AS2 | Screenshots |
| AS4 · HF · P1 | **CarPlay display** (if the car has it): Maps on the car screen, Ghost Lane open on the phone | Timing continuous; Ghost Lane remains frontmost on the phone; no Always or background prompt. No CarPlay: record "n/a" | Drive Detail |
| AS5 · HF · P0 | **App not open.** Close the app (swipe away) at home; drive the usual route; open the app after parking | No drive started; no phantom active drive; message on the Drive tab explains tracking needs the app open; location arrow absent from status bar during the drive | Screenshots; photo of status bar parked |
| AS6 · P · P0 | **Relaunch mid-drive.** Manual Start, force-quit, reopen within 1 min | Documented behavior (discarded or ended with message, or resumed with the gap labeled); never a silent time span across the closed period | Screenshots |
| AS7 · HF · P1 | **Incoming call**, answered via car Bluetooth or left to voicemail | If the app stays frontmost: timing continuous, gap ≤ 10 s. If it leaves the foreground: same as AS2 | Drive Detail |
| AS8 · HF · P1 | A message banner arrives mid-drive (friend texts at a known time; not answered) | Banner does not end the drive; timing continuous | Drive Detail |
| AS9 · P · P1 | Notifications: after AS2, check what the app notifies (if anything) and what is on the lock screen | No unneeded notification; no route name or police text on the lock screen (privacy Low 4); notification permission only requested if still used (Question 2) | Screenshots |

### 3.6 Battery and heat (BT)

Phone is mounted with the screen awake all drive, so cost is higher than before. Method: unplugged, same phone, route and time of day. Control = Apple Maps navigation on CarPlay or the same phone screen on, with Ghost Lane closed. Read % at start and end while parked; repeat 3× or ≥ 2 h cumulative (1-point resolution).

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| BT1 · HF · P1 | 45 to 60 min with Ghost Lane open vs control | ≤ 5% per hour more than the control; total ≤ 20% per hour (proposed) | % screenshots; Settings > Battery page |
| BT2 · P · P0 | After a drive ends, and after the app is closed or backgrounded | Location arrow gone ≤ 60 s after the drive ends in the foreground and ≤ 10 s after the app leaves the foreground | Status bar screenshot |
| BT3 · P · P1 | Overnight 8 h, app closed, vs a baseline night | ≤ 0.5% extra (nothing should run) | % before/after |
| BT4 · HF · P1 | Low Power Mode on before departure, TM1 route | Screen stays on (keep-awake must beat LPM's short auto-lock); fixes and timing as in TM1 | Drive Detail; video |
| BT5 · P · P2 | App open on Drive tab 30 min, parked, no drive | ≤ 5% per 30 min with screen on; record whether idle GPS runs (Finding 17) | % |
| BT6 · HF · P2 | 45 min with phone in a sunny mount | No "iPhone needs to cool down" warning; fixes continue; note brightness | Video; screenshot |

### 3.7 GPS dropouts, tunnels, poor signal, airplane mode (GP)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| GP1 · HF · P0 | Route through a known tunnel or long overpass (≥ 400 m, legal, familiar road), app open | Distance within ±3% of trip meter; avg speed plausible; no zig-zags > 200 m or off-road spikes; timing continuous; delta recovers ≤ 30 s | Drive Detail map |
| GP2 · HF · P1 | Start from a parking garage or deep urban canyon, app open | Auto-start unaffected; first breadcrumb ≤ 60 s of leaving; no bogus 0 mph or jump | Drive Detail |
| GP3 · HF · P1 | Pre-set Airplane mode (Bluetooth on) parked; short familiar route; turn off after parking | Drive timed; start error ≤ 120 s; no crash | Drive Detail |
| GP4 · PX · P1 | Passenger toggles Airplane on then off mid-drive (no passenger: defer) | Breadcrumbs continue; gap ≤ 15 s | Drive Detail |
| GP5 · P · P1 | After GP1/GP2 inspect the breadcrumb | No segment implies > 1.3× the posted limit; zero speed only at real stops (Finding 5) | Map; avg speed |

### 3.8 Permissions, first run, persistence (PM, PS)

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| PM1 · P · P0 | Fresh TestFlight install; first launch; tap Start drive; use for 5 drives over 3 days | The only location prompt is When In Use. **No Always prompt appears at any time**, nor an "Always" upgrade or "Keep Only While Using" prompt later | Screenshot of every prompt; none later |
| PM2 · P · P0 | Settings > Ghost Lane > Location | Options are Never / Ask Next Time / While Using (no Always option); Precise Location On; in-app text matches ("keep the app open"); no text mentions Always | Screenshots |
| PM3 · P · P1 | Choose While Using, leave Precise On (baseline for everything else) | Everything in TM, GH, PR works | Baseline notes |
| PM4 · P · P1 | Precise Location off; tap Report; manual Start then HF 3-min drive | Expect failure today (all points rejected, Finding 6); pass = app explains or asks for full accuracy | Screenshots |
| PM5 · P · P1 | Choose Never / Don't Allow; tap "Allow location" | Button leads to Settings (does nothing today); Report/Start disabled sensibly | Screenshots |
| PM6 · P · P1 | Parked mid-drive: set Location to Never then back | No crash; clear state afterwards | Screenshots |
| PS1 · P · P0 | After 3 drives and 2 reports: force-quit, reboot, reopen | Routes, drives, reports, selected route intact | Before/after |
| PS2 · P · P1 | Manual drive active; reboot; open the app | Documented behavior (as AS6); never silent time across the reboot | Screenshots |
| PS3 · P · P2 | ≥ 50 drives in history | History opens < 2 s; Drive Detail map < 2 s | Screen recording |
| PS4 · D · P2 | Delete and reinstall | Data gone (local-only); Anthony informed | Note |
| PS5 · P · P1 | Settings > [name] > iCloud > Manage Account Storage > Backups > this iPhone: check whether Ghost Lane data is included (privacy Medium 3) | Matches the decision (excluded, or included on purpose); no GPS points left in UserDefaults | Screenshot |

## 4. Group (e): hands-free Siri police reporting (App Intents) (SI)

Built after groups a to d. All run **Hands-free** (phone mounted, app open, nothing touched while moving) unless marked P. Prerequisites: Settings > Siri has "Listen for Hey Siri" and "Allow Siri When Locked" on; the intent appears under Shortcuts. Phrases to test are the ones the Developer registers (try each plus one natural variation). Until the SI P0 tests (SI1, SI2, SI3, SI5, SI6, SI10) pass, the driver does not report while driving (Section 0.9). Compliance checks the law separately.

| ID / Mode / Pri | Setup → Steps | Pass | Evidence |
|---|---|---|---|
| SI1 · P · P0 | Open the Shortcuts app and Settings > Siri > Apps > Ghost Lane | "Report police" intent listed with its phrase(s); running it from Shortcuts logs one report | Screenshots |
| SI2 · HF · P0 | Phone mounted, **unlocked, app open**: say the phrase 10 times across a drive (Bluetooth/in-car mic), ≥ 30 s apart | ≥ 9 of 10 recognized; each logged ≤ 5 s after the phrase; confirmation spoken or visible with no tap | Video with audio; Police tab count parked |
| SI3 · HF · P0 | Phone mounted, **locked**: say the phrase (5 times) | Never needs a tap. Either it logs, or Siri says clearly it needs unlock/open and **nothing is silently lost**; record which. If it needs unlock, flag to Developer (Question 7) | Video; Police tab |
| SI4 · HF · P1 | **App not frontmost** (Maps or CarPlay in front, app in background): say the phrase | Expected, to be confirmed: the intent either opens the app (if designed so) or says it has no fresh location and does not save. Never a silent save with stale or missing location | Video; Police tab |
| SI5 · PX · P0 | At a pre-agreed landmark, driver says the phrase; passenger notes the landmark and time. No passenger: parked at a known address and use SI1 | Entry within 100 m at ≤ 45 mph; timestamp within 3 s of the phrase on video; **fix age at logging ≤ 10 s** (shown or logged); never an entry older than 15 s of fix | Video; Police tab |
| SI6 · HF · P0 | Say the phrase with car audio playing, then with Bluetooth connected | Confirmation heard over the car speakers (or large visible banner), audio resumes, no tap needed | Video |
| SI7 · HF · P1 | Say the phrase twice within 5 s, then once 15 s later | First two: 1 entry (second says "already reported"); third: logs | Police tab |
| SI8 · HF / P · P1 | After a report: say the undo phrase (if built), or later while parked swipe-delete | Last report removed; only the last; patterns refresh; undo never removes older reports | Police tab; video |
| SI9 · HF · P1 | CarPlay and Bluetooth: use steering-wheel Siri button instead of "Hey Siri" | Works; response over car speakers; media pauses and resumes; no phone touch | Video |
| SI10 · P · P0 | After SI2 to SI9: App Privacy Report; read the intent's result type in code | No network domain beyond Apple map/search; no Share or "Run Shortcut" output carries coordinates, time or address | App Privacy Report screenshot |
| SI11 · P · P1 | Read Siri's spoken and shown dialog; open Shortcuts run history | Dialog says only that a report was logged (no street, no coordinates); nothing location-like in run history | Screenshots |
| SI12 · HF · P2 | Radio, passengers talking, "report a pothole" | No false report logged | Police tab count |

## 5. Fix groups re-check (Phase 2)

Each re-check runs the no-car tests and the logic tests, and then only the field tests that the group touches. `ci/logic-tests` runs only `GhostLane/Logic`; if a fix puts the rule inside `DriveCoordinator`, the logic tests cannot see it (ask the Developer to place rules in `GhostLane/Logic`; DL7 and DL8).

| Group | What was fixed | No-car and logic checks | Field confirm (Anthony drives) |
|---|---|---|---|
| **(a) 3 blockers** (1) false-start expiry; (2) 61 s drive / destination check; (3) permission gaps. The Always-related part now means: **While Using is the intended mode and the messaging matches** (nothing asks for or promises Always) | DL1, DL7, SC1, DS2, DS5, DS6, DS7, DT3 | `cd ci/logic-tests && swift test` stays green (95/95 after groups a and b) | TM3, TM4, TM8, GH6, PM1, PM2, PM5, AS5 |
| **(b) UI P0s** (`ui-audit.md` P0-1 to P0-5) | UI1 to UI5, DL8 (debounce/undo) | Same logic run | PR3 (parked), TM1 (screen read after parking), AS1 |
| **(c) Privacy Mediums** (`privacy-review.md` 1 to 3: place-search region, file protection, backups/UserDefaults GPS) | SC2, SC4, PS5; also in the Route editor, run a place search with App Privacy Report and read the request region in code | Same logic run | PR11, PS5 (cellular/Privacy Report week) |
| **(d) Slop Highs** (`slop-review.md` High list: "Police spot" notification wording, 1-line warning card, "Driving" + "Auto" tag, ghost/best naming, report button caption, Info.plist and onboarding wording). Anthony's decisions override two items: the Always usage-string and "Choose Always" onboarding tweaks (now When In Use wording), and the auto-start notification (now moot with foreground-only) | SC3, SC1, DT3, DT4 | Logic run (formatting tests in `PredictionEngineTests` stay green: `testFormatting`) | Read-through parked; PR8 audible check |
| **(e) Siri App Intents** | SI1, SI10, SI11, SC2, DL8 | Logic run (fix-age, debounce, undo as pure rules) | SI2 to SI9, SI12, then PR2, PR8, PR9 repeated as Hands-free |

## 6. Build gate

**Gate 1 (send to TestFlight, all must pass):**
- DL1: `cd ci/logic-tests && swift test` and Codemagic `simulator-build` both all-green (95/95 after groups a and b, plus any tests added for DL2 to DL8).
- SC1 passes: **no Always key, no `requestAlwaysAuthorization`, no copy promising background tracking**; `UIBackgroundModes` and `allowsBackgroundLocationUpdates` agree with the Developer's answer to Question 1 (replaces the old requirement that `UIBackgroundModes` includes location).
- SC2 passes (no network/share/export code touching reports or drives); SC4 (privacy manifest).
- DS1, DS2, DS5, DS6 pass.
- No open Developer finding marked Blocking in Section 7.

**Gate 2 (installed, before any drive):** DT1, DT2 (second build onward), DT3, PM1, PM2.

**Gate 3 (use for real commutes):** every field P0 passes: TM1 to TM4, GH1, GH2, GH6, PR1, PR2 (or deferral logged), PR10, PR11, AS1, AS2, AS3, AS5, AS6, BT2, GP1, PM1, PM2, PS1; plus UI1 to UI5; ≥ 90% of P1 pass; no safety incident; start error ≤ 120 s on all 5 TM1 runs.

**Gate 4 (rely on Siri while driving; group e):** SI1, SI2, SI3, SI5, SI6, SI10 pass (P0); ≥ 90% of SI4, SI7 to SI9, SI11 pass. Until then the driver does not report while moving.

**Blocking findings before Gate 3 (proposed):** 1 (false start never expires), 3 (61 s drive becomes ghost), 5 (permission/denial gaps, reduced to While Using messaging), 19 (undefined behavior when the app leaves the foreground).

## 7. Findings for the Developer (not fixed here)

Line numbers are `GhostLane/` paths in the current tree. Status marks: **STILL**, **CHANGED**, **MOOT** after Anthony's decisions (foreground only, When In Use, no sharing, Siri via App Intents).

1. **False start never expires and blocks the next real drive. CHANGED.** `Services/DriveCoordinator.swift:371-374`, `:179`; the 12 h stale check (`:66`, `:281`) runs only at launch. With foreground-only, "GPS runs all day in the background" and "nothing starts while app is closed" no longer apply, but while the app is open any start-circle exit (walking, passenger, different way) still starts a drive nothing cancels, blocks the next auto-start, and can later save a bogus long drive. Still needs return-to-start cancel, timeout, live stale check.
2. **Start/stop are not door-to-door; auto and manual measure different things. STILL.** `:374`, `:178`, `:359-365`, `:382-383`. Region events may be more timely with the app open, but the start is still the event time, 100 to 250 m after leaving.
3. **A 61 s accidental drive can become the ghost. STILL.** `:214`, `:262`. No check that the drive reached start and end.
4. **Short routes never auto-stop. STILL.** `:359`, `:382` (`> 180`).
5. **Permission and tracking gaps. CHANGED.** Moot: `hasAlwaysAuthorization` (`:72`) never used in any view (now there should be no Always at all); no significant-change monitoring; no resume after a system kill (foreground-only, nothing should run then). Still: `:93-104` denial leads nowhere (no Settings link); `:435` `didFailWithError` swallowed and no `monitoringDidFailFor` (region monitoring has a 20-region limit, 2 per route, if regions remain in use: Question 3); `:347` invalid speed (`-1`) saved as 0.
6. **Precise Location off silently breaks everything. STILL.** `:334` (`horizontalAccuracy <= 100`); no `accuracyAuthorization` check; no `NSLocationTemporaryUsageDescriptionDictionary`. 100 m cutoff also accepts poor fixes.
7. **Police report location can be stale. STILL.** `:295` (`lastLocation ?? manager.location`, no age check), `:336`, `:340`. Becomes a Siri requirement: fix age ≤ 10 to 15 s (SI5, DL8).
8. **No debounce or undo on the report button. STILL, and extends to the Siri intent.** `Views/DriveView.swift` around `:221`. Also `ui-audit.md` P0-3.
9. **Pattern warning keys unstable; warnings direction-blind. STILL.** `Logic/SightingAnalyzer.swift:17-18`; `DriveCoordinator.swift:324`, `:322`; midnight window.
10. **Police warnings are silent when the app is open. CHANGED (more important).** `:398` skips the notification when the app is active, and the app now **is always active** during tracking, so the only cue is a visual card (the driver must not look). Needs a sound or spoken cue. Notifications for background are moot.
11. **Ghost/prediction robustness. STILL.** `Logic/GhostComparer.swift:100`, `:98`; `DriveCoordinator.swift:344`, `:352-354` (delta freezes while stopped); `Logic/PredictionEngine.swift:103-114`; `Views/PlanView.swift:80` ("±0s"); `Views/DriveView.swift:103`.
12. **Launch crash and silent save failures. STILL.** `GhostLaneApp.swift:530-533` (`fatalError`); `DriveCoordinator.swift:235`, `:301`.
13. **No privacy manifest. STILL.** No `PrivacyInfo.xcprivacy`; UserDefaults used (`:273`, `@AppStorage`).
14. **No hands-free path for the police report. CHANGED.** Replaced by group (e): App Intent with Siri. New requirements: works when locked and when not frontmost, or says clearly it cannot (SI3, SI4); returns no coordinates (SI10).
15. **Testability. STILL (now sharper).** `DriveCoordinator` singleton with concrete `CLLocationManager`, `UIApplication`, `UserDefaults`. `ci/logic-tests` can only see `GhostLane/Logic`, so rules for validity, expiry, gap, debounce, fix age and undo must be pure functions there (DL7, DL8).
16. **No drive or log export. CHANGED.** Do **not** add a general export. Anthony's decision is no sharing of police reports and no export unless he asks. If a debug export is ever needed, keep it to drive timing and breadcrumb data only, off by default, never reports. Evidence stays screenshots plus the App Privacy Report.
17. **Battery. CHANGED.** Moot: "GPS all day in the background" and `stopTrackingIfIdle` in the background (`:114-116`, `:133`). Still: `:123-126` best accuracy with `pausesLocationUpdatesAutomatically = false` runs whenever the app is open, even idle (BT5), and `:194` keeps the screen on for the whole drive. The screen on is now the main drain, so the app should also keep the screen awake while armed (Question 5) and the battery plan measures against a screen-on control (BT1).
18. **Region re-registration on every foreground. CHANGED (lower).** `:113`, `:143-168`. Opening the app after already leaving the start circle misses that departure; with foreground-only this is by design but needs a message ("open the app before you leave"). The re-registration is still wasteful; it matters less if regions are replaced by GPS checks (Question 3).

**New findings from the decisions**

19. **Foreground-only is not implemented: the code still tracks in the background and asks for Always. (P0, blocking.)** `DriveCoordinator.swift:99` `requestAlwaysAuthorization`; `:98` comment; `:114-116` keeps tracking when backgrounded with a drive active; `:127-128` `allowsBackgroundLocationUpdates = true`; `:136`; `:194`; `Info.plist:29` and `project.yml:37` (Always string promising background tracking); `Info.plist:36-38` and `project.yml:40-41` (`UIBackgroundModes: location`); `Views/DriveView.swift:88` ("Choose Always ... even with the app closed"); `Views/RouteEditorView.swift:147` ("Needs Always location access"). Also no defined behavior for lock or app switch mid-drive (AS2, AS3, DS5). **Order matters:** removing `UIBackgroundModes` while `allowsBackgroundLocationUpdates = true` remains raises an exception at runtime, so change both together.
20. **Notification code is mostly dead.** `:196`, `:242`, `:327`, `:398`: `notify()` returns whenever the app is active, which is now always while tracking. Either the notification permission request (`:103`) goes, or notifications move to the paused/ended-drive message (Question 2).
21. **Draft Siri requirements to carry into the intent:** debounce (≥ 10 s), fix age ≤ 15 s, undo, no coordinates in the result or dialog, and defined behavior when the app is not frontmost (a When In Use app generally has no location when not in use).

**Questions for the Developer (not decided here)**
1. Should `UIBackgroundModes: location` now be removed? If yes, `allowsBackgroundLocationUpdates` and `showsBackgroundLocationIndicator` go with it. If it stays (for example to survive a brief lock), what is the documented limit?
2. Is the notification permission still wanted, or are notifications dropped entirely?
3. With foreground-only, do region geofences stay, or does the app detect start and end from foreground GPS distance checks (more timely, no 20-region cap)?
4. What happens on lock or app switch: pause with the gap marked, or end the drive with a message? What is shown on return?
5. Keep the screen awake only during a drive, or also while armed on the Drive tab waiting to auto-start?
6. With nothing running in the background, can the store use a stricter file protection class (`privacy-review.md` finding 2 assumed background writes)?
7. For the Siri intent: does it run when locked, when not frontmost, and does it open the app (`openAppWhenRun`)?

Not a bug: `Info.plist` already has accurate When In Use wording; `PoliceSighting`, `Drive`, `SavedRoute` persist in SwiftData with cascade delete; the in-progress drive is saved to UserDefaults every 15 points (privacy Medium 3).
