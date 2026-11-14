import XCTest
@testable import GhostLane

/// StoreKit 2 entitlement rules for Remove Ads (com.ghostlane.mini.removeads), without StoreKit.
final class RemoveAdsEntitlementTests: XCTestCase {
    private let id = RemoveAdsEntitlement.productID
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ productID: String? = nil, verified: Bool = true, revoked: Bool = false,
                        upgraded: Bool = false, expires: Date? = nil,
                        ownership: EntitlementRecord.Ownership = .purchased) -> EntitlementRecord {
        EntitlementRecord(productID: productID ?? id, isVerified: verified,
                          revocationDate: revoked ? now.addingTimeInterval(-60) : nil,
                          isUpgraded: upgraded, expirationDate: expires, ownership: ownership)
    }

    func testProductIDMatchesTheSpec() {
        XCTAssertEqual(RemoveAdsEntitlement.productID, "com.ghostlane.mini.removeads")
    }

    func testVerifiedPurchaseEntitles() {
        XCTAssertTrue(RemoveAdsEntitlement.isEntitled([record()], now: now))
    }

    func testFamilySharedEntitles() {
        XCTAssertTrue(RemoveAdsEntitlement.isEntitled([record(ownership: .familyShared)], now: now))
    }

    func testNoTransactionsMeansAds() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([], now: now))
    }

    func testUnverifiedNeverEntitles() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record(verified: false)], now: now))
    }

    func testRefundedOrRevokedDoesNotEntitle() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record(revoked: true)], now: now))
    }

    func testUpgradedTransactionDoesNotEntitle() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record(upgraded: true)], now: now))
    }

    func testExpiredDoesNotEntitleButFutureExpiryDoes() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record(expires: now.addingTimeInterval(-1))], now: now))
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record(expires: now)], now: now))
        XCTAssertTrue(RemoveAdsEntitlement.isEntitled([record(expires: now.addingTimeInterval(3600))], now: now))
    }

    func testOtherProductsDoNotEntitle() {
        XCTAssertFalse(RemoveAdsEntitlement.isEntitled([record("com.ghostlane.mini.tip")], now: now))
    }

    func testOneGoodRecordAmongBadOnesEntitles() {
        let records = [record(revoked: true), record(verified: false), record("other"), record()]
        XCTAssertTrue(RemoveAdsEntitlement.isEntitled(records, now: now))
    }

    func testCacheIsUsedOnlyUntilStoreKitAnswers() {
        XCTAssertTrue(RemoveAdsEntitlement.resolve(cached: true, checked: nil))
        XCTAssertFalse(RemoveAdsEntitlement.resolve(cached: false, checked: nil))
        // A refund seen at launch overrides the cached "owned".
        XCTAssertFalse(RemoveAdsEntitlement.resolve(cached: true, checked: false))
        XCTAssertTrue(RemoveAdsEntitlement.resolve(cached: false, checked: true))
    }

    func testUpdatesListener() {
        XCTAssertTrue(RemoveAdsEntitlement.apply(update: record(), to: false, now: now))          // Ask to Buy approved
        XCTAssertFalse(RemoveAdsEntitlement.apply(update: record(revoked: true), to: true, now: now)) // refund
        XCTAssertFalse(RemoveAdsEntitlement.apply(update: record(upgraded: true), to: true, now: now))
        XCTAssertTrue(RemoveAdsEntitlement.apply(update: record(verified: false), to: true, now: now))   // ignored
        XCTAssertFalse(RemoveAdsEntitlement.apply(update: record(verified: false), to: false, now: now)) // ignored
        XCTAssertTrue(RemoveAdsEntitlement.apply(update: record("other", revoked: true), to: true, now: now))
    }

    /// Ads hide the moment a verified purchase returns; nothing else flips the switch.
    func testPurchaseOutcomes() {
        XCTAssertTrue(RemoveAdsEntitlement.entitlement(after: .success(verified: true), current: false))
        XCTAssertFalse(RemoveAdsEntitlement.entitlement(after: .success(verified: false), current: false))
        XCTAssertFalse(RemoveAdsEntitlement.entitlement(after: .pending, current: false))
        XCTAssertFalse(RemoveAdsEntitlement.entitlement(after: .cancelled, current: false))
        XCTAssertFalse(RemoveAdsEntitlement.entitlement(after: .failed, current: false))
        XCTAssertFalse(RemoveAdsEntitlement.entitlement(after: .productUnavailable, current: false))
        XCTAssertTrue(RemoveAdsEntitlement.entitlement(after: .failed, current: true))
    }

    func testRemovedAdsHideEveryBannerEndToEnd() {
        let owned = RemoveAdsEntitlement.isEntitled([record()], now: now)
        for screen in AdScreen.allCases {
            XCTAssertFalse(AdPlacementPolicy.showsBanner(on: screen, sessionActive: false, adsRemoved: owned))
        }
    }

    func testMessagesUseGhostLapAndCancelSaysNothing() {
        XCTAssertNil(RemoveAdsEntitlement.message(for: .cancelled))
        XCTAssertTrue(RemoveAdsEntitlement.message(for: .success(verified: true))?.contains("Ghost Lap") == true)
        for outcome: PurchaseOutcome in [.success(verified: true), .success(verified: false), .pending, .failed, .productUnavailable] {
            let text = RemoveAdsEntitlement.message(for: outcome) ?? ""
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("Ghost Lane"))
        }
        XCTAssertTrue(RemoveAdsEntitlement.restoreMessage(entitled: true, failed: false).contains("restored"))
        XCTAssertTrue(RemoveAdsEntitlement.restoreMessage(entitled: false, failed: false).contains("No Remove Ads"))
        XCTAssertTrue(RemoveAdsEntitlement.restoreMessage(entitled: false, failed: true).contains("App Store"))
    }

    func testCacheKeyIsInternal() {
        XCTAssertTrue(RemoveAdsEntitlement.cacheKey.hasPrefix("ghostlane."))
    }
}
