import Foundation

/// The one place for ad and store identifiers.
///
/// The AdMob app ID must equal `GADApplicationIdentifier` in GhostLane/Info.plist and project.yml
/// (`ci/check-ads.py` fails if the three disagree). Debug builds (Xcode, simulator) request Google's official TEST
/// banner, so device testing never shows live ads. Release builds (TestFlight and the App Store) use the real unit.
enum AdConfig {
    /// AdMob app ID (Ghost Lap).
    static let applicationID = "ca-app-pub-7377182278016021~5835415952"

    /// Google's official test banner unit; it serves "Test Ad" banners for any app ID.
    static let testBannerUnitID = "ca-app-pub-3940256099942544/2934735716"
    /// Ghost Lap's real banner unit.
    static let releaseBannerUnitID = "ca-app-pub-7377182278016021/2226188484"

    /// The banner unit this build requests.
    #if DEBUG
    static let bannerUnitID = testBannerUnitID
    #else
    static let bannerUnitID = releaseBannerUnitID
    #endif

    /// Google's test publisher (sample IDs).
    static let googleTestPublisher = "ca-app-pub-3940256099942544"
    static var usesTestIDs: Bool { bannerUnitID.hasPrefix(googleTestPublisher) }

    /// Non-personalized ads only (no ATT, no IDFA): sent as the `npa=1` extra on every request.
    static let nonPersonalizedExtras: [String: String] = ["npa": "1"]

    /// Hosted copy of docs/privacy-policy.md.
    static let privacyPolicyURL = URL(string: "https://miniantwuan.github.io/ghostlap-privacy/")!
}
