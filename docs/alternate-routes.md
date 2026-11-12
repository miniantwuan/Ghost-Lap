# Alternate routes

When a drive on a saved route takes a different turn from the usual path, it is recorded as an alternate under that same route. The split point is an automatic checkpoint for comparing the two branches. Alternates never replace the route's ghost, its typical time, or the History Ghost / Average / Worst figures.

## Schema (V3)

V3 is a lightweight SwiftData migration from V2 (`Schema.Version(2, 0, 0)`, frozen at `63241c6`). Three optional fields were added on `Drive`, all defaulting to `nil` so existing drives migrate untouched and stay on the usual path:

- `alternateGroupId: UUID?` — shared by drives that took the same branch; `nil` means the usual path.
- `splitMeters: Double?` — meters along the usual path at the last on-path point before the branch.
- `rejoinMeters: Double?` — meters along the usual path at the first point back on the path, or at the end B.

A separate `SavedAlternate` model was considered and rejected: optional fields are the simpler, safer lightweight change (no new relationships, no backfill, no rename). Grouping and matching are derived in pure Foundation from these fields and the breadcrumbs.

V2 is frozen the same way V1 was: exact copies of the `63241c6` models live in `Models/V2/` as `DriveV2.swift`, `SavedRouteV2.swift`, `PoliceSightingV2.swift` and `SavedSegmentV2.swift` (unique basenames). `ci/check-schema-v2.py`, run by `SchemaFreezeTests`, asserts those snapshots match `git show 63241c6` and that live V3 `Drive` is V2 plus the three optional fields. This is a source-level check, not a store-open test (SwiftData cannot open a store on Linux).

## Detection

At the end of a drive, `DriveCoordinator.finishDrive` matches the new breadcrumbs, in order, against the route's current ghost (the usual path) before the new row is inserted.

- Corridor: 90 m (mid of 80–100 m) around the usual path.
- A branch is a continuous off-path stretch of at least 350 m (mid of 300–400 m). GPS noise and short excursions do not count.
- The snap prefers forward progress along the path, with 80 m of backward slack.
- The split is the last on-path point. Rejoin requires about 80 m of continuous on-path travel (hysteresis) so a single noisy sample does not end a real branch; the recorded rejoin is the first point back. If the drive never comes back, the rejoin is the end B.
- A new drive is matched to an existing alternate when its split and rejoin are within 200 m along the usual path and at least 70% of its off-path samples sit in a 100 m corridor around that branch's prototype. Otherwise it starts a new group (`alternateGroupId`).
- The first drive on a route, or a run with no ghost to compare, is not detected as a branch: it becomes (or stays) the usual path. Existing rows are not backfilled.

All of this is `GhostLane/Logic/AlternateRoutes.swift` (Foundation only) and is covered by `AlternateRoutesTests`: same path, one branch with a rejoin, rejoin at the end B, two different alternates, the same branch reused, GPS noise, and short excursions.

## Ghost isolation

`AlternateRoutes.countsTowardGhost(eligible:groupId:)` is true only for a counted usual-path run (`ghostEligible && groupId == nil`). `SavedRoute.ghostDrive`, `records`, and `stats` use that rule, and so do History's chart, Routes' median distance, Drive summary standing / stretch comparison, `wasBest`, and segment rankings. A faster shortcut cannot become the ghost or corrupt the main path's times.

## UI

- On History (the route's screen), a **Paths** section lists the usual path and each alternate with its best time and drive count. The section is omitted when there are no alternates (no blank band). Copy never calls an alternate “Ghost”.
- On the drive summary, an alternate gets one compact row: “Beat your best by 0:12”, “0:12 behind your best”, or “Even with your best,” comparing split-to-rejoin time against the other branch's best. Ahead is `Theme.good` (green); behind is `Theme.behind` (amber); never police red (`Theme.warning`). The row is omitted when there is no branch or the other branch cannot be timed. The summary still fits one 6.1" screen without scrolling, with no clipped text and nothing behind the tab bar. Dark-only.

The automatic split is not persisted as a `SavedSegment`, so it does not clutter the Segments list.
