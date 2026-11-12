# Start at A, checkpoints and segments (after c69c9e7)

Written 11 Nov 2026 (America/New_York) by the iOS developer. One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started. Builds on `c69c9e7`.

Anthony's cousin's 9.6 mi drive was timed from the moment Start was pressed, including the drive to the route's start. Anthony also has backroads with many ways through them and wants to know which is quickest on a specific stretch, not counting the neighborhood he is leaving.

## 1. Start at point A

A manual **Start** outside the start circle (or with no GPS yet) no longer starts the official clock at the button press. The live screen shows **Waiting for start point**. Timing, the ghost, and the track used for the summary begin when the car first enters or passes A: already inside at the tap (start as before), entering the circle, or passing through it between two GPS fixes (the crossing is interpolated from the segment-to-circle distance). Auto-start is unchanged: it still begins on leaving the circle.

The official track is trimmed so the first sample is A at `t = 0`. The summary is A to B only. **Stop** while waiting discards the wait; nothing is saved, even if the car is moving toward A.

Waiting is not a pause and is not away time. `StartGate.shouldApplyAwayRules` is false while waiting, so `applyReturn`, the tracking-gap cancel, run-guard cancels, arrival, and `DrivePause` recording are skipped. A 5-minute background hop or a relaunch must not cancel the wait; `ActiveDriveState.waitingForStart` is persisted (optional decode, default `false`) and restore skips the gap check and `applyReturn`, then tries the gate against the current fix if already at A. The coordinator stays on the `@MainActor`. The screen stays awake (`active != nil`).

Pure logic is in `Logic/StartGate.swift` and `GeoPoint` helpers in `Logic/GeoMath.swift` (`firstIntersection`, `closestPoint`, `eastNorth` / `offset`). Wired in `DriveCoordinator.startDrive`, `handle(locations)` (previous fix is captured before `lastLocation` is updated), `openStartGate` / `tryOpenStartGate`, `setPresence`, `restoreActiveDrive`, `requestStop`, `runGuard`, and `finishDrive`. The live overlay is `DriveView.waitingCard`.

## 2. Checkpoints and segments

On a drive **summary** map only, touch and hold the path to drop a pin; it snaps to the nearest point on the track (ignored if more than 150 m off). A second pin makes a named segment (default **Segment 1**, editable). VoiceOver has a “Drop a pin on the path” action at the map center. Route-editor checkpoints are added the same way as Start and Destination (`RoutePointEditor`) and stored as JSON `[CheckpointPin]` on `SavedRoute.checkpointData`.

Segment stats (time and average mph through each stretch, and the split at each checkpoint) sit behind a compact **Segments** row on the summary, which opens a sheet — the summary itself still fits one 6.1" screen and does not scroll (rule 6.17). Ahead of the ghost is green (`Theme.good`); behind is amber (`Theme.behind`); red stays for police.

Segments are global: any saved drive whose track passes within about 40 m of the segment's start pin, then its end pin, in order, gets a time. Time is interpolated at the closest approach of each visit. Repeated passes keep the fastest complete start-then-end traversal (end after start along the path by more than 5 m); a leave-and-re-enter flush so an outbound pass is not merged with a return. Checkpoint splits use the first visit on the drive and on the ghost.

A **Segments** list lives on the Routes tab (no new tab), only if any segments exist — no empty card. Each row shows the best time, which drive or route it came from, and the date. The detail is a ranked list (fastest first), which may scroll. Viewing is allowed while a drive is being timed; rename and delete are locked.

Pure logic is in `Logic/SegmentMatching.swift`. Pin placement and the compact row are in `DriveDetailView`; the sheet and ranked list are in `Views/SegmentViews.swift`.

## 3. SwiftData (migration risk, same as countOverride)

At `adccc61` the change was additive on `GhostLaneSchemaV1` (then still `GhostLaneCurrentSchema`, empty migration plan). That store-open risk is addressed in **Schema V2** below. The additions themselves are:

- New `@Model` `SavedSegment` (`Models/SavedSegment.swift`), all properties defaulted (`id`, `name`, coordinates, `createdAt`, optional `sourceRouteID`).
- New defaulted `SavedRoute.checkpointData: Data = Data()` (empty = no checkpoints), with a `checkpoints` computed helper.

Those stayed defaulted and optional-safe. A future model change should leave V1 and V2 untouched and add `GhostLaneSchemaV3` plus a stage from V2.


## Schema V2

The CEO approved a schema freeze so Anthony's already-installed `fbd2c82` store can open. This supersedes the "additive on V1" risk in section 3.

