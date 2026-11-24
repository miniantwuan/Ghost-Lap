# Ads, Remove Ads and privacy (developer notes)

## What ships

- **Google Mobile Ads SDK** (AdMob) as a Swift package: `swift-package-manager-google-mobile-ads`, up to next major from **13.12.0**. It is declared in `project.yml` (`packages:`) and in `tools/generate_xcodeproj.py` (`PACKAGES`), which writes the `XCRemoteSwiftPackageReference` into the checked-in pbxproj. The code targets the **v13 Swift names**: `MobileAds.shared`, `Request`, `Extras`, `BannerView`, `BannerViewDelegate`, `AdSize`, `currentOrientationAnchoredAdaptiveBanner(width:)`. v11 used the `GAD` prefixes (`GADBannerView`, `GADRequest`, `GADMobileAds.sharedInstance()`), so code written for v11 will not compile against this.
- **Non-personalized only** (`Services/AdsSDK.swift`):
  - every request carries `npa=1` (`AdConfig.nonPersonalizedExtras`)
  - `publisherPrivacyPersonalizationState = .disabled`
  - `tagForUnderAgeOfConsent = false`
  - `coarseLocationCollectionEnabled = false`, because from 13.12.0 the SDK collects coarse location by default when the app has location permission
  - no ATT, no IDFA, no `NSUserTrackingUsageDescription`
  - the SDK starts lazily the first time a banner may show, never for Remove Ads owners
- **IDs:**
  - AdMob app ID `ca-app-pub-7377182278016021~5835415952`, the same in `AdConfig.applicationID`, `Info.plist` and `project.yml` (`GADApplicationIdentifier`).
  - The banner unit is chosen **at runtime** by `AdUnitSelector.bannerID(for:isDebug:)` (Logic/AdUnitSelector.swift, pure and tested). `Services/AdUnitStore.swift` feeds it StoreKit 2's `AppTransaction.shared`:

    | Build | Where it was installed (`AppTransaction` environment) | Banner |
    | --- | --- | --- |
    | DEBUG (Xcode, simulator) | any | Google adaptive test `ca-app-pub-3940256099942544/2435281174` |
    | Release | TestFlight (`sandbox`), Xcode StoreKit (`xcode`), unknown, unverified or error | Google test |
    | Release | App Store (`production`, verified) | real `ca-app-pub-7377182278016021/2226188484` |

  - Only `AppTransaction.shared` is read, never `AppTransaction.refresh()`, which can prompt for an Apple Account sign-in. Unverified results and thrown errors count as non-production.
  - **Cache:** the resolved environment is cached in UserDefaults (`ghostlane.adEnvironment`), so the next launch shows the right banner without waiting. The environment is re-resolved and re-cached on every launch, so a TestFlight-to-App-Store move switches to real ads on the next launch.
  - **First launch (no cache yet):** no banner is shown and the SDK doesn't start until StoreKit answers. The real unit is never used before production is confirmed. If the app has been cached as production and is then reinstalled from TestFlight over it, that first launch requests the real unit until `AppTransaction` answers (milliseconds); the banner then reloads with the test unit.
  - `python3 ci/check-ads.py --release` checks that the real unit appears only in `AdUnitSelector`, that it is reachable only through the production path (non-DEBUG and verified production), that everything else uses Google's test unit, and that the app ID matches everywhere.
- **TestFlight shows TEST ads** ("Test Ad" label), so testers can look at and tap them safely.
- **⚠️ App Store installs show LIVE ads.** Never tap an ad in an App Store copy of Ghost Lap. Clicks on your own ads count as invalid traffic, and AdMob can limit or suspend the account.
- **Optional:** registering a phone as an AdMob test device (AdMob > Settings > Test devices) makes it get test ads even in an App Store copy. Without ATT there is no IDFA to register, so this is not required for TestFlight testing.
- **SKAdNetworkItems**: Google's list from https://developers.google.com/admob/ios/quick-start (50 IDs, including Google's `cstr6suwn9`), fetched Nov 14, 2026. The list is the same in Info.plist and project.yml. Refresh it when updating the SDK.

## Where banners go (`Logic/AdPlacementPolicy.swift`)

