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
- **IDs** (`Config/AdConfig.swift`):
  - AdMob app ID `ca-app-pub-7377182278016021~5835415952`, the same in `AdConfig.applicationID`, `Info.plist` and `project.yml` (`GADApplicationIdentifier`).
  - Banner unit: `#if DEBUG` uses Google's test banner `ca-app-pub-3940256099942544/2934735716`, so Xcode and simulator runs only ever show "Test Ad". Otherwise (Release: TestFlight and the App Store) it uses the real unit `ca-app-pub-7377182278016021/2226188484`.
  - `python3 ci/check-ads.py --release` checks all of this and passes.
- **⚠️ TestFlight shows LIVE ads.** TestFlight builds are Release builds, so they request the real banner unit.
  - Testers must **never tap** an ad in a TestFlight build. Clicks on your own ads count as invalid traffic, and AdMob can limit or suspend the account.
  - Register every test iPhone as a **test device** in AdMob (AdMob > Settings > Test devices, using the device's advertising ID). Registered devices get test ads even with the real unit ID.
  - Until a device is registered, just look at the banners and don't touch them.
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
- **UI:** the Remove Ads row, Restore Purchases (`AppStore.sync()`) and the Privacy Policy link are in the last section of the Routes tab ("Ghost Lap"). Buying and restoring are disabled while a session is being timed.
- **Local testing:** `StoreKit/RemoveAds.storekit` is referenced by the shared scheme's Run action (and `storeKitConfiguration` in project.yml). It isn't bundled.

## Privacy

- **`GhostLane/PrivacyInfo.xcprivacy`:**
  - no tracking and no tracking domains
  - collected types are the ad SDK's: device ID, advertising data, product interaction, crash, performance and other diagnostic data; all not linked and not tracking
  - no location type is declared
  - required-reason API: UserDefaults CA92.1 only
  - the Google Mobile Ads SDK and UMP ship their own manifests inside the package
- **Policy:** `docs/privacy-policy.md` is the text to host at `https://miniantwuan.github.io/ghostlap-privacy/` (`AdConfig.privacyPolicyURL`). The contact is ahoudeshell+ghostlap@mail.grokbot.com (same as the live page).

## Checks

- `ci/check-ads.py` (Codemagic step and `AdsConfigTests`) checks:
  - no ATT, IDFA or tracking string
  - the SDK import appears only in two files
  - banners appear only on the allowed screens
  - the NPA, TFUA and location settings are present
  - IDs and SKAdNetwork lists agree
  - the StoreKit product, scheme reference and privacy manifest are correct
- Logic tests: `AdPlacementPolicyTests` and `RemoveAdsEntitlementTests`.

## App Store Connect (Anthony)

1. **Create the in-app purchase:** non-consumable, Product ID `com.ghostlane.mini.removeads`, price $0.99, with display name, description and a review screenshot. Submit it with the next app version.
2. **Agreements:** sign the Paid Applications agreement and add banking and tax info, otherwise StoreKit returns no products.
3. **App Privacy answers:**
   - Data used to track you: **No**.
   - Data not linked to you: Identifiers > Device ID; Usage Data > Product Interaction and Advertising Data; Diagnostics > Crash Data, Performance Data, Other Diagnostic Data. Purposes: Third-Party Advertising, Analytics.
   - Location: **not collected**, because it never leaves the device and the SDK's location collection is off.
4. **Privacy Policy URL:** `https://miniantwuan.github.io/ghostlap-privacy/`
5. **AdMob:** the app and banner unit exist, and their IDs are in the build (see above). Add `app-ads.txt` to the developer website listed in App Store Connect, and register test devices.
6. **US-only launch, so no UMP for now.** Ghost Lap launches in the United States only, so this build has no consent flow (Google's User Messaging Platform). AdMob requires a Google-certified consent message for users in the EEA, the UK and Switzerland, even for non-personalized ads. **Add the UMP consent flow before any EEA, UK or Swiss release.** Until then, keep the App Store availability to the US (and/or block those regions in AdMob).