- **V1** is a frozen snapshot of every `@Model` as shipped at `fbd2c82` (`Models/V1/DriveV1.swift`, `SavedRouteV1.swift`, `PoliceSightingV1.swift`, taken with `git show fbd2c82:<path>`; unique basenames so they do not collide with the live V2 sources in one Xcode target). It has `SavedRoute`, `Drive` and `PoliceSighting` only — no `countOverride`, no `checkpointData`, no `SavedSegment`. `versionIdentifier` is `Schema.Version(1, 0, 0)`, identical to `fbd2c82`.
- **V2** (`versionIdentifier` `2.0.0`) is those models plus the only stored-shape changes after `fbd2c82`: `Drive.countOverride` (`Bool? = nil`), `SavedRoute.checkpointData` (`Data = Data()`), and a new `SavedSegment` model. V2 also has the matching inits and computed helpers (`notCountedReason` passes the override; `checkpoints` wraps `checkpointData`).
- `GhostLaneCurrentSchema` is V2. The app typealiases point at V2, so the rest of the code is unchanged. `AppStore` already builds `ModelContainer` from `Schema(versionedSchema: GhostLaneCurrentSchema.self)` with `migrationPlan: GhostLaneMigrationPlan.self`.
- The plan's `schemas` are `[GhostLaneSchemaV1.self, GhostLaneSchemaV2.self]` and `stages` is `[.lightweight(fromVersion: GhostLaneSchemaV1.self, toVersion: GhostLaneSchemaV2.self)]`.

A real store-open test is **not feasible off-device** (SwiftData does not run on Linux). `ci/check-schema-v1.py`, run by `SchemaFreezeTests`, parses the V1 files and `git show fbd2c82` and asserts the stored property lists (name, type, default, attributes, relationships) match, and that V2 is V1 plus those three additions.

## Tests

`StartGateTests` (7): already inside starts; outside stays waiting; entering starts at the boundary; passing through two outside fixes starts at the first intersection; a miss does not start; trim drops the approach and rebases `t = 0`; waiting is not away.

`SegmentMatchingTests` (10): snap onto the path and ignore a far press; match interpolates within 40 m; miss and reverse order are nil; repeated passes pick the fastest traversal; a checkpoint split versus a faster ghost is behind; rankings include matching drives and skip a miss; default names; `CheckpointList` round-trip.

`ReCheckFixesTests` snapshot: omitted `waitingForStart` decodes as `false`; a full encode/decode round trip still matches.

`SchemaFreezeTests`: runs `ci/check-schema-v1.py` so V1's stored properties match `fbd2c82` and V2 only adds `countOverride`, `checkpointData` and `SavedSegment`. This is not a store-open test.

`UniqueSwiftBasenamesTests`: runs `ci/check-unique-swift-basenames.py` so no two Swift files in the GhostLane or GhostLaneTests target share a basename (the archive at `0addf36` failed on `Drive.stringsdata` because `Models/V1/Drive.swift` collided with `Models/Drive.swift`). The same script runs in the Codemagic `simulator-build` workflow.

## Compile and UI risks (not exercised in Linux `swift test`)

- SwiftData store-open of the `fbd2c82` store through the new V1→V2 lightweight plan is **unverified on a device** (cannot be exercised on Linux). If the on-disk hash did not match frozen V1, launch would fall into the in-memory banner store; the old file is left untouched.
- `DriveCoordinator`, `DriveView`, `DriveDetailView`, `RoutesView`, `RouteEditorView`, and `SegmentViews` are not compiled by the Linux logic-test package (UIKit / SwiftUI / SwiftData / MapKit).
- Summary map long-press uses `MapReader` + `MapProxy.convert` + `LongPressGesture.sequenced(before: DragGesture)`, the same pattern as the route-point editor; behavior on iOS 17 should be checked on a device (gesture vs. map pan, VoiceOver action at camera center).
- The summary already has two confirmation dialogs (Count / Don't count) plus the new Segments sheet. The extra compact row is about 36 pt; the map's `minHeight` 160 flexes so the screen should still not scroll, but this is unverified on a 6.1" phone with Dynamic Type.
- Many map markers (start, end, tortoise, segment pins, a pending pin, checkpoint pins) on one `Map`.
- V1 and V2 both compile `@Model` classes with the same names (`Drive`, `SavedRoute`, `PoliceSighting`) as nested types of different schema enums — the standard SwiftData pattern; relationship inverses are written inside each extension so they resolve to that version's type.

## Calls for Anthony

None required to ship. Optional, on a later TestFlight build: start a drive from outside A and confirm the clock waits until the start circle; after a run, touch and hold the summary path twice to make a segment, then open **Segments** on the Routes tab; add a checkpoint in the route editor and check the split versus the ghost. **Count this run** on the already-saved Work→Home run still applies from a later build, as in fixes 6.
