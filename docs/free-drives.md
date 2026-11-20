# Free drives and fixing routes after the fact

Pure logic: `GhostLane/Logic/RouteFiling.swift` (tested in `GhostLaneTests/RouteFilingTests.swift`).
SwiftData side: `GhostLane/Services/DriveFiling.swift`. No schema change: filing only sets existing `Drive` fields
(`route`, `ghostEligible`, `savedAnyway`, `alternateGroupId`, `splitMeters`, `rejoinMeters`).

## What "matches a route" means

The same circles that time a run on that route:

- start: the first fix is inside the route's start circle (`StartGate.isInside`, the geofence radius, at least 100 m);
- destination: the last fix is within the arrival tolerance (`DrivePolicy.endTolerance`, 1.5 x radius, at least 150 m).

Tracks are never candidates (a track session belongs to its track). When several routes match, the one whose start
and destination are closest (summed) wins. Direction matters: a reverse trip matches the return route, not this one.

## Free drive (or free walk/run / free session)

- **Drive tab:** a dashed **Free drive** (or **Free walk/run** / **Free session**) chip is the first chip in the route
  row. Tapping it selects it like a route: the card below changes in place to "No route. When you stop, it's filed
  under a matching route or saved as a new one." and the same big Start button (no confirmation popup). With no
  routes in this mode, the chip is selected by default. Start begins timing at once: no start gate, no destination, no
  ghost ("Free run, no route yet"), no runaway guard. Background timing and the 5-minute GPS rule work as for any
  session. A Free session started in Track mode is timed as a free drive (laps need a track layout).
- **Stop** saves it straight away (no "Save anyway?" question; there is no destination). A free run is dropped, with a
  message, if it has no track, is under the drive rules' 20 s floor, covers under 300 m (100 m on foot), or is
  impossibly fast.
- If its first and last fix match a route, it is filed there as a normal run: eligibility, the alternate group and
  best times are computed on that route, and the after-drive summary opens.
- Otherwise a bottom sheet asks to **Save as a new route**: a name (empty = "Free drive, Nov 18"), start and
  destination from the first and last fix (default 250 m circles, auto-detect on), and this run as its first run
  (your ghost if it counts). **Discard drive** deletes it. The sheet cannot be swiped away. The keyboard goes away on
  Return, on a tap outside the field, on a scroll, and with the keyboard's **Done**.
- If the app closes while the sheet is open, the unfiled run (a run with no route) is offered again at the next launch.

## A route drive that stops away from its destination

The existing "Save anyway?" sheet gains choices:

- the run started and ended at **another** route's start and destination: **Save under <route>** (refiled there; it
  counts if it is complete there);
- nothing matches: **Save as new route** (saved, then the new-route sheet; **Keep on <route>** leaves it where it is);
- **Keep as alternate (not counted)**: the old "Save anyway" (it stays in History on this route, never counts);
- **Discard drive** and **Keep driving** as before.

## Edit a saved run (History and the after-drive summary)

The pencil button (top right) on a run's summary, not on track sessions, disabled during a session:

- **Move to another route**: pick the route in a sheet from the bottom. The run is checked again there: it counts
  only if it started and ended at that route's start and destination and its track has no hole; a "Don't count" /
  "Count" choice is kept. Its alternate group is re-detected against that route's usual path.
- **Make a new route from this drive**: the same bottom sheet as above (Cancel instead of Discard); the run moves to
  the new route as its first run.
- **Mark as alternate of its route** / **Mark as usual path**: confirmed from the bottom. An alternate gets the
  detected branch group, or its own new group when no branch is found; usual path clears the group.

Best times, the ghost, averages and predictions are computed from the routes' runs on the fly, so they follow a move
with no extra bookkeeping.
