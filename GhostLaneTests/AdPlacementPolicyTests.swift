import XCTest
@testable import GhostLane

/// Banners only on History, Routes, Plan and the after-session summary; never on live screens or during a session.
final class AdPlacementPolicyTests: XCTestCase {
    func testBannerScreensAreExactlyHistoryRoutesPlanAndSummaries() {
        XCTAssertEqual(AdPlacementPolicy.bannerScreens,
                       [.history, .routes, .plan, .sessionSummary, .trackSummary])
        for screen in AdScreen.allCases {
            XCTAssertEqual(AdPlacementPolicy.showsBanner(on: screen, sessionActive: false, adsRemoved: false),
                           AdPlacementPolicy.bannerScreens.contains(screen), screen.rawValue)
        }
    }

    func testNeverOnLiveOrIdleDriveScreensMarkersOrEditors() {
        for screen: AdScreen in [.driveIdle, .liveDrive, .liveTrack, .liveOnFoot, .markers,
                                 .routeEditor, .trackEditor, .segmentDetail] {
            XCTAssertFalse(AdPlacementPolicy.showsBanner(on: screen, sessionActive: false, adsRemoved: false),
                           screen.rawValue)
            XCTAssertFalse(AdPlacementPolicy.showsBanner(on: screen, sessionActive: true, adsRemoved: false),
                           screen.rawValue)
        }
    }

    func testNoBannerAnywhereDuringASession() {
        for screen in AdScreen.allCases {
            XCTAssertFalse(AdPlacementPolicy.showsBanner(on: screen, sessionActive: true, adsRemoved: false),
                           screen.rawValue)
        }
    }

    func testRemoveAdsHidesEveryBanner() {
        for screen in AdScreen.allCases {
            XCTAssertFalse(AdPlacementPolicy.showsBanner(on: screen, sessionActive: false, adsRemoved: true),
                           screen.rawValue)
        }
    }

    func testLiveScreensForEveryModeNeverShowBanners() {
        for mode in ActivityMode.allCases {
            let live = AdPlacementPolicy.liveScreen(for: mode)
            XCTAssertFalse(AdPlacementPolicy.bannerScreens.contains(live), "\(mode)")
        }
        XCTAssertEqual(AdPlacementPolicy.liveScreen(for: .track), .liveTrack)
        XCTAssertEqual(AdPlacementPolicy.liveScreen(for: .walk), .liveOnFoot)
        XCTAssertEqual(AdPlacementPolicy.liveScreen(for: .run), .liveOnFoot)
        XCTAssertEqual(AdPlacementPolicy.liveScreen(for: .drive), .liveDrive)
    }

    func testSummaryScreenByMode() {
        XCTAssertEqual(AdPlacementPolicy.summaryScreen(for: .track), .trackSummary)
        XCTAssertEqual(AdPlacementPolicy.summaryScreen(for: .drive), .sessionSummary)
        XCTAssertEqual(AdPlacementPolicy.summaryScreen(for: .walk), .sessionSummary)
        XCTAssertEqual(AdPlacementPolicy.summaryScreen(for: .run), .sessionSummary)
    }

    func testSDKStartsOnlyWhenABannerCouldShow() {
        XCTAssertTrue(AdPlacementPolicy.shouldStartSDK(adsRemoved: false, sessionActive: false))
        XCTAssertFalse(AdPlacementPolicy.shouldStartSDK(adsRemoved: true, sessionActive: false))
        XCTAssertFalse(AdPlacementPolicy.shouldStartSDK(adsRemoved: false, sessionActive: true))
    }

    /// Rule 6.17: no blank band while no ad has loaded, and nothing taller than a standard anchored banner.
    func testReservedHeightCollapsesToZeroWithoutAnAd() {
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: nil), 0)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: 0), 0)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: -3), 0)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: .nan), 0)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: 150), 0)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: 50), 50)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: 61.4), 62)
        XCTAssertEqual(AdPlacementPolicy.reservedHeight(loadedAdHeight: 90), 90)
    }

    func testBannerWidthNeedsAtLeast320Points() {
        XCTAssertNil(AdPlacementPolicy.bannerWidth(containerWidth: 0))
        XCTAssertNil(AdPlacementPolicy.bannerWidth(containerWidth: 319.5))
        XCTAssertEqual(AdPlacementPolicy.bannerWidth(containerWidth: 393.7), 393)
        XCTAssertNil(AdPlacementPolicy.bannerWidth(containerWidth: .infinity))
    }

    func testReloadOnlyWhenWidthChanges() {
        XCTAssertTrue(AdPlacementPolicy.needsReload(loadedWidth: nil, newWidth: 393))
        XCTAssertFalse(AdPlacementPolicy.needsReload(loadedWidth: 393, newWidth: 393.4))
        XCTAssertTrue(AdPlacementPolicy.needsReload(loadedWidth: 393, newWidth: 375))
    }

    /// The 6.1" summary keeps its layout: the map gives up the banner's height, down to a floor.
    func testSummaryMapGivesUpTheBannerHeight() {
        XCTAssertEqual(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: 0), 160)
        XCTAssertEqual(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: 50), 110)
        XCTAssertEqual(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: 62), 100)
        XCTAssertEqual(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: 90), 100)
        XCTAssertEqual(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: .nan), 160)
        // Total summary height never grows by more than the banner minus what the map gave up.
        for h in stride(from: 0.0, through: AdPlacementPolicy.maxBannerHeight, by: 5) {
            let growth = h - (160 - AdPlacementPolicy.summaryMapMinHeight(bannerHeight: h))
            XCTAssertLessThanOrEqual(growth, 30, "banner \(h)")
        }
    }
}
