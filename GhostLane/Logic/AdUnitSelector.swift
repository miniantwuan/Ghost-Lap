import Foundation

/// Where this copy of the app came from, as StoreKit 2's `AppTransaction` reports it.
/// `.unknown` is an environment StoreKit added later; `.error` means the check threw or failed verification.
enum AdEnvironment: String, CaseIterable {
    case production
    case sandbox
    case xcode
    case unknown
    case error
}

/// Picks the banner ad unit. Ghost Lap's real banner is requested ONLY by a non-DEBUG build that StoreKit has
/// confirmed is a production App Store install. DEBUG, TestFlight (sandbox), Xcode/StoreKit testing, unknown
/// environments and any error get Google's test banner, so testers never see or tap live ads (AdMob invalid
/// traffic). Pure and tested; the StoreKit call lives in Services/AdUnitStore.swift.
enum AdUnitSelector {
    /// Google's official anchored-adaptive banner test unit
    /// (https://developers.google.com/admob/ios/test-ads). The older fixed-size banner
    /// test unit serves 320x50 / 320x100 creatives that letterbox with black bars inside
    /// an adaptive slot (Plan on 8c851ce). This unit is sized for adaptive requests.
    static let testBannerID = "ca-app-pub-3940256099942544/2435281174"
    /// Ghost Lap's real banner unit (same AdMob publisher as `AdConfig.applicationID`).
    static let productionBannerID = "ca-app-pub-7377182278016021/2226188484"

    /// UserDefaults key holding the last resolved `AdEnvironment.rawValue`.
    static let cacheKey = "ghostlane.adEnvironment"

    /// True in DEBUG builds (Xcode runs, simulator, Codemagic simulator tests).
    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// The one decision: real ads only for a confirmed production install in a release build.
    static func bannerID(for environment: AdEnvironment, isDebug: Bool) -> String {
        guard !isDebug, environment == .production else { return testBannerID }
        return productionBannerID
    }

    /// The banner to use at launch, before StoreKit answers. With a cached environment it is used at once (so the
    /// banner is not delayed); with no cache yet the answer is nil: the slot stays at 0 pt and the SDK does not
    /// start until `bannerID(for:isDebug:)` has a fresh result. DEBUG never waits (always the test banner).
    static func launchBannerID(cached: AdEnvironment?, isDebug: Bool) -> String? {
        if isDebug { return testBannerID }
        guard let cached else { return nil }
        return bannerID(for: cached, isDebug: isDebug)
    }

    /// Reads the cached environment; a missing or unrecognized value counts as no cache.
    static func cachedEnvironment(_ defaults: UserDefaults) -> AdEnvironment? {
        defaults.string(forKey: cacheKey).flatMap(AdEnvironment.init(rawValue:))
    }

    /// Stores the environment resolved on this launch (every launch re-resolves and overwrites it, so a
    /// TestFlight-to-App-Store move flips to real ads on the next launch, and back again).
    static func storeEnvironment(_ environment: AdEnvironment, in defaults: UserDefaults) {
        defaults.set(environment.rawValue, forKey: cacheKey)
    }
}
