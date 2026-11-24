import XCTest
@testable import GhostLane

/// Pre-submit security check: Remove Ads must stop ALL Google Mobile Ads SDK activity, including on a cold launch
/// before StoreKit answers. `AdsGate` decides when `AdsSDK.startIfNeeded` may start and a `BannerView` may exist.
final class AdsGateTests: XCTestCase {
    // MARK: Cold launch

    func testFreshInstallWaitsForStoreKitBeforeStarting() {
        // Reinstall / new device: no cache (false). A cached false is not permission.
        var gate = AdsGate(cachedOwned: false)
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
        XCTAssertFalse(gate.mayShowBanner(on: .history, sessionActive: false, adsRemoved: false))
        gate.recordEntitlementCheck(owned: false)
        XCTAssertTrue(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
        XCTAssertTrue(gate.mayShowBanner(on: .history, sessionActive: false, adsRemoved: false))
    }

    func testReinstallWithOwnedPurchaseNeverStarts() {
        // Cache missing, but the Apple Account owns Remove Ads: StoreKit answers "owned" before anything starts.
        var gate = AdsGate(cachedOwned: false)
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
        gate.recordEntitlementCheck(owned: true)
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: true, sessionActive: false))
        // Even if something reported "not owned" later this launch, the launch stays ad-free.
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
    }

    func testCachedOwnedNeverStartsThisLaunchEvenAfterARefund() {
        var gate = AdsGate(cachedOwned: true)
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: true, sessionActive: false))
        gate.recordEntitlementCheck(owned: false)   // refunded since the last launch
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
        XCTAssertFalse(gate.mayShowBanner(on: .history, sessionActive: false, adsRemoved: false))
        // Next launch: the cache is now false and the gate waits for StoreKit again.
        var next = AdsGate(cachedOwned: false)
        XCTAssertFalse(next.mayStartSDK(adsRemoved: false, sessionActive: false))
        next.recordEntitlementCheck(owned: false)
        XCTAssertTrue(next.mayStartSDK(adsRemoved: false, sessionActive: false))
    }

    func testNoAnswerMeansNoAdsThisLaunch() {
        // Timeout / hung stream / cancelled task: the conservative option is not starting.
        let gate = AdsGate(cachedOwned: false)
        XCTAssertEqual(gate.check, .pending)
        for screen in AdScreen.allCases {
            XCTAssertFalse(gate.mayShowBanner(on: screen, sessionActive: false, adsRemoved: false), "\(screen)")
        }
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
    }

    // MARK: Restore and mid-session purchase

    func testRestoreThatFindsThePurchaseClosesTheGate() {
        var gate = AdsGate(cachedOwned: false)
        gate.recordEntitlementCheck(owned: false)
        XCTAssertTrue(gate.mayShowBanner(on: .plan, sessionActive: false, adsRemoved: false))
        // Restore: AppStore.sync() then refreshEntitlements() finds it.
        gate.recordEntitlementCheck(owned: true)
        XCTAssertFalse(gate.mayShowBanner(on: .plan, sessionActive: false, adsRemoved: true))
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: true, sessionActive: false))
    }

    func testPurchaseMidSessionRemovesTheBannerAndStaysClosed() {
        var gate = AdsGate(cachedOwned: false)
        gate.recordEntitlementCheck(owned: false)
        XCTAssertTrue(gate.mayShowBanner(on: .sessionSummary, sessionActive: false, adsRemoved: false))
        gate.recordOwned()   // verified purchase
        XCTAssertFalse(gate.mayShowBanner(on: .sessionSummary, sessionActive: false, adsRemoved: true))
        // A revoke later in the same launch does not reopen it.
        gate.recordEntitlementCheck(owned: false)
        XCTAssertFalse(gate.mayShowBanner(on: .sessionSummary, sessionActive: false, adsRemoved: false))
    }

    func testRestoreThatFindsNothingKeepsAdsForAFreeUser() {
        var gate = AdsGate(cachedOwned: false)
        gate.recordEntitlementCheck(owned: false)
        gate.recordEntitlementCheck(owned: false)   // Restore found nothing
        XCTAssertTrue(gate.mayStartSDK(adsRemoved: false, sessionActive: false))
    }

    // MARK: Placement rules still apply

    func testOpenGateStillFollowsPlacementAndSessionRules() {
        var gate = AdsGate(cachedOwned: false)
        gate.recordEntitlementCheck(owned: false)
        XCTAssertFalse(gate.mayStartSDK(adsRemoved: false, sessionActive: true))
        for screen in AdScreen.allCases {
            XCTAssertEqual(gate.mayShowBanner(on: screen, sessionActive: false, adsRemoved: false),
                           AdPlacementPolicy.bannerScreens.contains(screen), "\(screen)")
            XCTAssertFalse(gate.mayShowBanner(on: screen, sessionActive: true, adsRemoved: false), "\(screen)")
        }
    }

    func testAdsRemovedAloneClosesTheGate() {
        var gate = AdsGate(cachedOwned: false)
        gate.recordEntitlementCheck(owned: false)
        XCTAssertFalse(gate.allowsAds(adsRemoved: true))
    }
}
