import Foundation

/// Every screen the app can show, as far as ads are concerned.
///
/// Banners go ONLY on History, Routes, Plan and the after-session summary (drive, walk/run or track).
/// Never on the live Drive / Track / walk-run screens, the idle Drive tab, Markers, or any editor, and never
/// while a session is being timed (whatever tab is open). See docs/ads.md.
enum AdScreen: String, CaseIterable {
    case history
    case routes
    case plan
    /// After-session summary of a drive, walk or run (`DriveDetailView`, also opened from History).
    case sessionSummary
    /// After-session summary of a track session (`DriveDetailView` in lap mode).
    case trackSummary

    case driveIdle
    case liveDrive
    case liveTrack
    case liveOnFoot
    case markers
    case routeEditor
    case trackEditor
    case segmentDetail
}

enum AdPlacementPolicy {
    /// The only screens that may ever carry a banner.
    static let bannerScreens: Set<AdScreen> = [.history, .routes, .plan, .sessionSummary, .trackSummary]

    /// Anchored adaptive banners are about 50–90 pt on a phone. Anything taller is not shown, so a 6.1" summary
    /// always fits (rule 6.17).
    static let maxBannerHeight: Double = 90
    /// Narrowest width Google's anchored adaptive banner supports.
    static let minBannerWidth: Double = 320

    /// The summary map flexes. Without a banner it keeps at least `summaryMapMinHeight`; with one it may shrink
    /// by the banner's height down to `summaryMapFloor`, so the stats and lap table never clip.
    static let summaryMapMinHeight: Double = 160
    static let summaryMapFloor: Double = 100

    /// Whether `screen` may show a banner right now.
    /// - Parameters:
    ///   - sessionActive: a drive, walk, run or track session is being timed (`DriveCoordinator.active != nil`).
    ///   - adsRemoved: the Remove Ads purchase is owned (see `RemoveAdsEntitlement`).
    static func showsBanner(on screen: AdScreen, sessionActive: Bool, adsRemoved: Bool) -> Bool {
        guard !adsRemoved, !sessionActive else { return false }
        return bannerScreens.contains(screen)
    }

    /// The summary screen for a finished session of `mode`.
    static func summaryScreen(for mode: ActivityMode) -> AdScreen {
        mode.isTrack ? .trackSummary : .sessionSummary
    }

    /// The live screen for an active session of `mode` (never carries a banner).
    static func liveScreen(for mode: ActivityMode) -> AdScreen {
        if mode.isTrack { return .liveTrack }
        return mode.isOnFoot ? .liveOnFoot : .liveDrive
    }

    /// The Google Mobile Ads SDK is started only when a banner could show: never for a Remove Ads owner, and
    /// never during a session (so the SDK does no work while timing).
    static func shouldStartSDK(adsRemoved: Bool, sessionActive: Bool) -> Bool {
        !adsRemoved && !sessionActive
    }

    /// Height to reserve for the banner slot. Zero until an ad has actually loaded (and after a failure), so an
    /// empty slot never leaves a blank band; zero if the ad would be taller than `maxBannerHeight`.
    static func reservedHeight(loadedAdHeight: Double?) -> Double {
        guard let h = loadedAdHeight, h.isFinite, h > 0, h <= maxBannerHeight else { return 0 }
        return h.rounded(.up)
    }

    /// Width to request the banner at, or nil if the container is too narrow for one.
    static func bannerWidth(containerWidth: Double) -> Double? {
        guard containerWidth.isFinite, containerWidth >= minBannerWidth else { return nil }
        return containerWidth.rounded(.down)
    }

    /// A new ad is requested only when the width really changed (rotation is off; this covers split sizes).
    static func needsReload(loadedWidth: Double?, newWidth: Double) -> Bool {
        guard let loadedWidth else { return true }
        return abs(loadedWidth - newWidth) >= 1
    }

    /// Minimum height of the summary map with a banner of `bannerHeight` below the summary.
    static func summaryMapMinHeight(bannerHeight: Double) -> Double {
        let h = max(0, bannerHeight.isFinite ? bannerHeight : 0)
        return max(summaryMapFloor, summaryMapMinHeight - h)
    }
}
