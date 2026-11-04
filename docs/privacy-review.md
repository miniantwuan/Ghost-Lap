# Ghost Lane — Static Privacy Review

- **Date:** Nov 4, 2026
- **Owner:** Anthony Houdeshell
- **Reviewer:** Security Tester (TRACKER task 4)
- **Scope:** Static, read-only review of the repo at `/workspace/GhostLane` (commit `29e68c1`, the only commit): Swift sources, Info.plist, project.yml, project.pbxproj, codemagic.yaml, ci/, tools/, .gitignore, and git history. No code was edited, nothing was built or run, and no network services were contacted.
- **Not checkable statically:** runtime behavior on a device, the actual on-disk protection class of the SwiftData store, and what Apple's MapKit or MKLocalSearch transmit.

## Verdict
**Recorded location data (drive breadcrumbs, police reports, saved routes) stays on the device.** The app has no networking code, no third-party SDKs, and no dependencies. It has no iCloud/CloudKit, export, or sharing code, and it doesn't log anything. Location reaches Apple in two ways: map tiles (MapKit `Map`), and the place search, which sends the search text plus a region centered on the current location (finding 1). Neither path sends stored history. The main gaps are hardening: the default file protection class and the normal device backups (findings 2–4).

## Findings

### 1. Medium — Place search sends the current location region to Apple
- **Evidence:** `GhostLane/Views/RouteEditorView.swift:209-216`
  ```swift
  request.naturalLanguageQuery = text
  if let loc = coordinator.lastLocation {
      request.region = MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 200_000, ...)
  ...
  let response = try await MKLocalSearch(request: request).start()
  ```
  Map views (`DriveDetailView.swift:21`, `RouteEditorView.swift:114`, `SightingsView.swift:22`) also load Apple map tiles for the area being shown.
- **Impact:** The app's only off-device transmission is a 200 km region around the live position, sent to Apple's servers. Stored drive history is never sent.
- **Fix:** Say so in the privacy copy, or round the region center to a coarse value (or drop it). Declare this accurately if the app ever gets an App Store privacy label.

