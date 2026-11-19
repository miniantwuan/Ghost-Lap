# GPS accuracy

Ghost Lap times drives with the iPhone's own GPS. It uses **When In Use** location only, never Always. Idle, it uses location only while the app is open. During a session the user started, `UIBackgroundModes` `location` with `allowsBackgroundLocationUpdates` (and the blue indicator, `showsBackgroundLocationIndicator`) keeps fixes coming when another app is in front; both are switched on at the start and off at every end (stop, discard, auto-end, false start, error). Eligibility then comes from the track (`AwayFixTracker`): fixes kept flowing, or a background silence up to 60 s whose straight-line jump is within the mode's teleport limit, still counts; a longer silence pauses the run; over 5 minutes with no fixes ends it. This page covers what the app does to get the most accurate timing and path the phone can give, and what the phone can't do.

## What the phone can do

- **Open sky:** about 3–5 m horizontal accuracy, at 1 fix per second.
- **Under trees, between buildings, near overpasses:** often 10–30 m, and fixes can jump.
- **Tunnels and parking decks:** no fix, or 30–65 m estimates for a while.
- **1 Hz is the limit.** At 30 m/s (67 mph) the car moves 30 m between fixes. Without interpolation, a crossing time could be up to 1 s late.

For track days, the future upgrade is an external receiver such as a RaceBox, with 25 Hz GNSS and 10 cm-class accuracy over Bluetooth. That is a separate "track mode" and isn't built.

## 1. Location settings

During a drive, including while waiting for the start point (A):

| Setting | Value | Was |
|---|---|---|
| `desiredAccuracy` | `kCLLocationAccuracyBestForNavigation` | `kCLLocationAccuracyBest` |
| `distanceFilter` | `kCLDistanceFilterNone` | 10 m |
| `activityType` | `.automotiveNavigation` | same |
| `pausesLocationUpdatesAutomatically` | `false` | same |

When no drive is active (the app is open on the Drive tab), the app goes back to `Best` and 10 m to save battery. `DriveCoordinator.applyLocationSettings()` switches the two values when a drive starts or ends. `allowsBackgroundLocationUpdates` and the authorization requests aren't touched.

## 2. Fix-quality filter (`Logic/FixFilter.swift`)

Every fix used for the track and for crossing times goes through `FixFilter`. It is a pure value type with plain inputs, tested in `FixFilterTests`.

1. `horizontalAccuracy < 0` (invalid) or **over 50 m**: dropped.
2. **Stale or cached:** a timestamp more than **2 s** older than now, or not newer than the last accepted fix: dropped. This catches the cached fix iOS hands back first after `startUpdatingLocation`.
3. **25–50 m** is a fallback. It's kept only when no fix of 25 m or better has been accepted for **3 s** (by fix time), so tunnels and urban canyons don't leave gaps. Once a good fix arrives, the fallback closes again for 3 s.
4. **Teleports:** an implied speed over **75 m/s** against the last accepted fix is dropped. The two fixes' accuracies are subtracted from the jump first, so two honest noisy fixes can't look like a teleport.
5. **Acceleration over 12 m/s²** against the last accepted fix is dropped. This is judged from the Doppler speeds (`speed` with `speedAccuracy >= 0`) when both fixes have one. Speeds implied from positions are too noisy at 1 Hz (3–5 m of noise is already ±5 m/s² of phantom acceleration), so without Doppler, only rule 4 applies.

**Recovery (re-anchoring).** Rules 4 and 5 compare against the last accepted fix, so one bad accepted fix (for example a wrong first fix) could reject every good fix after it. To prevent that, after **3 consecutive** motion rejections, or when the next fix comes **more than 10 s** after the last accepted one, the next fix that passes rules 1–3 is accepted as a new anchor without the motion tests. At most 3 good fixes are lost.

`lastLocation`, which markers, pattern warnings and idle start detection use, keeps the older, looser rule (accuracy up to 100 m), so dropping a marker indoors still works.

## 3. Smoothing (`Logic/KalmanTrack.swift`)

A constant-velocity Kalman filter runs on every accepted fix during a drive. It works in a local east/north plane (meters), centered on the first fix and moved to the current estimate every 2 km. The measurement noise is `horizontalAccuracy`², and the process noise is 2 m/s² of unmodelled acceleration. When the fix has a valid Doppler speed and course, they seed the velocity at the start. A gap of more than 10 s restarts the filter. On the noisy synthetic tracks in `KalmanTrackTests`, the smoothed RMS error is about 25–30% below the raw error.

