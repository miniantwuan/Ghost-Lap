# Ghost Lap: build readiness for the first Codemagic simulator build

Written Nov 4, 2026 (ET) by the iOS developer. Local work only: nothing was pushed, no account was made, no service was contacted except downloading the public Swift toolchain and reading Codemagic's public docs.

## Bottom line

> **Update (Phase 2 group (a)):** Ghost Lap is now When In Use only, with no background location mode and no Always string. Where this page says `UIBackgroundModes` or the Always usage string is present, that is out of date. See `docs/phase2-group-a.md`.

- The project is ready to try its first **simulator build** on Codemagic. That build needs **nothing from Anthony except a Codemagic account and the code in a GitHub repo** (see "Simulator build needs" below).
- The 24 logic tests pass here on Linux (Swift 6.2), also in Swift 6 language mode with no warnings from our code.
- **Nothing that imports SwiftUI, SwiftData, CoreLocation, MapKit, UIKit or Charts has been compiled.** This box has no Apple SDKs. The first real compile of those files happens on Codemagic. I read every one of them for compile problems and found none I could prove, but "I read it" is not "it compiled".

## 1. What I checked

| Area | How | Result |
|---|---|---|
| 24 logic tests | Built a small Swift package (`ci/logic-tests/`) that reuses `GhostLane/Logic` and `GhostLaneTests` through symlinks. Ran `swift test` with Swift 6.2 on Linux. | **24 of 24 pass.** |
| Logic code under newer rules | Built Logic and tests with `-swift-version 6` and with `-strict-concurrency=complete`. | Compiles. No warnings from our files. |
| `Services/DriveCoordinator.swift` (438 lines) | Line-by-line read for the items in section 2. | No compile error found. Two watch items (risks 3 and 5). |
| `GhostLaneApp.swift`, `Models/*` | Read for SwiftData and container setup. | OK. |
| All 8 view files, `Theme`, `MapSupport` | Read for iOS 17 API use, imports, result-builder problems. | OK. Details below. |
| `GhostLane/Info.plist` | Parsed it. Compared every key with `project.yml`. | Matches `project.yml` exactly. Required keys present. |
| `GhostLane.xcodeproj/project.pbxproj` | Regenerated it with `tools/generate_xcodeproj.py` and diffed. Checked that every ID it refers to exists, brackets balance, and every `.swift` file on disk is in the project (and no extras). | Identical to a fresh regeneration. Consistent. |
| `project.yml` | Read against XcodeGen's rules. Compared with the pbxproj settings. | Looks correct. Could not run XcodeGen (it needs macOS-style tooling). |
| `codemagic.yaml` | Parsed it as YAML. Compared with Codemagic's iOS docs (docs.codemagic.io, "iOS native apps"). | Valid. One doc gap fixed, one gap noted. |
| `ci/simulator_build_and_test.sh`, `ci/pick_simulator.py` | Syntax check. Read. Executable bit is set in git. | OK. Changed (see section 3). |
| App icon | Read the PNG header. | 1024x1024, RGB, **no alpha channel** (Apple rejects icons with alpha at upload). Good. |

### DriveCoordinator specifics

- **Isolation.** The class is `@MainActor @Observable final class ... : NSObject, CLLocationManagerDelegate` (lines 33 to 36). The five delegate methods (lines 409 to 437) are `nonisolated`. The three that do work copy what they need (the region id, the locations) and hop with `Task { @MainActor in ... }`. That is the right shape. Self is safe to capture because a main-actor class is Sendable.
- **Swift mode.** The project builds in Swift 5 mode with `SWIFT_STRICT_CONCURRENCY = minimal` (`project.yml` `settings.base`, and the pbxproj). In that mode none of the Sendable questions (for example passing `[CLLocation]` into the Task) produce errors. Do not switch to Swift 6 mode before the first build. I did not try to make the app Swift 6 clean.
- **init.** `override init()` calls `super.init()` first, then sets the delegate. All stored properties have defaults. `static let shared` is created on the main actor. Fine.
- **Observation.** `let manager` is fine under `@Observable`. The non-tracked `var`s are marked `@ObservationIgnored`. Fine.
- **Background location.** Line 128 sets `allowsBackgroundLocationUpdates = true`. That **crashes at run time** if `UIBackgroundModes` lacks `location`. It has it (Info.plist), so fine.
- **SwiftData.** `ModelContainer(for: SavedRoute.self, Drive.self, PoliceSighting.self)` is correct. All `@Model` properties have defaults. The inverse relationship is declared once (`SavedRoute.drives`, inverse `\Drive.route`), which is enough. `@Attribute(.externalStorage)` on `Data` is fine. The `#Predicate` captures a plain `UUID`, which is allowed.
- **iOS 17 APIs.** `@Observable`, `.environment(coordinator)`, `Map(position:)`, `MapReader`, `Marker`, `MapPolyline`, `MapCircle`, two-argument `onChange`, `onTapGesture` with a location, and `.topBarTrailing` all exist in iOS 17. Nothing needs iOS 18.
- **Imports.** Each file imports what it uses. `Timer.publish` and `.onReceive` rely on Combine coming in through SwiftUI, which works.

