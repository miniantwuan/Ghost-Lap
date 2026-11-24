# Ghost Lap — Privacy Review

**Not legal advice.** This is an engineering and policy read of the current Ghost Lane repo (App Store name Ghost Lap), Apple's App Privacy definitions, and the App Privacy answers already recommended in `/workspace/GhostLane-listing/compliance-review-listing.md`. It is not a lawyer's opinion. Laws and Apple's review practice change. Get a lawyer before launch.

- **Date:** Nov 24, 2026 (America/New_York)
- **Reviewer:** Ghost Lane Compliance Specialist
- **Scope:** `/workspace/GhostLane` at `b7e3eeb` ("Gate the ads SDK on this launch's StoreKit answer and drop background location on revoke"). Claims were checked against the code. The live privacy page was fetched this turn. App Privacy answers are reused from the listing review where they still apply. This file supersedes the Nov 4, 2026 static review that previously lived here.
- **Approvals (CEO-relayed, Nov 24, 2026):** Anthony approved ads, session background location, and the privacy page republish. This review did not independently re-read Anthony's messages.

## Verdict

Recorded drives, routes, laps, markers and precise location still stay on the iPhone. The free build also embeds the Google Mobile Ads SDK (AdMob 13.12.0). Those ad-network types must be declared in App Store Connect as in the listing review, even though the app's own `PrivacyInfo.xcprivacy` still marks them as not linked and omits Coarse Location. Background location updates run only during a session the user started, with When In Use authorization only. Unpinned markers older than 90 days are hidden, not deleted, and still count in patterns. The live privacy page now matches that wording.

## Claims checked

### 1. Background location only during a user-started session — supported

- `Info.plist` and `project.yml` set `UIBackgroundModes` to exactly `location`, and have only `NSLocationWhenInUseUsageDescription`. There is no Always usage string (`Info.plist:33-40`, `project.yml:51-54`). `ci/check-location.py` fails if that changes.
- The app requests only When In Use (`DriveCoordinator.swift:267-274`, `:280-283`). A repo search found no `requestAlwaysAuthorization`.
- `allowsBackgroundLocationUpdates` and `showsBackgroundLocationIndicator` are set only from `applyLocationSettings`, and only while a session is active and location is still authorized (`DriveCoordinator.swift:486-501`; `LocationAccessPolicy.swift:21-31`). They are turned off on every end path (the same function is called from `endActiveDriveState`) and at once on a revoke or a denied error (`DriveCoordinator.swift:1927-1954`).
- Idle, continuous updates stop when the app leaves the foreground (`DriveCoordinator.swift:336-344`).

Note, not a failure of the claim above: the coordinator still registers start/end `CLCircularRegion` monitors for routes with auto-detect on (`DriveCoordinator.swift:538-595`). Comments there say idle geofence reactions are only while the app is open, because authorization stays When In Use, and that there is no significant-change, visit, or background geofence work (`DriveCoordinator.swift:62-67`).

### 2. AdMob data collection declared in `PrivacyInfo.xcprivacy` — declared, but not aligned

`GhostLane/PrivacyInfo.xcprivacy` does declare the Google Mobile Ads SDK types the app lists: Device ID, Advertising Data, Product Interaction, Crash Data, Performance Data, and Other Diagnostic Data. `NSPrivacyTracking` is false, and UserDefaults is declared with reason `CA92.1`.

It does **not** match the App Privacy answers in the listing review (Linked yes for Device ID, Advertising Data, Product Interaction and Coarse Location; tracking no):

- Those first three types are marked **not linked** (`PrivacyInfo.xcprivacy:26-27`, `:39-40`, `:51-52`). The file comment still says "none is linked to the user or used for tracking" (`:8-9`).
- **Coarse Location is omitted.** The comment says no location type is declared because precise location never leaves the phone and `coarseLocationCollectionEnabled` is off (`:6-7`; `AdsSDK.swift:27`). The listing review still recommends declaring Coarse Location, because Google's disclosure includes IP-derived coarse location and the privacy policy admits IP-region inference.

Tracking = no in the app manifest matches the recommended answers. The official Google Mobile Ads 13.12.0 manifest, as read in the listing review (same `project.yml` pin, `:14-16`), still differs further: Device ID is linked and marked used for tracking, and Coarse Location is included. Xcode merges that SDK manifest into the app's privacy report. This review did not re-download the SDK zip.