**What raw and smoothed values feed:**

| Value | Source | Why |
|---|---|---|
| Stored breadcrumbs (`Drive.breadcrumbs`, `ActiveDriveState.points`) | **Raw** accepted fixes, as before, plus each fix's `acc` | The record of what the GPS said. Every timing and policy check reads these. |
| Start, finish, checkpoint, segment and split times | **Raw** fixes, interpolated (section 4) | A forward filter lags in turns. Raw fixes on either side of a line give unbiased times. |
| Ghost profiles, the live ghost gap, stretch stats, the heat map | **Raw** breadcrumbs (unchanged) | The live gap compares the live raw distance (`distanceMeters`) with the ghost's profile, which is also built from raw breadcrumbs, so both sides measure the same way. |
| Arrival, cancel and validity rules (`DrivePolicy`) | **Raw** | Unchanged behavior. |
| The drawn live path | **Smoothed** (`ActiveDriveState.smoothed`, kept in lockstep with `points`) | A visibly cleaner line. |
| The distance readout during a drive, and the saved `Drive.distanceMeters` | **Smoothed** (`smoothedDistanceMeters`, with the same arrival trim) | Jitter makes a raw path longer than the real one. The saved distance matches what was on screen. |
| The speed stored per point (heat map, top speed) | The Doppler `speed` when `speedAccuracy >= 0` and `speed >= 0`, otherwise the **filtered** speed | Doppler is the most accurate speed the phone has. |

The smoothed track isn't persisted in the resume snapshot. After a relaunch, the drawn path restarts from a copy of the raw track, and the saved smoothed distance is kept.

## 4. Sub-second crossings (`Logic/CrossingInterpolator.swift`)

Every crossing time is computed in this one helper. It takes the two fixes on either side of the line or point, finds the crossing on the straight segment between them, and uses a time linear in the fraction along that segment, instead of the time of the first fix past it.

| Crossing | Where | Helper |
|---|---|---|
| Manual start (entering or passing through the start circle) | `StartGate.evaluate` | `circleEntry` |
| Auto-start (leaving the start circle, in-app detector) | `DriveCoordinator.handle` → `startDrive(at:startPoint:)` | `firstCircleExit` |
| Finish (entering the end circle) | `DriveCoordinator.handle` → `finishDrive(arrival:arrivalFix:)` | `lastCircleEntry` |
| Checkpoint splits (drive and ghost) | `SegmentMatching.split` → `approaches` | `closestApproach` |
| Segment start and end, segment rankings | `SegmentMatching.match`, `matchOnTrack`, `snap` | `closestApproach` |
| Alternate-route split to rejoin | `AlternateRoutes.branchElapsed` → `SegmentMatching.snap` | `closestApproach` |

Not a crossing, and unchanged: the geofence finish fallback (`handleEnter`, a region event with no fix pair, so it uses the event time), the parked-car arrival in the guard loop (no new fix, so it uses the last fix time), and a finish where the car was already inside the end circle before the run could be saved (it keeps the fix time). Time at a distance mark (`TrackDistanceProfile`, used by the ghost gap and stretches) was already interpolated.

On synthetic 1 Hz tracks (`CrossingInterpolatorTests`), all of these land within 0.1 s of the true time. The first-fix-past method is off by up to 1 s. The existing timing tests didn't need new expectations, because `SegmentMatching` and `StartGate` already used this math. It now lives in one place, and the auto-start and finish are the new interpolated sites.

## 5. GPS quality on the summary (`Logic/GPSQuality.swift`)

Each stored breadcrumb now carries its fix's `horizontalAccuracy` as `acc`. This is an optional key inside the breadcrumb JSON blob, so **no schema change** was needed: it stays V4, and older drives decode with `acc = nil`. The summary computes the median `acc` over the drive's points. Only when that median is **worse than 10 m** does it show **GPS ±N m**, right-aligned in the existing **Whole drive / Stretch N** row, so no new band is added. Older drives without stored accuracy show nothing. VoiceOver reads "GPS accuracy about N meters".

## Walks and runs

On foot the fix filter uses 12 m/s and 2 m/s² (`FixFilter.MotionProfile.onFoot`), the Kalman filter uses 0.5 m/s² process noise (`KalmanTrack.Profile.onFoot`), breadcrumbs are stored every 5 m, and the activity type is `.fitness`. Drive values are unchanged. See docs/modes.md.
