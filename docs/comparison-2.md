# Drive comparison 2 (after 78c720b)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Live Ghost stat on the driving screen, using the same distance alignment as the after-drive summary (`TrackDistanceProfile` from comparison 1). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

The driving overlay is still three glanceable columns (Elapsed, Distance, Ghost) on the existing dark card. No new buttons, no extra cards, no tapping. The number stays large (`title2` rounded, monospaced). Ahead and a gaining chevron use `Theme.good`; behind and a losing chevron use `Theme.behind` (amber). Red stays for police.

## What it does

- Reuses `TrackDistanceProfile` from `GhostComparison`. At the current live distance (`ActiveDriveState.distanceMeters`, clamped to the ghost path length), the raw gap is live elapsed time minus the ghost’s interpolated elapsed time at that mark. Positive is behind, same sign as the summary.
- Smoothing lives in `LiveGhostGap` (pure Foundation, injectable clock): about 1 Hz published output, an EMA (`alpha` 0.35) on the raw gap, and a 0.5 s dead band that matches `GhostDeltaStyle` “even”. Intermediate GPS samples still feed the EMA, but the overlay holds the last published number between ticks so it does not jitter.
- The trend arrow compares the smoothed gap now with the gap about 20 s earlier (or a few hundred meters back if time history is thin). A 2 s hysteresis keeps it from flickering. UI is a small `chevron.up` / `chevron.down` beside the number, hidden when the stretch is holding steady. VoiceOver includes “gaining time” / “losing time”.
- With no ghost path, the Ghost column shows “—” and **First run, setting your ghost** (calm secondary text). A route that already has a ghost is seeded as soon as the drive starts, so it never flashes that empty state.
- VoiceOver no longer announces on every `GhostDeltaStyle` flip from GPS jitter. `LiveGhostGap` emits a cue only after an 8 s minimum interval, and only for a meaningful change (at least 5 s of gap, or a switch between ahead and behind). The first sample is never spoken. `DriveView` posts `AccessibilityNotification.Announcement` when `ghostVoiceOver.sequence` changes.
- `DriveCoordinator` stays `@MainActor`. The old nearest-sample `GhostComparer` is no longer consulted on each fix; `applyLiveGap` publishes `ghostDelta`, `ghostTrend`, and an optional `ghostVoiceOver` on the main actor only.

Logic: `GhostLane/Logic/LiveGhostGap.swift`. Tests: `GhostLaneTests/LiveGhostGapTests.swift`.

## Calls for Anthony

None needed to ship this version. Optional later, if the road feel is off:

- Whether the 20 s trend lookback and 2 s hysteresis match what he sees as “this stretch”.
- Whether VoiceOver’s 8 s floor and 5 s magnitude feel too quiet or too chatty.

## Top 5 real-phone checks (b0418a6 through this commit)

These are the highest-value things to tick on a device, covering deferred-fixes batch 4 (`b0418a6`), comparison 1 (`78c720b`), and this live-gap commit.

1. **Saved data after lock and unlock (`b0418a6`, leftover from the TestFlight 1 protection-class change).** Force-quit Ghost Lap, lock the phone, unlock it, and open the app. It should reach the tabs (a brief “Starting…” is fine) and must not sit on “Waiting for your phone to unlock…”. Routes and History from earlier should still be there — not an empty session that looks like a fresh install, and not a banner about a temporary store or unprotected data. Then lock the phone and try **Report police** (Siri or the widget if the app is not in front): you should get “Unlock your phone to log a report.” and nothing extra written; after a normal unlock, the button still logs as usual.

2. **After-drive stretch chips on a second-or-later run (`78c720b`).** On a route that already has a ghost, finish a real drive. The summary should show 4–8 stretch chips under the standing line, with no scrolling at the default text size on a 6.1" phone. The stretch that lost the most time is thicker amber on the map (not police red). Tapping another chip updates the readout (for example “Stretch 3 · +0:22 behind ghost”). Differences under half a second read `0:00`.

3. **First-ghost empty summary (`78c720b`).** On a route with no previous countable ghost, finish a valid first run. The standing line should say this is your ghost, and there must be no empty chip row and no blank band between the standing line and the rest of the sheet. Opening the same drive from History → All drives should look the same, still without scrolling, and nothing should sit under the tab bar.

4. **Live Ghost number with a ghost, and the first-run empty state (this commit).** On a route that has a ghost, start a drive. The Ghost column should show a signed delta right away (usually `0:00` even with ghost at the start) — never “First run, setting your ghost”. It should update about once a second without jumping on every GPS tick. Ahead is green; behind is amber; the number is never red. After about 20 seconds of clearly gaining or losing time, a small green up-chevron or amber down-chevron should appear next to the number (no extra buttons). On a route with no ghost, start a drive and confirm the Ghost column shows “—” and the exact words “First run, setting your ghost”.

5. **VoiceOver on the live Ghost stat (this commit).** Enable VoiceOver, start a drive on a route that has a ghost, and drive until the gap meaningfully changes (several seconds) or you go from ahead to behind. VoiceOver should speak that change (and may add “gaining time” / “losing time”). It must not announce on every second of the elapsed timer or on tiny GPS wobble. The overlay should stay three large stats — Elapsed, Distance, Ghost — with Stop and Report police still easy to hit.