- **Banners show only on:** History, Routes, Plan, and the summary (`DriveDetailView`) for drives, walks, runs and track sessions. That covers both the summary sheet after a session ends and a summary opened from History.
- **Never on:** the Drive tab (idle or live), the live Track or walk/run screens, Markers, or any editor.
- **Never during a session:** no banner shows while `DriveCoordinator.active != nil`, on any tab.
- **Placement:** `.adBanner(_:)` is a bottom `safeAreaInset` inside each tab's `NavigationStack`, so the banner sits above the tab bar and scroll content ends above it.
- **Collapsed until loaded:** the slot is 0 pt until an ad loads and after a failure, so it never leaves a blank band.
- **Height cap:** ads taller than 90 pt aren't shown.
- **6.1" summary:** the map gives up the banner's height, from a minimum of 160 pt down to 100 pt, so the stats and the lap table still fit.
- **Style:** dark background with a 1 pt hairline.
- **Size API:** SDK 13 deprecates the standard anchored adaptive size in favour of "large" banners (up to 150 pt). We keep the standard one on purpose, so the 6.1" summary fits. The deprecation only causes a compiler warning.

## Remove Ads (`Services/PurchaseStore.swift`, `Logic/RemoveAdsEntitlement.swift`)

- **Product:** `com.ghostlane.mini.removeads`, non-consumable, $0.99.
- **Entitlement:**
  - read from `Transaction.currentEntitlements` at launch, after a purchase and after Restore
  - a `Transaction.updates` listener handles refunds, Ask to Buy and purchases made on other devices
- **Rules (pure, tested):**
  - unverified, revoked/refunded, upgraded and expired transactions never count
  - family-shared purchases count
- **Ads hide immediately:** a verified purchase flips `adsRemoved` right away.
- **Cached at launch:** the last answer is cached in UserDefaults (`ghostlane.removeAdsEntitled`) so ads stay hidden until StoreKit answers.
- **Launch gate (`Logic/AdsGate.swift`, pre-submit security check):** the SDK is never started and no `BannerView` is built until `refreshEntitlements()` has finished for this launch and said Remove Ads is not owned. A cached "not owned" is not permission (reinstall / new device: the cache is missing but the Apple Account may own it). A cached "owned", or "owned" seen at any point this launch (purchase, Restore, a transaction update), closes the gate for the rest of the launch and tears down any banner; a refund reopens it only on the next launch. **Failure / timeout policy:** nothing but a finished "not owned" answer opens the gate and there is no timeout that opens it, so if StoreKit never answers this launch, no ads and no SDK start this launch. `GADDelayInitialization = true` (Info.plist and project.yml) keeps the SDK from doing early work before `start()`. `ci/check-ads.py` enforces the key and the gate.
- **UI:** the Remove Ads row, Restore Purchases (`AppStore.sync()`) and the Privacy Policy link are in the last section of Settings ("Ghost Lap"; gear at the top of Routes). Settings has no banner. Buying and restoring are disabled while a session is being timed.
- **Local testing:** `StoreKit/RemoveAds.storekit` is referenced by the shared scheme's Run action (and `storeKitConfiguration` in project.yml). It isn't bundled.

## Privacy

- **`GhostLane/PrivacyInfo.xcprivacy`:** matches the Nov 24 App Privacy answers (listing section 9).
  - no tracking and no tracking domains
  - Device ID, Advertising Data, Product Interaction and Coarse Location: linked, not tracking; purposes Third-Party Advertising, Developer Advertising, Analytics. Coarse Location is declared because Google's 13.12.0 disclosure includes IP-derived coarse location (even though `coarseLocationCollectionEnabled` is off). Precise Location is not declared (app location never leaves the phone).
  - Performance Data and Other Diagnostic Data: not linked, not tracking; same three purposes
  - Crash Data: not linked, not tracking; purpose Analytics
  - required-reason API: UserDefaults CA92.1 only
  - the Google Mobile Ads SDK and UMP ship their own manifests inside the package
- **Policy:** `docs/privacy-policy.md` is the text to host at `https://miniantwuan.github.io/ghostlap-privacy/` (`AdConfig.privacyPolicyURL`). The contact is ahoudeshell+ghostlap@mail.grokbot.com (same as the live page).

## Checks

