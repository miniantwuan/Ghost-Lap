import Foundation

/// The one place for ad and store identifiers.
///
/// TODO(release): these are Google's official TEST IDs. Before the App Store release, swap in the real AdMob
/// IDs: `bannerUnitID` below (one line), and `GADApplicationIdentifier` in GhostLane/Info.plist + project.yml
/// (must equal `applicationID`). `ci/check-ads.py` fails if the three disagree.
enum AdConfig {
    /// AdMob app ID. TODO(release): real app ID (also Info.plist / project.yml GADApplicationIdentifier).
    static let applicationID = "ca-app-pub-3940256099942544~1458002511"
    /// AdMob banner ad unit. TODO(release): real banner unit ID.
    static let bannerUnitID = "ca-app-pub-3940256099942544/2934735716"

    /// Google's test publisher; `ci/check-ads.py --release` refuses to pass while it is still in use.
    static let googleTestPublisher = "ca-app-pub-3940256099942544"
    static var usesTestIDs: Bool { bannerUnitID.hasPrefix(googleTestPublisher) }

    /// Non-personalized ads only (no ATT, no IDFA): sent as the `npa=1` extra on every request.
    static let nonPersonalizedExtras: [String: String] = ["npa": "1"]

    /// Hosted copy of docs/privacy-policy.md.
    static let privacyPolicyURL = URL(string: "https://miniantwuan.github.io/ghostlap-privacy/")!
}
