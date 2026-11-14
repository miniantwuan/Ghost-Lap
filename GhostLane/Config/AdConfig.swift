import Foundation

/// The one place for ad and store identifiers.
///
/// The AdMob app ID must equal `GADApplicationIdentifier` in GhostLane/Info.plist and project.yml
/// (`ci/check-ads.py` fails if the three disagree). The banner ad unit is chosen at runtime by
/// `AdUnitSelector` (Logic/AdUnitSelector.swift, via Services/AdUnitStore.swift): Ghost Lap's real banner only
/// for a confirmed production App Store install in a release build; Google's test banner everywhere else,
/// including DEBUG and TestFlight.
enum AdConfig {
    /// AdMob app ID (Ghost Lap).
    static let applicationID = "ca-app-pub-7377182278016021~5835415952"

    /// Non-personalized ads only (no ATT, no IDFA): sent as the `npa=1` extra on every request.
    static let nonPersonalizedExtras: [String: String] = ["npa": "1"]

    /// Hosted copy of docs/privacy-policy.md.
    static let privacyPolicyURL = URL(string: "https://miniantwuan.github.io/ghostlap-privacy/")!
}