- `ci/check-ads.py` (Codemagic step and `AdsConfigTests`; `--release` as well) checks:
  - the real banner unit is reachable only through `AdUnitSelector`'s production path; DEBUG and non-production use Google's test unit; no `AppTransaction.refresh()`
  - no ATT, IDFA or tracking string
  - the SDK import appears only in two files
  - banners appear only on the allowed screens
  - the NPA, TFUA and location settings are present
  - IDs and SKAdNetwork lists agree
  - the StoreKit product, scheme reference and privacy manifest are correct
- Logic tests: `AdPlacementPolicyTests`, `RemoveAdsEntitlementTests`, `AdsGateTests` and `AdUnitSelectorTests` (environment x build matrix, cache, errors).

## App Store Connect (Anthony)

1. **Create the in-app purchase:** non-consumable, Product ID `com.ghostlane.mini.removeads`, price $0.99, with display name, description and a review screenshot. Submit it with the next app version.
2. **Agreements:** sign the Paid Applications agreement and add banking and tax info, otherwise StoreKit returns no products.
3. **App Privacy answers** (from Compliance, listing section 9 — use these, not the old "not linked / no location" answers):
   - Data used to track you: **No**. None of the types below is used for tracking.
   - **Device ID** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
   - **Advertising Data** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
   - **Product Interaction** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
   - **Coarse Location** — Linked: Yes — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics (declare this even though `coarseLocationCollectionEnabled` is false, because Google's disclosure includes IP-derived coarse location and the privacy policy admits IP-region inference)
   - **Performance Data** — Linked: No — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
   - **Crash Data** — Linked: No — Used for Tracking: No — Purposes: Analytics
   - **Other Diagnostic Data** — Linked: No — Used for Tracking: No — Purposes: Third-Party Advertising, Developer Advertising, Analytics
   - Do not declare Precise Location, Contact Info, Purchases, or account data.
4. **Privacy Policy URL:** `https://miniantwuan.github.io/ghostlap-privacy/`
5. **AdMob:** the app and banner unit exist, and their IDs are in the build (see above). Add `app-ads.txt` to the developer website listed in App Store Connect. Registering test devices is optional; TestFlight already gets test ads.
6. **US-only launch, so no UMP for now.** Ghost Lap launches in the United States only, so this build has no consent flow (Google's User Messaging Platform). AdMob requires a Google-certified consent message for users in the EEA, the UK and Switzerland, even for non-personalized ads. **Add the UMP consent flow before any EEA, UK or Swiss release.** Until then, keep the App Store availability to the US (and/or block those regions in AdMob).

## Why no banner showed (build 29) and the fix

`AdBannerSlot` keeps its slot 0 pt tall (and clipped) until an ad loads, so there is never an empty band. Until build 29
the `BannerView` inside it was laid out at that same 0 pt height, and a banner view with no height never gets an ad
from the Google SDK, not even the always-fill test unit, so the slot never opened (TestFlight, and the DEBUG simulator
screenshots too). Now the banner view always gets its adaptive ad size (`BannerContainer.height(for:)`), while the
slot still clips it to 0 pt and ignores touches until `bannerViewDidReceiveAd`. Nothing else changed: same units,
same placements, same Remove Ads gating.

## Consistent strip and scroll clearance (after 3d7b1a4)

The slot is locked to the anchored adaptive size (`currentOrientationAnchoredAdaptiveBanner`) at the screen's width,
on `Theme.background`. DEBUG and TestFlight now use Google's anchored-adaptive test unit
(`ca-app-pub-3940256099942544/2435281174`). The older fixed-size test unit served a rotation of 320x50 / 320x100
creatives: History and Routes could look like a full-width strip while Plan letterboxed the 320x100 creative with
black bars, even with the slot height locked. The BannerView's `backgroundColor` is `Theme.background` (re-applied
when an ad loads) so a narrower creative cannot show black. `.adBanner` stacks the slot in a `VStack` under the
screen so it takes real height above the tab bar; a `safeAreaInset` left Plan's "Dashed line = arrival..." caption
sitting under the banner. History, Routes and Plan (and the after-session summary) should all show the same
full-width ~50–60 pt strip. The App Store path still uses the real banner unit.
