# Ghost Lane Tracker

> Historical record of the Nov 2026 planning phase. It is no longer kept up to date: the app is on GitHub,
> Codemagic and TestFlight now. See the open pull requests for current work.

Owner of this file: Ghost Lane Project Manager. Last updated: Nov 4, 2026, 12:26 PM ET.

## Ground rules
- Phase 1 is local work only: no accounts, no pushes, no spending.
- Only the Developer changes code, coordinating with the Ghost Lane bot (f74bae19). Everyone else writes findings files.
- No routines. Keep usage lean.
- Spending, new accounts and policy go to Anthony through the CEO.
- Anthony's decisions so far (Nov 4, relayed by the CEO): it's a personal tool for now; if it goes public, it'll be free with ads plus a $0.99 remove-ads purchase. He's enrolled in the Apple Developer Program and is connecting GitHub himself. Codemagic and TestFlight aren't set up yet.

## Phase 1

| # | Task | Owner | Status | Output |
|---|------|-------|--------|--------|
| 1 | Get ready for the first Codemagic simulator build: review compile risks (DriveCoordinator.swift first), and list exactly what Anthony must supply (bundle ID, team ID, App Store Connect API key) | Developer + Ghost Lane bot | Done (ready to try a Codemagic simulator build; iOS code not compiled yet, so expect a short fix loop; 24 logic tests pass; no Swift changes) | /workspace/GhostLane/docs/build-readiness.md |
| 2 | Real-drive test plan | Test Engineer | Done (78 tests: 31 P0, 40 P1, 7 P2; no phone touching while moving; 3 build gates; 3 proposed code blockers sent to the Developer: a false start that never expires, a 61 s drive can become the ghost, permission gaps) | /workspace/GhostLane/docs/test-plan.md |
| 3a | SwiftUI screen review for safe, glanceable use while driving | UI Auditor | Done, code-only (5 P0: Discard beside Stop, report button scrolls away, no undo or double-tap guard, editing allowed mid-drive, ghost delta too small; 10 P1; 8 P2) | /workspace/GhostLane/docs/ui-audit.md |
| 3b | Copy review for slop and while-driving safety | Slop Checker | Done (30 findings: 10 High, 9 Medium, 11 Low; fixes wait on CEO approval, then the Developer) | /workspace/GhostLane/docs/slop-review.md |
| 4 | Static privacy review: confirm location data stays on the phone | Security Tester | Done (location stays on the phone; only Apple place search and map tiles leave it. 3 Medium: search region, file protection, backups and UserDefaults GPS. 2 Low: lock-screen text, PrivacyInfo.xcprivacy needed before TestFlight) | /workspace/GhostLane/docs/privacy-review.md |
| 5 | Background-location permission wording, and Apple's rules on the police-report feature | Compliance Specialist | Done (High: report button needs a pin and a hands-free path, per Ohio's one-touch law; keep police reports private; recommends When In Use only, Option A; tone down race/mph wording. 6 questions for Anthony) | /workspace/GhostLane/docs/compliance-review.md |
| 6 | Port the general rules to RULEBOOK.md | Rules Keeper (audit: CEO + COO) | Draft v0.1 done (38 rules: 27 decided, 9 open, 2 proposed); waiting on CEO/COO audit | /workspace/GhostLane/RULEBOOK.md |
| 7 | Standby | SEO, Growth, Content Writer, 3 user bots | On hold | n/a |

