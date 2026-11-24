import Foundation

/// Launch gate for the Google Mobile Ads SDK (Security pre-submit check, "Remove Ads stops all SDK activity").
///
/// The SDK is started, and a `BannerView` is built, only after StoreKit has answered
/// `Transaction.currentEntitlements` for THIS launch (`PurchaseStore.refreshEntitlements()` finished) and said
/// Remove Ads is not owned. Rules:
/// - A cached "owned" from the last launch closes the gate for the whole launch, even if StoreKit later says
///   not owned (a refund): no `start()` this launch; the next launch (cache now false) waits for StoreKit again.
/// - A cached "not owned" is NOT permission: the gate stays closed until the fresh answer arrives. That covers a
///   reinstall or a new device, where the cache is missing (false) but the Apple Account owns the purchase.
/// - Once ownership is seen at any point this launch (purchase, Restore, a `Transaction.updates` grant or a
///   refresh), the gate closes for the rest of the launch, and any banner is torn down. A later revoke does not
///   reopen it until the next launch.
/// - Failure / timeout policy (conservative): nothing but a finished "not owned" answer opens the gate, and there
///   is no timeout that opens it. If StoreKit never answers this launch (a hung or slow entitlement stream, the
///   task cancelled), the gate simply stays closed and no SDK start or banner happens this launch. A failed
///   `StoreKit.AppStore.sync()` in Restore still re-reads the local entitlements, which counts as the answer.
struct AdsGate: Equatable {
    enum Check: Equatable {
        /// StoreKit has not answered yet this launch.
        case pending
        /// `refreshEntitlements()` finished this launch with this answer.
        case finished(owned: Bool)
    }

    /// The UserDefaults cache read at launch said Remove Ads is owned.
    let cachedOwnedAtLaunch: Bool
    private(set) var check: Check = .pending
    /// Ownership was seen at some point this launch (sticky until relaunch).
    private(set) var ownedSeenThisLaunch: Bool

    init(cachedOwned: Bool) {
        cachedOwnedAtLaunch = cachedOwned
        ownedSeenThisLaunch = cachedOwned
    }

    /// `refreshEntitlements()` finished for this launch (also after Restore and after a transaction update).
    mutating func recordEntitlementCheck(owned: Bool) {
        check = .finished(owned: owned)
        if owned { ownedSeenThisLaunch = true }
    }

    /// A verified purchase or granting update arrived (mid-session purchase): close at once.
    mutating func recordOwned() {
        ownedSeenThisLaunch = true
    }

    /// True only when a fresh StoreKit answer this launch said "not owned", nothing this launch said "owned", and
    /// the current entitlement is still "not owned".
    func allowsAds(adsRemoved: Bool) -> Bool {
        guard !adsRemoved, !cachedOwnedAtLaunch, !ownedSeenThisLaunch else { return false }
        return check == .finished(owned: false)
    }

    /// Whether `AdsSDK.startIfNeeded()` may call `MobileAds.shared.start()` right now.
    func mayStartSDK(adsRemoved: Bool, sessionActive: Bool) -> Bool {
        allowsAds(adsRemoved: adsRemoved)
            && AdPlacementPolicy.shouldStartSDK(adsRemoved: adsRemoved, sessionActive: sessionActive)
    }

    /// Whether a `BannerView` may be built (or kept) for `screen` right now.
    func mayShowBanner(on screen: AdScreen, sessionActive: Bool, adsRemoved: Bool) -> Bool {
        allowsAds(adsRemoved: adsRemoved)
            && AdPlacementPolicy.showsBanner(on: screen, sessionActive: sessionActive, adsRemoved: adsRemoved)
    }
}