## 2. Info.plist and entitlements

| Item | Status |
|---|---|
| `NSLocationWhenInUseUsageDescription` | Present (`GhostLane/Info.plist`, `project.yml` `targets.GhostLane.info.properties`) |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | Present |
| `UIBackgroundModes` = `location` | Present |
| `NSLocationAlwaysUsageDescription` (old key) | Not needed on iOS 11 and later |
| Notifications | No Info.plist key or entitlement needed for local notifications |
| Entitlements file | **None, and none is needed.** Background location is an Info.plist setting, not a capability. Region monitoring and local notifications need no entitlement. |
| `ITSAppUsesNonExemptEncryption` = false | Present (saves the export-compliance question at TestFlight upload) |

Wording of the permission text, and whether to ask for "Always" at all, belong to `docs/compliance-review.md`. I did not change any user-facing text.

## 3. What I fixed (file, change, why)

Source code under `GhostLane/` was **not changed**. I found nothing I could show was wrong, and I did not want to edit code I cannot compile.

| File | Change | Why |
|---|---|---|
| `ci/simulator_build_and_test.sh` | Build step now uses the destination `generic/platform=iOS Simulator`. The simulator is picked and booted only afterwards, for the test step. | Xcode 26 images do not always ship every simulator runtime. Before, a missing simulator would stop the script before anything compiled, so we would learn nothing about compile errors. Now "does it compile?" is answered first. |
| `ci/simulator_build_and_test.sh` | Added `xcodebuild -list` before building. | One log line shows whether the scheme `GhostLane` and both targets are seen. Quick answer if the hand-built project is rejected. |
| `ci/simulator_build_and_test.sh` | Added optional `USE_XCODEGEN=1`. When set, it runs `brew install xcodegen` (if missing) and `xcodegen generate --spec project.yml` before building. Off by default. | The checked-in project was written by a script, never opened in Xcode. This is a one-line switch to the other route if Xcode rejects it. |
| `codemagic.yaml` | Added a commented-out `USE_XCODEGEN` line under the `simulator-build` environment. | Shows where to flip that switch. |
| `ci/logic-tests/Package.swift` (new, plus two symlinks) | Swift package that runs the logic tests with `swift test`. | The README said the tests run under plain `swift test`, but there was no Package.swift. Now there is, and nothing is copied. Run: `cd ci/logic-tests && swift test`. Works on a Mac too. |
| `README.md` | Fixed the claim that `ios_signing` creates provisioning profiles by itself. Added how to run the logic tests. | Per Codemagic's docs, `ios_signing` only fetches certificates and profiles already stored in Codemagic. The old text would have sent Anthony into a failing TestFlight build. |

I did **not** change `codemagic.yaml` to run XcodeGen by default. Reason: the checked-in project is what the README and `project.yml` header call primary, and running both untested routes by default would hide which one broke. See risk 2.

## 4. Remaining risks, ranked