`docs/ads.md` (App Store Connect item 3) still tells Anthony to answer those types as not linked and to omit location. Do not follow that section; use the answers below.

### 3. Ads are non-personalized — supported

Every request sends `npa=1` (`AdConfig.swift:14-15`, `AdsSDK.swift:36-42`). `publisherPrivacyPersonalizationState = .disabled` (`AdsSDK.swift:26`). There is no `NSUserTrackingUsageDescription`, and no App Tracking Transparency or IDFA use (`AdsSDK.swift:6-8`).

### 4. Publisher first-party ID is off — supported

`configuration.setPublisherFirstPartyIDEnabled(false)` is called before `MobileAds.shared.start()` (`AdsSDK.swift:28-32`). The earlier listing review found this still at the SDK default; that is outdated as of commit `726c053`.

### 5. SDK initialization is delayed and gated on Remove Ads — supported

- `GADDelayInitialization` is true in `Info.plist:26-28` and `project.yml:47-48`.
- `AdsSDK.startIfNeeded` starts the SDK only when `AdsGate.mayStartSDK` is true: StoreKit has finished `Transaction.currentEntitlements` for this launch and said Remove Ads is not owned, the launch has not seen ownership, and no session is running (`AdsSDK.swift:17-23`; `AdsGate.swift:5-18`, `:49-60`). A cached "not owned" is not enough. If StoreKit never answers, the gate stays closed.
- The only `startIfNeeded` call site is the banner slot (`AdBannerSlot.swift:150`).

### 6. Markers older than 90 days are hidden, not deleted, and still count in patterns — supported

Unpinned markers past `MarkerExpiry.defaultLifetime` (90 days) fail `isVisible` and are hidden from maps and lists only. Callers must not auto-delete those rows (`MarkerTag.swift:114-141`). `MarkerCatalog.make` and `DriveCoordinator.refreshPatterns` compute patterns from every stored record, including hidden ones (`MarkerTag.swift:210-223`; `DriveCoordinator.swift:1470-1480`). Pinned markers stay visible. Deletes are user actions (for example `undoLastReport` at `DriveCoordinator.swift:1422-1428`).

### 7. Launch is US-only — documented, not enforced in the binary

`docs/ads.md:91` records a US-only launch and no UMP / consent flow until an EEA, UK, or Swiss release. The code does not itself restrict App Store country availability; that has to be set in App Store Connect (and/or AdMob).

## App Privacy answers for App Store Connect

Reuse the compact list from `/workspace/GhostLane-listing/compliance-review-listing.md`. Declare the Google Mobile Ads SDK's practices. Do not declare the app's own drives, routes, laps, markers, precise location, or the Remove Ads entitlement (they stay on device). Do not copy the app's `PrivacyInfo.xcprivacy` as-is.

- **Device ID** — Linked: Yes — Used for Tracking: **No** — Purposes: Third-Party Advertising, Developer Advertising, Analytics
- **Advertising Data** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
- **Product Interaction** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
- **Coarse Location** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics (declare even though `coarseLocationCollectionEnabled` is false)
- **Performance Data** — Linked: No — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
- **Crash Data** — Linked: No — Used for Tracking: No — Purposes: Analytics
- **Other Diagnostic Data** — Linked: No — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics

ATT is not required, and should not be added, for this non-personalized / no-IDFA setup. Update the answers if the SDK is upgraded.

## Live privacy page

Fetched Nov 24, 2026 (America/New_York): <https://miniantwuan.github.io/ghostlap-privacy/> (effective November 20, 2026). It now says unpinned markers older than 90 days are hidden, stay on the iPhone, and still count in recurring patterns — not that they are deleted. That matches the code and `docs/privacy-policy.md`. The listing review had found the hosted page still saying "deleted"; the republish has closed that gap. The page also describes When In Use session background location, non-personalized AdMob ads, and IP-region inference.

## Earlier findings, still in the code

The Nov 4 mediums are already addressed and were left as-is in this pass: place search is rounded to a 0.25° grid (`ProtectedStorage.swift`); the store uses `completeUntilFirstUserAuthentication` and `isExcludedFromBackup`; the in-progress session lives in `ActiveDrive.json`, not UserDefaults; the store opens with `cloudKitDatabase: .none`. Lock-screen notification copy no longer applies (notifications were removed).

*Not legal advice. End of review.*
