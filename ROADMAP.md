# Ghost Lap roadmap

Last updated: Dec 18, 2026. This replaces `TRACKER.md` (the November planning record) as the place to see where
the app stands. Items marked **(suggestion)** are inferred from the code and docs, not decided by Anthony.

## Where things stand

Ghost Lap is a personal tool on TestFlight, built in Codemagic from `main`. The latest build (PR 5, merged Dec 15)
compiled and the start-circle map shows on the Ready card. Its other two fixes still need a road test.

## Verify on the road next

From PR 5 (road test planned for the morning of Dec 16):

- [ ] **Follow camera:** the map keeps moving between GPS fixes and the car stays centered, about as smooth as North up.
- [ ] **Auto start with a picked route:** the drive screen and stats come up as you cross the start line
      (about 25 m past the circle), not a minute into the drive.
- [ ] **Start-circle map:** the Ready card's small map and its line ("inside the circle" or how far away) match
      where you actually are. (Seen in the build; accuracy not yet checked on a drive.)

From the Dec 15 road test fix (Follow through corners, drive screen buttons):

- [ ] **Follow through big turns:** the map turns smoothly round a 90 degree corner, with no snap about once a
      second to catch up.
- [ ] **Drive screen top:** the stats card's top and bottom line up with the More and map buttons, and ELAPSED,
      DISTANCE and GHOST sit on one line.

From the Dec 18 timer and ghost gap fix:

- [ ] **Timer starts at the circle edge:** with the app open in the start circle for a few minutes first, the
      elapsed time starts from 0:00 as you leave the circle, the same as when you open the app just before leaving.
- [ ] **Ghost gap at the finish:** the Ghost number on the drive screen just before the finish is within a second
      or two of the "Vs ghost" time on the recap.

From PRs 2 and 3, worth confirming on the same drives **(suggestion: the repo has no record of a road test)**:

- [ ] A drive that reaches the destination with the phone locked stops and saves right away, without unlocking.
- [ ] The finish is timed at the 100 m line. New runs end about 50 m further along than runs timed at the old
      150 m line, so they read a few seconds slower than older runs on the same route.
- [ ] Follow turns the map by direction of travel and only stops following after a big pan.
- [ ] Saving a route right after Stop doesn't set off a false auto start.

## Open items

- **Locked-phone data protection review.** Drive data and the live-drive file use "until first unlock"
  protection, not the stricter "Complete" class the privacy review chose. TestFlight fixes 1 made that change so
  the store can open at launch, and PR 2 now relies on it to save a drive while the phone is locked. No security
  and test review of that change is on record. Source: `docs/deferred-fixes-4.md`.
- **Hands-free Siri police reports (test plan gate 4).** The device checks SI1 to SI12 in `docs/test-plan.md`
  have no recorded results. The test plan says not to report while moving until the P0 checks pass.

## Before a public release

Only needed if Ghost Lap goes beyond a personal tool. These are the OPEN items in `RULEBOOK.md`:

- How long drive history is kept, and a delete-all option (6.13). No delete-all exists in the code today.
- Which regions a public build would cover (6.14).
- App Store listing: name, category, privacy answers and keywords (6.15).
- Whether there's a legal or policy review first (2.11).

## Housekeeping (suggestions)

- Mark `RULEBOOK.md` 6.12 and open question 2 as settled: AdMob non-personalized banners and the $0.99
  Remove Ads purchase already ship (`docs/ads.md`).
- Track new bugs and ideas as GitHub issues, so this file can link to them.

## Shipped

- **Dec 15, PR 5:** smoother Follow camera, instant auto start for the picked route, start-circle map on the Ready card.
- **Dec 12, PR 4:** Codemagic fetches full history so the frozen-schema checks run on TestFlight builds.
- **Dec 12, PR 3:** 100 m finish line, sessions end after 30 minutes idle, failed saves warn and keep a backup,
  accurate delete warning, TestFlight builds run checks and tests first, migration tests.
- **Dec 12, PR 2:** stop and save at the destination while locked, arrival timed at the line crossing, map keeps
  following, Follow by direction of travel, simple North up / Follow button.
- **Dec 12, PR 1:** stuck mode picker fixed; tighter auto start and auto stop.
- **Dec 2 to Dec 9:** North up / Follow restored, auto-stop and auto-start fixes, no auto start when opening
  inside a start circle.
- **Nov 22 to Nov 24:** release audits and fixes, App Store screenshots, Walk/Run laps, first-launch tutorial,
  markers hide after 90 days, ads SDK gated on the Remove Ads answer.
- **Nov 4 to Nov 11:** phase 1 reviews, phase 2 fixes (groups a to e), Siri reporting built, TestFlight fixes 1 to 6.

## Decided, not planned

- Dark theme only; no light or high-contrast mode (Anthony, Nov 11).
- Location is When In Use only; nothing tracks when the app is idle (Anthony, Nov 4).
- Police reports stay private on the phone (Anthony, Nov 4).