## Needs Anthony (via the CEO)
- For the simulator build: a GitHub repo with the code pushed (codemagic.yaml at the root) and a Codemagic account with the app added. These are new accounts and a push, so Anthony decides.
- For TestFlight later: bundle ID, optional Team ID, App Store Connect API key (issuer ID, key ID, .p8 entered only in Codemagic), the app record's Apple ID, a Distribution cert and App Store profile, and internal testers. See docs/build-readiness.md.
- Codemagic and TestFlight setup (accounts, so his call)
- GitHub connection (he's doing it)
- Compliance questions: answered Nov 4, 12:26 PM ET (1, 2, 4, 6: see Phase 2). Still open: (3) which regions a public build would cover. (5) is moot: there's no Mac, so installs go through TestFlight.

## Phase 2 (CEO approved Nov 4; local edits by the Developer; the Test Engineer re-checks each group)
| Group | Work | Owner | Status |
|---|---|---|---|
| a | Test Engineer's 3 blockers + finding 19 (remove Always and background) | Developer | Done (conditional pass), committed f8302d5 |
| b | UI P0s | Developer | Done (conditional pass), committed 299a01d |
| c | Privacy Mediums + privacy manifest | Developer | Done (conditional pass), committed bba7566 and 284c592 |
| d | Slop Highs, 'ghost' name, 'beat your best' copy, no data collected | Developer | Done (light re-check passed Nov 10), committed 726fc60 |
| a-d+ | Anthony's decisions: When In Use only, no Always, track only while the app is open; Info.plist strings; 'beat your best' copy | Developer | Location part done in (a) |
| - | Mark compliance-review.md and privacy-review.md as superseded by When In Use | Compliance, Security | Asked (held) |
| e | Hands-free Siri reporting: one App Intent, a lock guard on reportPolice, no 'Heads up' in the spoken cue; then a Compliance check against ORC 4511.204; a light Test Engineer check only if needed; then a local commit | Developer, then Compliance | Built Nov 10 (uncommitted, 128/128 tests); Compliance PASSED (voice path under ORC 4511.204(B)(11), pinned button as the (B)(8) fallback; Info.plist When In Use only). Caveat for Anthony: unlock with Face ID or pull over, since typing a passcode while driving isn't allowed. Siri device checks SI1 to SI4 still pending. Committed b2e065c |
| - | Update the test plan for open-app-only tracking and Siri | Test Engineer | Done: v2, 107 tests (45 P0), 29 need no car, gate 4 for Siri. New blocker, finding 19: the code still runs in the background and still asks for Always; it goes into group (a). 7 open questions for the Developer (pause or end on lock or app switch, keep geofences, Siri while locked) |
| - | RULEBOOK audit | Rules Keeper | Done: v0.3.1 approved by the CEO and COO. Waiting on Anthony: 1.7a (TestFlight from the phone only), confirming the interim rules 1.2 and 1.7, and 6 OPEN items |

Anthony's decisions (Nov 4, 12:26 PM ET, his own words, verified): only track while the app is open; police reports stay private; 'beat your best' copy with the Ghost name kept; add hands-free Siri reporting; GitHub and Codemagic wait until phase 2 is done. P1s and P2s wait until after the first build. No accounts, pushes or routines. Approvals for now: CEO approves code; Anthony approves TestFlight builds and releases.

Old queue notes:
- Developer: the Test Engineer's 3 proposed blockers (false start never expires; a 61 s drive can become the ghost; permission and background gaps), then the 5 UI P0s, the privacy Mediums, and the slop Highs. Compliance wording depends on Anthony's answers.

## Done
- Phase 1 reviews complete (Nov 4): all 6 tasks.
- RepairOdds shut down (Nov 4); the team moved to Ghost Lane.


## Status notes
- Nov 4: work paused for usage. Nov 10, 9:18 AM ET: resumed in low-usage mode (one task and one agent at a time). CEO said go: the Test Engineer is doing a light re-check of group d, then the Developer commits it, then I report to the CEO before (e). Old-store cleanup is on hold until Anthony answers.
- Conditions on groups a to c: the Codemagic compile, then simulator and device checks.
- Answered (per the CEO, Nov 10): Ghost Lane was never installed on Anthony's phone, so the old-store cleanup is safe. Decided Nov 4: the privacy manifest declares location as not collected.
- Codemagic waits until group (e) is done (Anthony wants GitHub and Codemagic after phase 2).
