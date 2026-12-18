# Ghost Lap

A dark, ghost-themed iOS app for people who drive the same route every day. It times each run, keeps the
best one as your **ghost** to beat, predicts how long the drive will take if you leave now (or a bit
later), and lets you log police sightings with one tap so it can warn you about spots you have reported
before, on the days and times you reported them.

* Swift 5 mode, SwiftUI, **iOS 17+**
* SwiftData (storage), CoreLocation (GPS + geofences), MapKit (maps, search), Swift Charts
* One third-party dependency: the Google Mobile Ads SDK (Swift package, non-personalized banners only). No backend;
  all drive, route and location data stays on the device. Remove Ads is a $0.99 StoreKit 2 purchase.
  See [docs/ads.md](docs/ads.md) and [docs/privacy-policy.md](docs/privacy-policy.md).

> **Status (Dec 15, 2026):** Ghost Lap is a personal tool on TestFlight, built by Codemagic from `main`. The app
> compiles and runs on a real iPhone, and about 770 unit tests cover the logic (see Tests below). What shipped, what
> to check on the next road test and what is still open are in [ROADMAP.md](ROADMAP.md).

---

## Features

1. **Routes** – save a route (name, start, destination; pick by search, map tap or current location). The app
   auto-detects the start of a drive when you leave the start geofence and the end when you arrive at the
   destination geofence, plus a manual Start/Stop button. Each drive stores a GPS breadcrumb, departure time,
   arrival time, duration and weekday. A **Free drive** needs no route: on Stop it is filed under the route whose
   start and destination it matched, or saved as a new route (docs/free-drives.md). Any saved run can be moved to
   another route, turned into a new route, or marked as an alternate from its summary.
2. **History** – ghost / average / worst per route, Swift Charts of duration vs. departure time of day (and vs.
   date), a list of all drives, and a map of each drive with the ghost drawn as a line.
3. **Leave-time prediction** – kernel-weighted average over departure time of day (Gaussian, 25 min bandwidth),
   only using drives of the same day type (weekday/weekend), with 2.5x weight for the same weekday. Shows
   "If you leave now it usually takes X", "Leave in N minutes and you'll typically arrive at about the same
   time" (latest departure in the next 60 min whose predicted arrival is no later than leaving now), and a chart of
   predicted arrival by departure minute. During a drive it also shows how far ahead/behind your ghost you are.
4. **Markers** – a one-tap Drive button drops a tagged marker at your current spot (last-used tag, or Police). Tags include Police, Speed trap, Hazard, Pothole, Construction, Note, or a custom label. Markers are clustered within ~300 m;
   patterns such as "Reported near here on 3 of the last 4 Tuesdays, usually 7:00 AM – 8:00 AM" are detected per
   weekday and tag, shown on the Markers tab, and trigger an on-screen warning and a short spoken cue (the app is always open on screen) for Police and Speed trap when you approach a matching spot on a matching day/time. Unpinned markers fade from the map after 30 days (data is kept); pinned markers stay. The Markers tab says clearly that this is
   based only on your own markers. See [docs/markers.md](docs/markers.md).
5. **UI** – dark ghost theme, `Info.plist` location string. Location is **While Using only**: idle, Ghost Lap uses location only while it is open; a session you started keeps timing if you switch apps or lock the phone.
6. **Ads** – non-personalized AdMob banners on History, Routes, Plan and the after-session summary only (never on a live
   screen or during a session), Remove Ads + Restore Purchases + Privacy Policy in Settings (gear on Routes). See [docs/ads.md](docs/ads.md).

Tuning knobs live in `PredictionConfig` (`Logic/PredictionEngine.swift`) and `SightingAnalyzer`
(`Logic/SightingAnalyzer.swift`).

---

## Open it in Xcode (if you have a Mac)

1. Install Xcode 15 or newer.
2. Open `GhostLane.xcodeproj`.
3. Select the **GhostLane** target > **Signing & Capabilities** > tick *Automatically manage signing* and choose your
   **Team** (a free personal Apple ID works for running on your own phone; it just expires after 7 days).
4. Change the **Bundle Identifier** (default placeholder `com.example.ghostlane`) to something unique, e.g.
   `com.yourname.ghostlane`.
5. Plug in your iPhone, pick it as the run destination, press **Run** (Cmd+R). On the phone, trust the developer
   profile under *Settings > General > VPN & Device Management* if asked, and turn on Developer Mode
   (*Settings > Privacy & Security*) the first time.