1. **The iOS-only code has never been compiled.** About 2,100 lines across `Services/`, `Models/`, `Views/`, `GhostLaneApp.swift`. Most likely first failures: a SwiftUI or MapKit type-check problem in a view (the Map and Chart builders are the picky spots), or a SwiftData macro complaint. Expect a short fix loop: read the first `error:` line in the Codemagic log, fix, push.
2. **The checked-in `.xcodeproj` was written by a script and never opened in Xcode.** It is consistent on paper, and Xcode normally reads such files. If `xcodebuild -list` fails or says the project is damaged, rerun with `USE_XCODEGEN=1`. `project.yml` is also unverified, so neither route is proven.
3. **The 24 tests run inside the app** (hosted tests: `TEST_HOST` is the app). Launching the app in the simulator creates the SwiftData container and `DriveCoordinator` first. If that crashes at launch, all 24 tests fail even though the logic is fine. If it happens, the fix is to make the test target not use the app as host and compile the `Logic/` files into it.
4. **`xcode: latest` is a moving target** (`codemagic.yaml` lines 16 and 43). It is Xcode 26 era now. New SDKs add warnings and sometimes errors. Once one build is green, pin the exact version Codemagic shows in the log.
5. **DriveCoordinator hop-to-main-actor ordering.** Each delegate callback becomes a separate `Task`. They normally run in order on the main actor, but Swift does not promise it. Worst case is two GPS updates handled out of order, which gives a slightly wrong breadcrumb. Not a build problem. Fix later with `MainActor.assumeIsolated` (iOS 17 and later) if it shows up on real drives.
6. **Older Xcode only:** `RouteEditorView.search()` and `refitCamera()` read the main-actor `coordinator.lastLocation` from plain View methods. That is fine on Xcode 16 and later (SwiftUI's `View` is main-actor there). It would be an error on Xcode 15. Only matters if the Xcode version is pinned old.
7. **Swift 6 language mode would fail** in `DriveCoordinator` and the views. It is off on purpose. Leave it off.
8. **Simulator cannot prove the headline features.** Geofence start and stop, background tracking, "Always" permission and notifications behave differently or not at all in the simulator. They need a real drive on a real phone (`docs/test-plan.md`).
9. **TestFlight workflow gap** (not needed for the simulator build): the `testflight` workflow needs an App Store provisioning profile for the bundle ID in Codemagic, and nothing creates it yet. Two ways to close it (section 6). The `testflight` workflow has never run.

## 5. What cannot be verified without macOS or Xcode

Unverified files (never compiled here):

- `GhostLane/GhostLaneApp.swift`
- `GhostLane/Services/DriveCoordinator.swift`, `GhostLane/Services/MapSupport.swift`
- `GhostLane/Models/Drive.swift`, `SavedRoute.swift`, `PoliceSighting.swift` (SwiftData)
- `GhostLane/Views/*.swift` (all 9 files: SwiftUI, MapKit, Charts)
- `GhostLane/Assets.xcassets` (asset catalog compile)

Verified by actually compiling and running: `GhostLane/Logic/*.swift` (6 files) and `GhostLaneTests/*.swift` (4 files), on Linux.

Also unverifiable here: that `GhostLane.xcodeproj` opens and builds in Xcode, that `project.yml` generates a working project, that the code signs, that the hosted tests launch, and anything about App Store processing.

## 6. What Anthony must supply

### A. Needed for the simulator build (do these first)

| # | Item | Where it goes |
|---|---|---|
| 1 | **A code source Codemagic can read.** GitHub repo (he is connecting GitHub himself). Push `main` with the whole folder. `codemagic.yaml` must be at the repo root. | Codemagic > Applications > Add application |
| 2 | **A Codemagic account**, signed in (GitHub login is fine), and the app added using the `codemagic.yaml` option. | codemagic.io |

Nothing else. No bundle ID change, no team ID, no Apple key, no signing. The placeholder `com.example.ghostlane` builds fine for the simulator. The simulator workflow has no secrets.

### B. Needed only for TestFlight (later)

| # | Item | Where it must be written | Placeholder |
|---|---|---|---|
| 1 | **Bundle ID of his own**, for example `com.<hisname>.ghostlane`. Register it in the Apple Developer portal (Identifiers) as an explicit App ID. No special capabilities. | `codemagic.yaml` `workflows.testflight.environment.ios_signing.bundle_identifier` (line 46, currently `com.example.ghostlane`) | yes |
| | | `project.yml` `targets.GhostLane.settings.base.PRODUCT_BUNDLE_IDENTIFIER` (line 53) and `options.bundleIdPrefix` (line 7) | yes |
| | | `project.yml` `targets.GhostLaneTests.settings.base.PRODUCT_BUNDLE_IDENTIFIER` (line 74), use the same id plus `.tests` | yes |
| | | `GhostLane.xcodeproj/project.pbxproj`, 4 lines (353, 377, 399, 478). Easiest: set `BUNDLE_ID` in `tools/generate_xcodeproj.py` (line 12), then `python3 tools/generate_xcodeproj.py` | yes |
| | All spots must match exactly. | | |
| 2 | **Apple Team ID** (10 characters, developer.apple.com > Membership details). | Not required in any file if Codemagic signs (`xcode-project use-profiles` sets the team from the profile). Optional: `project.yml` `targets.GhostLane.settings.base.DEVELOPMENT_TEAM` (line 61) and `tools/generate_xcodeproj.py` (lines 180, 196). He needs it to hand to us for checking the profile and to see the right team in App Store Connect. | optional |
| 3 | **App Store Connect API key**: Issuer ID, Key ID, and the `.p8` file (downloadable once). Create in App Store Connect > Users and Access > Integrations > App Store Connect API, access **App Manager**. | Entered in Codemagic UI only (Team settings > Team integrations > Developer Portal > Manage keys). **Never commit the `.p8`** (`.gitignore` already blocks `*.p8`). | no |
| 4 | **Name he gives that key in Codemagic.** | `codemagic.yaml` `workflows.testflight.integrations.app_store_connect` (line 41, currently `GhostLane-ASC-key`) | yes |
| 5 | **The app record in App Store Connect** (My Apps > New App, with the bundle ID) and its numeric **Apple ID**. | `codemagic.yaml` `workflows.testflight.environment.vars.APP_STORE_APPLE_ID` (line 52, currently `1234567890`) | yes |
| 6 | **Signing certificate and profile approach.** Recommended: in Codemagic, generate an **Apple Distribution** certificate with the API key (download it once, upload it again), then **fetch the App Store profile** for his bundle ID and give it a reference name. Apple allows 3 Distribution certificates per team. The other way: add an `app-store-connect fetch-signing-files "$BUNDLE_ID" --type IOS_APP_STORE --create` step to the `testflight` workflow (needs a `BUNDLE_ID` variable and the certificate private key as a secret). I did not add it, because it is untested and not needed yet. | Codemagic UI (Team settings > codemagic.yaml settings > Code signing identities) | no |
| 7 | **Testers.** His Apple ID added as an internal tester in App Store Connect > TestFlight. | App Store Connect | no |
| 8 | **Decision:** keep `submit_to_testflight: false` (internal testers only, no beta review). | `codemagic.yaml` `workflows.testflight.publishing.app_store_connect.submit_to_testflight` (line 83) | decision |
| 9 | Optional: an email address for build results. | add `publishing.email.recipients` in `codemagic.yaml` | optional |

Other values already fine and not needed from him: scheme `GhostLane` (matches in `project.yml`, the scheme file and `codemagic.yaml` `XCODE_SCHEME`), `XCODE_PROJECT: GhostLane.xcodeproj`, deployment target 17.0, `MARKETING_VERSION` 1.0 (the `testflight` workflow sets the build number itself).

## 7. Checklist for the first simulator build

1. Anthony pushes the folder to a GitHub repo, adds it in Codemagic, picks the `codemagic.yaml` option.
2. Start a build by hand: branch `main`, workflow **simulator-build**.
3. Read the log in order: `xcodebuild -version`, `=== project and scheme check ===`, `=== xcodebuild build ===`, `=== xcodebuild test ===`.
4. If it fails, send the **first `error:` line** and the lines around it. Do not send the whole log.
5. If the failure is at `xcodebuild -list` (project unreadable), set `USE_XCODEGEN: "1"` (uncomment the lines in `codemagic.yaml`) and rerun.

## 8. TestFlight config filled in (2026-11-10)

The simulator build passed at `ea04254`. Section 6B's placeholders are now real values:

- **Bundle ID** `com.ghostlane.mini` (tests: `com.ghostlane.mini.tests`), set in `codemagic.yaml` `ios_signing.bundle_identifier`, `project.yml` (`bundleIdPrefix` `com.ghostlane` and both targets), `tools/generate_xcodeproj.py` `BUNDLE_ID`, and the regenerated `project.pbxproj`.
- **Team ID** `4HK3V25X32` as `DEVELOPMENT_TEAM` in `project.yml` and the generator/pbxproj. `codemagic.yaml` doesn't reference it.
- **App Store Connect Apple ID** `6833259650` (`APP_STORE_APPLE_ID`). The integration name stays `GhostLane-ASC-key`. No `.p8` is in the repo.
- **Home-screen name** (`CFBundleDisplayName`) is now **Ghost Lap**, because the store name Ghost Lane was taken. Target, module, scheme and folder names are unchanged. The Siri phrase already used `\(.applicationName)`, so it follows the display name. The App Intent title is now "Report police in Ghost Lap" (a static title can't use the token).
- `submit_to_testflight` stays `false`.
- **Siri capability: deliberately not added.** The App Intents / App Shortcuts route needs no Siri entitlement. Only SiriKit (INIntent) extensions need `com.apple.developer.siri`. Adding it would also force that capability onto the App ID and the profile, and a mismatch fails signing. The App ID can stay with no special capabilities.
- **Update (branding pass):** all user-facing text now says Ghost Lap: in-app copy, Siri/App Intent titles, spoken text, the location permission string and these docs. `ci/check-branding.py` keeps it that way. Internal identifiers (bundle ID, target, module, store, schema names) are unchanged on purpose.

Anthony still needs to do (Codemagic UI, before the first `testflight` run): make sure the explicit App ID `com.ghostlane.mini` exists in the Developer portal (it does if the ASC app record was made with it). Then, in Codemagic > Team settings > codemagic.yaml settings > Code signing identities, generate or upload an **Apple Distribution** certificate and fetch the **App Store** provisioning profile for `com.ghostlane.mini`. Finally, add himself as an internal tester in App Store Connect > TestFlight, and start the `testflight` workflow by hand.