### 2. Medium — SwiftData store uses the default protection class and default location
- **Evidence:** `GhostLane/GhostLaneApp.swift:13`
  ```swift
  container = try ModelContainer(for: SavedRoute.self, Drive.self, PoliceSighting.self)
  ```
  The repo has no `ModelConfiguration`, no custom store URL, no `FileProtectionType`/`.completeFileProtection`, and no `com.apple.developer.default-data-protection` entitlement (it has no entitlements file at all; `CODE_ENTITLEMENTS` isn't set in the pbxproj).
- **Impact:** The store lands in Application Support (`default.store`) with iOS's default protection, *Complete Until First User Authentication*. After the first unlock following a reboot, the data is decryptable while the phone is locked. A stricter `.complete` class would break background GPS writes while the phone is locked, so `completeUnlessOpen` / `completeUntilFirstUserAuthentication` is the realistic ceiling.
- **Fix:** Set the protection class explicitly to document intent: a `default-data-protection` entitlement of `NSFileProtectionCompleteUntilFirstUserAuthentication` (or `CompleteUnlessOpen`, after testing background writes). Optionally use an explicit `ModelConfiguration(url:)`.

### 3. Medium — Drive history is included in iCloud/iTunes device backups
- **Evidence:** The repo has no `isExcludedFromBackup` anywhere. The store is at the default path (finding 2). The in-progress drive, including its GPS points, is persisted to UserDefaults: `DriveCoordinator.swift:9-15` (`ActiveDriveState` with `points: [BreadcrumbPoint]`) and `:272-273` (`UserDefaults.standard.set(data, forKey: Self.stateKey)`).
- **Impact:** The app has no CloudKit sync, but if iCloud Backup is on, GPS history and police reports are copied into the user's iCloud backup. Apple holds those keys unless Advanced Data Protection is enabled. Unencrypted local backups would also contain them. UserDefaults plists get the default protection class and are backed up too.
- **Fix:** Decide on the policy. Backups may be wanted for a personal tool. To keep the data device-only, set `URLResourceValues.isExcludedFromBackup = true` on the store directory, and move the active-drive state out of UserDefaults into a file in that directory.

### 4. Low — Lock-screen notifications reveal route names and police-report text
- **Evidence:** `DriveCoordinator.swift:196` `"Timing \(route.name). Left the start area."`, `:242`, `:327` `"Police reported ahead? (... m)"`, with the body `text`.
- **Impact:** Anyone looking at the locked phone can see route names and police alerts. Exact coordinates aren't included.
- **Fix:** Optional: use generic text, or rely on the user's "Show Previews: When Unlocked" setting.

### 5. Low — No PrivacyInfo.xcprivacy manifest
- **Evidence:** The repo has no `*.xcprivacy` file. The app uses UserDefaults (`DriveCoordinator.swift:273`, `@AppStorage` in several views), which is a "required reason" API.
- **Fix:** Before any App Store or TestFlight submission, add a `PrivacyInfo.xcprivacy` declaring `NSPrivacyAccessedAPICategoryUserDefaults` (reason `CA92.1`), plus `NSPrivacyTracking = false` and the collected data types (precise location, not linked or used for tracking, if it stays local).

### 6. Info — The background location setup matches the declared strings
- **Evidence:** `Info.plist` has `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, and `UIBackgroundModes = [location]`. The matching code is `DriveCoordinator.swift:96-99` (`requestWhenInUseAuthorization` then `requestAlwaysAuthorization`), `:128-129` (`allowsBackgroundLocationUpdates = true`, `showsBackgroundLocationIndicator = true`), `:136` (turned off when idle), and the region monitoring at `:150`. `project.yml` duplicates the same strings.
- **Note:** This is consistent. The usage-string wording is the Compliance Specialist's task (5). Notifications use `UNUserNotificationCenter` authorization (`:103`), which needs no plist string. There are no unused usage strings (camera, contacts, motion, etc.).

### 7. Info — No secrets in the repo or git history
- **Evidence:** `codemagic.yaml` refers to the ASC key only by integration name, `GhostLane-ASC-key`, which is a placeholder. `APP_STORE_APPLE_ID: 1234567890` and `com.example.ghostlane` are placeholders, not secrets. `DEVELOPMENT_TEAM = ""` in the pbxproj. The repo has no `.p8`, `.p12`, `.cer`, or `.mobileprovision` files. `.gitignore:24-30` excludes them. Running `git log -p --all` with key, token, password, and private-key patterns matched only `.gitignore` lines and README instructions. `ci/` has no credentials.
- **Fix:** None. Keep the ASC key and certificates only in Codemagic's encrypted team integrations.

## Confirmed OK
- **Networking:** no `URLSession`, `URL(string:)`, WebSocket, or `Network` framework in app code. The only `http(s)` strings are in a plist DTD, README links, and a YAML comment.
- **SDKs and dependencies:** no Firebase, Crashlytics, Sentry, or Mixpanel. There's no `Package.swift`, `Package.resolved`, or Podfile, project.yml has no `packages:`, and the pbxproj has no package references. Imports are Apple-only: SwiftUI, SwiftData, Foundation, CoreLocation, MapKit, Charts, Observation, UserNotifications, UIKit.
- **iCloud:** no CloudKit or iCloud entitlements, no `cloudKitDatabase`, no `NSUbiquitous*`.
- **Exports and sharing:** no `ShareLink`, `UIActivityViewController`, `fileExporter`, GPX or CSV export, or `UIPasteboard`. The app writes no files through FileManager, so nothing is left in tmp or Documents. `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are absent, so nothing is exposed in the Files app.
- **Logging:** no `print`, `os_log`, `Logger`, `NSLog`, or `debugPrint` in app code. `didFailWithError` is a silent no-op (`DriveCoordinator.swift:435`). The only `print` calls are in the build scripts `ci/pick_simulator.py` and `tools/generate_xcodeproj.py`, and they don't touch location.
- **ATS:** there's no `NSAppTransportSecurity` key, so the secure defaults apply.
