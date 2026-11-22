# Ghost Lap pre-App-Store slop review (f0fc916)

Date: Nov 22, 2026, 3:05 PM ET · Reviewer: Slop Checker · Commit: f0fc916 (`Settings gear on every tab, Speak lap times off by default, location prompt after update/tutorial`) · No code edited.

Reviewed from a read-only worktree at this commit. Focus: Settings, tutorial, Location is off alert, empty states, Remove Ads, leftover debug, product naming, unfinished copy. Also the standing visual checklist, judged from layout code only.

## Verdict

No blockers. User-facing copy says **Ghost Lap**, not Ghost Lane. Remove Ads and Restore Purchases are wired to StoreKit 2. Debug/demo UI is behind `#if DEBUG`. Most findings from the Nov 4 copy review (`docs/slop-review.md`) are gone. What is left is unfinished or mode-blind wording that can look rough in Walk/Run and Track.

## Blockers

None.

- Display name is `Ghost Lap` in `Info.plist:8` and `project.yml` (`CFBundleDisplayName`). `ci/check-branding.py` at this commit: OK (no "Ghost Lane" in app string literals, Info.plist values, or project.yml). Permission string and Siri titles use Ghost Lap. Intents use `\(.applicationName)`.
- Remove Ads (`com.ghostlane.mini.removeads`) is purchased and restored in `PurchaseStore.swift`; Settings shows price, a busy state, outcome messages, and Restore Purchases (`RemoveAdsSection.swift`). The Privacy Policy link (`https://miniantwuan.github.io/ghostlap-privacy/`) loaded and is titled Ghost Lap.
- `#if DEBUG` wraps demo data, the UI-test probes, and the forced tutorial/picker flags. No leftover debug menu, test button, or print-y label in the app target for a Release build.

## Should-fix

1. **Unfinished Plan confidence line (misleading).** `PlanView.swift:104-106`. The low-confidence branch is empty, so every prediction uses the same sentence: `"Usually ±…. From \(sampleCount) \(type) drives near this time."` Low confidence means there were not enough runs near this time of day (plain average of that day type). The line still claims "near this time", and it says "drives" in Walk/Run too. This is the leftover of the Nov 4 Plan-tab finding. Fix: fill the empty `if p.isLowConfidence` with something like `"Rough guess: average of \(p.sampleCount) \(type) \(appMode.noun(count: p.sampleCount)), none near this time."` and use `appMode.noun` on the high-confidence line too.

2. **Screen title stays "Drive" in every mode.** `DriveView.swift:81` (`.ghostChrome(title: "Drive")`) and `DriveView.swift:154` (`Text("Drive")` on the compact title row). The center tab already shows `mode.tabTitle` (Drive / Walk / Track), and Start uses `appMode.noun`. After a mode switch the header still says Drive. Fix: use `appMode.title` in both places.

3. **Live ghost subtitle says "Free run" on a free drive.** `DriveView.swift:460-463`. Exact text: `"Free run, no route yet"` (spoken: `"Ghost, free run, no route yet"`). Shown whenever `state.isFreeDrive` and there is no ghost, including Drive mode, where the chip is "Free drive". Fix: `"Free \(appMode.noun(count: 1)), no route yet"` (and the same in the spoken string). `"First run, setting your ghost"` on the line below is acceptable.

4. **Raw error codes in user-facing location messages.** `LocationAccessPolicy.swift:99`: `"Location problem (code \(code)). Timing may be missing GPS points."` `LocationAccessPolicy.swift:111`: `"Auto start and stop hit a problem (code \(code)). Use the Start button if a drive does not start by itself."` These look like debug leftovers. Fix: drop the code; e.g. `"Location problem. Timing may be missing GPS points."` and `"Auto start and stop hit a problem. Use the Start button if a session does not start by itself."`

5. **Drive-only wording on multi-mode screens** (same habit, several surfaces):
   - `Info.plist:31` (system When In Use prompt): `"Ghost Lap uses your location while the app is open, to time your drives… During a drive you started it keeps the drive timed if you switch apps."` Same string in `project.yml`. This is the first system text a reviewer sees.
   - `LocationAccessPolicy.swift:81` and `:83` (Location is off alert, and the Drive tab card): `"…cannot time drives."` / `"Ghost Lap needs location access to time your drives. Choose While Using the App."`
   - `PlanView.swift:45-46` empty state (also shown in Walk/Run): `"Add a route and log a few drives to get leave-time predictions."` / `"Add your commute"`
   - `HistoryView.swift:42` and `RoutesView.swift:34,38`: `"Add your commute"` for any non-track mode.
   - `RouteEditorView.swift:141,148`: `"Detect drive start and end"` and `"A drive starts when you leave the start circle…"`
   - `DriveView.swift:378-380`: `"Discard this drive?"` / `"Discard drive"` / `"Keep driving"` during a walk or track session too.
   - `DriveDetailView.swift:1153` fallback: `"Drive saved"` (non-best); `"New ghost"` is fine.
   - `DriveSafety.swift:147`: `"Drives cannot be started while Ghost Lap is running without its saved data…"`
   Fix: say "session" or use `appMode.noun` / "drives, walks, runs and track sessions" on the system prompt.