6. When iOS asks for location, choose **While Using the App**. Ghost Lap asks for nothing beyond that. A drive you
   started keeps timing if you switch apps or lock the phone (blue location indicator); nothing tracks when idle.
7. Run tests with Cmd+U.

If you ever prefer to regenerate the project from the folders on disk instead of using the checked-in
`.xcodeproj`, either run `python3 tools/generate_xcodeproj.py` (no dependencies) or
`brew install xcodegen && xcodegen generate` (uses `project.yml`; note that XcodeGen rewrites
`GhostLane/Info.plist` with the same values).

---

## Building without a Mac (Codemagic)

[Codemagic](https://codemagic.io) is a cloud CI service with macOS build machines. `codemagic.yaml` in this repo
defines two workflows:

| Workflow | What it does | Needs |
| --- | --- | --- |
| `simulator-build` | No signing. Builds the app for an iOS Simulator and runs the unit tests with `xcodebuild`. Saves `GhostLane.app` and the test result bundle as artifacts. | Just a Codemagic account + the repo |
| `testflight` | Signs with an App Store distribution profile, bumps the build number, builds an `.ipa`, uploads it to App Store Connect / TestFlight. | Apple Developer Program membership + App Store Connect API key |

### Step 1: push to GitHub

```bash
cd GhostLane            # or unzip GhostLane.zip first; it already contains a git repo with one commit
git remote add origin https://github.com/<you>/GhostLane.git
git push -u origin main
```

(Create the empty repo on github.com first. The `.git` folder is included in `GhostLane.zip`.)

### Step 2: add the app in Codemagic

1. Sign up / log in at codemagic.io with your GitHub account.
2. **Applications > Add application**, pick your team, connect GitHub, choose the `GhostLane` repository.
3. When asked for the project type choose the native iOS / "Other" option that uses `codemagic.yaml`
   (not a Flutter or React Native template), then **Finish: Add application**.
4. On the app page select the `main` branch and click **Check for configuration file**. You should see the
   two workflows `simulator-build` and `testflight`.

### Step 3: run `simulator-build` first

1. **Start new build**, branch `main`, workflow **simulator-build**.
2. It takes a few minutes. Green = the project compiles and all 24 unit tests pass on Codemagic's Xcode.
3. Artifacts: `GhostLane.app` (simulator build, not installable on a real iPhone) and `TestResults.xcresult`.
4. If it fails, open the failed step and read the first `error:` line in the log (the full log is also in the build
   page). Fix that and push again, or send the error to whoever maintains the app. Pushing to any branch triggers
   this workflow automatically once the webhook exists (Codemagic offers to create it).

### Step 4: what a real iPhone needs

A simulator build cannot run on a phone. For a real iPhone without a Mac you need:

1. **Apple Developer Program membership.** Apple lists it at **99 USD per membership year** (or local
   currency where available), per
   [developer.apple.com/programs/whats-included](https://developer.apple.com/programs/whats-included/)
   (checked 28 Oct 2026). Enroll at developer.apple.com/programs/enroll.
2. **Register the bundle ID.** Pick your own, e.g. `com.yourname.ghostlane`, and register it as an explicit App ID at
   developer.apple.com > Certificates, Identifiers & Profiles > Identifiers. No special capabilities are needed
   (no capabilities; the Location background mode in Info.plist needs no portal setting).
3. **Create the app record** in App Store Connect (My Apps > + > New App) using that bundle ID. Codemagic needs
   it to exist before it can upload. Then copy the app's numeric **Apple ID** (App Information).
4. **Create an App Store Connect API key**: App Store Connect > Users and Access > Integrations > App Store
   Connect API > **+**, access level **App Manager**. Download the `.p8` (only possible once) and note the
   **Issuer ID** and **Key ID**.
5. **Add the key to Codemagic**: Team settings > Team integrations > Developer Portal > Manage keys > Add key.
   Give it a name (e.g. `GhostLane-ASC-key`), paste Issuer ID and Key ID, upload the `.p8`.
6. **Create the distribution certificate in Codemagic**: Team settings > codemagic.yaml settings > Code signing
   identities > iOS certificates > *Generate certificate*, type **Apple Distribution**, choose your API key, then
   **download it and upload it again** (Codemagic shows the password once). Alternatively let Codemagic fetch
   an existing one. Apple allows at most 3 Distribution certificates per team.
   Note: the `ios_signing` block only picks up certificates and profiles that are already stored in Codemagic.
   Also fetch the **App Store** provisioning profile for your bundle ID there (Code signing identities > iOS
   provisioning profiles > *Fetch profiles*, give it a reference name), or add an
   `app-store-connect fetch-signing-files "$BUNDLE_ID" --type IOS_APP_STORE --create` step to the `testflight`
   workflow. See `docs/build-readiness.md`.
7. **Edit three placeholders in `codemagic.yaml`** (all marked `PLACEHOLDER`), commit and push:
   * `integrations.app_store_connect:` the key name from step 5
   * `ios_signing.bundle_identifier:` your bundle id (and set the same value as
     `PRODUCT_BUNDLE_IDENTIFIER` in the Xcode project, see below)
   * `vars.APP_STORE_APPLE_ID:` the numeric Apple ID from step 3
8. **Run the `testflight` workflow** (Start new build > workflow *testflight*). It uploads the build to App Store
   Connect; after Apple finishes processing (usually 5 to 30 minutes) it shows in TestFlight.
9. **Install on your iPhone**: install Apple's **TestFlight** app from the App Store, make sure your Apple ID
   is an App Store Connect user (internal tester: App Store Connect > TestFlight > Internal Testing > add a
   group and yourself), and open the build in TestFlight > Install. Internal testers need no beta review. (Set
   `submit_to_testflight: true` in `codemagic.yaml` only if you want external testers/public links, which need
   Apple's beta review.)
10. Launch it and allow location "While Using the App".

**Changing the bundle ID in the project**: the project ships with the placeholder `com.example.ghostlane`.
Either edit `BUNDLE_ID` at the top of `tools/generate_xcodeproj.py` and run it, or do a find-and-replace of
`com.example.ghostlane` in `GhostLane.xcodeproj/project.pbxproj` (and `project.yml` if you use XcodeGen). The
bundle id in `codemagic.yaml` must match exactly.

---

## Project layout

```
GhostLane/
├── GhostLane.xcodeproj/            Xcode project (+ shared scheme "GhostLane" with the test target)
├── project.yml                     XcodeGen spec, fallback to regenerate the project
├── codemagic.yaml                  Cloud CI: simulator-build and testflight workflows
├── ci/
│   ├── simulator_build_and_test.sh xcodebuild build + test on a simulator, no signing (used by Codemagic)
│   └── pick_simulator.py           Finds an available iPhone simulator UDID on iOS 17+
├── tools/generate_xcodeproj.py     Regenerates project.pbxproj from the files on disk (stdlib only)
├── GhostLane/                      App target
│   ├── GhostLaneApp.swift          @main; creates the SwiftData container and the DriveCoordinator at launch
│   ├── Info.plist                  Location usage string (When In Use only), dark style
│   ├── Assets.xcassets/            App icon, accent color, launch background
│   ├── Logic/                      Pure Swift (Foundation only), unit tested
│   │   ├── GeoMath.swift           GeoPoint, haversine distance, BreadcrumbPoint + (de)serialization
│   │   ├── TimeUtils.swift         Weekday/weekend, time-of-day math, duration/clock formatting
│   │   ├── RouteStats.swift        DriveRecord value type; ghost / average / worst
│   │   ├── PredictionEngine.swift  Kernel-weighted duration prediction, arrival timeline, "leave in N min" advice
│   │   ├── GhostComparer.swift     Live ahead/behind-the-ghost delta from the ghost's breadcrumb
│   │   └── SightingAnalyzer.swift  ~300 m clustering, weekday/time patterns, approach warnings, summary text
│   ├── Models/                     SwiftData @Model types
│   │   ├── SavedRoute.swift        Route: name, start/end coordinates, geofence radius, auto-detect flag
│   │   ├── Drive.swift             One timed run: departure, arrival, duration, weekday, breadcrumb data
│   │   └── PoliceSighting.swift    One map marker (entity name kept): location, time, tag, pin
│   ├── Services/
│   │   ├── DriveCoordinator.swift  CLLocationManager owner: geofences, auto start/stop, GPS recording,
│   │   │                           ghost delta, markers, warnings, notifications, resume after relaunch
│   │   └── MapSupport.swift        GeoPoint <-> CLLocationCoordinate2D helpers, map region fitting
│   └── Views/
│       ├── Theme.swift             Colors, card style, ghost shape, shared small views
│       ├── RootView.swift          Tab bar, scene-phase handling, route picker
│       ├── DriveView.swift         Start/stop, live timer + ghost delta, warnings, one-tap "Drop a marker"
│       ├── PlanView.swift          "If you leave now…", wait-or-go advice, arrival timeline chart
│       ├── HistoryView.swift       Stats tiles, duration charts, drive list
│       ├── DriveDetailView.swift   Map of one drive with the ghost overlay
│       ├── MarkersView.swift       Map of tagged markers, recurring patterns, pin toggle, "own markers only" note
│       ├── RoutesView.swift        Route list, edit, delete, "create return trip"
│       └── RouteEditorView.swift   Name, place search, map tap, current location, geofence radius
└── GhostLaneTests/                 XCTest unit tests
    ├── TestSupport.swift           Fixed UTC calendar + date helper
    ├── PredictionEngineTests.swift Kernel weighting, weekday weighting, day types, timeline, leave-later advice, stats
    ├── SightingAnalyzerTests.swift Clustering, "3 of the last 4 Tuesdays" patterns, warning matching
    └── GhostComparerTests.swift    Ghost delta, breadcrumb round trip, haversine
```

## How auto-detection works (and its limits)

* Auto start only happens while Ghost Lap is open on screen. It never starts a drive from the lock screen or the
  background (When In Use location only).
* For every route with *auto-detect* on, leaving the start circle (the "Start circle" in the route editor) starts a
  drive. After any drive ends there is a 3-minute pause before another auto start, and saving or editing a route
  does not cut that pause short.
* The route picked on the Drive screen starts the moment the first good GPS fix is past the start line (25 m beyond
  the circle), so the drive screen comes up as you cross it. Other auto-detect routes wait for two fixes 75 m past
  the circle. Either way the clock starts at the moment the track left the circle, however long the app was open
  before (nothing from inside the circle is timed). A manual Start of a route run also waits until you leave the
  circle. A Walk/Run on a lap line starts on reaching it. While it waits, the Ready card shows a small map of you and
  the start circle.
* The live Ghost gap compares your time with the ghost's time at the same place on its path, so at the finish it
  agrees with the recap (your time minus the ghost's time).
* A running drive keeps recording while the phone is locked or another app is open (blue location indicator), and
  it still stops and saves itself at the destination.
* The finish line is a circle of 100 m around the destination (smaller if the route's circle is smaller). The
  arrival time is the moment the track crosses that circle, worked out between two GPS fixes, so there is no wait
  after you arrive. Runs saved before this change were timed at a 150 m circle, about 50 m earlier.
* A drive is saved only if it reached the destination, covered most of the route and took a believable time.
  A false start (back at the start, never got far, or far longer than normal) is cancelled and not saved.
* No GPS for over 5 minutes (or the app closed that long): a route drive is ended and not saved. Free drives,
  Track sessions and walks with a lap line are saved up to the gap, so finished laps are kept.
* Free drives, Track sessions and walks with a lap line end on their own after 30 minutes without moving, saved up
  to when you stopped. A manual Start that is still waiting to leave the start circle is cancelled after 30
  minutes without moving.
* If a finished session can't be written to storage, the app says so and keeps a backup, then saves it the next
  time the app opens.
* Use "Create return trip" (long-press a route) for the evening commute so it gets its own ghost and predictions.

## Police reports: scope and caution

Warnings are based **only on the sightings you personally logged on this device**. There is no shared database,
so no warning does not mean no police. Some jurisdictions restrict police-alert apps; check your local rules,
obey the speed limit, and don't interact with the phone in ways that distract you while driving.

## Tests

`GhostLaneTests` covers the start and stop rules, ghost timing, storage migrations, the live map camera, predictions
and more. Codemagic runs them on every push and before every TestFlight build. In Xcode press Cmd+U, or from a
terminal on a Mac:

```bash
./ci/simulator_build_and_test.sh
```

The `Logic/` folder only imports Foundation, so those tests also run on Linux or any Swift toolchain:

```bash
cd ci/logic-tests && swift test
```

(`ci/logic-tests/Package.swift` reuses `GhostLane/Logic` and `GhostLaneTests` through symlinks; nothing is copied.)