6. **Speak-laps labels do not match, and Settings does not say it is track-only.** `SettingsView.swift:59`: `"Speak lap times"`. `DriveView.swift:668` (track idle card): `"Speak each lap and the gap to best"`. Both bind `TrackPreferences.speakLapsKey`, so the Settings toggle does nothing until a track session. Fix: one label, e.g. `"Speak track lap times"`, in both places.

## Nits

7. **Tutorial always says "Free drive".** `Tutorial.swift:20`: `"Choose a saved route, or Free drive if you have none yet. Press Start when you leave."` Fine on first launch (default mode is Drive). Wrong if Settings replays the tutorial in Walk/Run or Track (`"Free walk/run"` / `"Free session"`). Also `Tutorial.swift:30`: `"Tap Drop a marker during a drive…"` — the live button is icon-only (the words are VoiceOver-only).

8. **Vague Siri / marker refusal.** `ReportPolicy.swift:81`: `"Ghost Lap is not ready yet."` Shown when the SwiftData container is missing (`DriveCoordinator.swift:1253`). Sounds unfinished. Prefer the store-recovery wording, e.g. `"Ghost Lap could not open its saved data."`

9. **Technical recovery banner.** `DriveSafety.swift:150`: `"…(file protection or backup exclusion failed)…"` Rare, but the parenthetical is engineer-speak. Drop it; the rest of the sentence already says the app is running without saved data.

10. **`CFBundleName` is still the target name.** `Info.plist:15-16`: `CFBundleName` = `$(PRODUCT_NAME)` (= `GhostLane`). Home screen and Settings should use `CFBundleDisplayName` (`Ghost Lap`). Leave it unless some system surface (share sheet, etc.) actually shows the short name.

11. **Remove Ads section title.** `RemoveAdsSection.swift:11`: `Section("Ghost Lap")` wraps Remove Ads, Restore Purchases, and Privacy Policy. A heading like `"Purchases"` or `"Support"` fits the rows better.

## Earlier slop review (`docs/slop-review.md`, Nov 4)

Most High and Medium items are fixed at this commit: "Police reported ahead?" is now `"Police spot ~400 m"`; the mid-drive warning is a headline plus one short summary (disclaimer lives on Markers); "Driving (auto-started)" is a small `"Auto"` tag; the Drive tab title is no longer "Ghost Lane"; "geofence" / "breadcrumb" / "Set which point?" / "Tip:" / "swipe to delete" in the header are gone from user-facing strings; Always-authorization copy is gone; ghost/best naming is consistent (`"Race your ghost"`, `"Your ghost:"`, `"New ghost"`). Plan leave-time lines were shortened (`"Go now. Waiting won't help for the next hour."`), except the unfinished low-confidence branch in finding 1.

## Visual checklist (from code, 6.1-inch values in `LayoutMetrics.swift`)

Not flagged — the code at this commit is written to cover the five standing items. Tab roots use `tabRootScrollMargin()` (Drive detail uses `DriveDetailLayout.scrollBottomMargin`). `ToolbarCircleIcon` centers glyphs in a 44 pt frame (Settings gear, pencil). Map round buttons and the live stats card share `Theme.cardStroke`. Stop is a compact capsule in the bottom-right corner, not a full-width pill match (by design in `DriveControlMetrics`). Headers use `.inline` `ghostChrome` or a 44 pt compact Drive title row, which is how the old dead large-title space was removed. I did not run the app or inspect a screenshot, so alignment and real scrolling on a 6.1-inch screen are unverified.

## Could not verify

- A running build or screenshot on a 6.1-inch phone (review is code-only).
- That App Store Connect has a non-consumable product `com.ghostlane.mini.removeads` at $0.99, so the live purchase sheet is not empty. If the product is missing, the row will show `"Remove Ads is not available right now. Try again later."`
- What iOS substitutes for `\(.applicationName)` in Siri phrases (should be the Home Screen name, Ghost Lap).
- AdMob production traffic (release builds correctly refuse Google's test banner unless StoreKit reports a production install).
