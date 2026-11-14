import Foundation

/// One StoreKit 2 transaction from `Transaction.currentEntitlements` / `Transaction.updates`, reduced to the
/// fields the Remove Ads decision needs. Plain values so the rules are testable without StoreKit.
struct EntitlementRecord: Equatable {
    enum Ownership: Equatable { case purchased, familyShared }

    var productID: String
    /// StoreKit's JWS check passed (`VerificationResult.verified`). Unverified transactions never count.
    var isVerified: Bool
    /// Set when Apple refunded or revoked the purchase.
    var revocationDate: Date? = nil
    /// True when the customer moved to a higher product; the old transaction no longer entitles.
    var isUpgraded: Bool = false
    /// Non-consumables have none; kept so a future subscription cannot entitle after it lapses.
    var expirationDate: Date? = nil
    var ownership: Ownership = .purchased
}

/// What the Remove Ads row shows after a purchase attempt.
enum PurchaseOutcome: Equatable {
    case success(verified: Bool)
    case pending
    case cancelled
    case failed
    case productUnavailable
}

enum RemoveAdsEntitlement {
    /// Non-consumable, $0.99 (Tier 1). Must match App Store Connect and StoreKit/RemoveAds.storekit.
    static let productID = "com.ghostlane.mini.removeads"

    /// UserDefaults key caching the last known answer, so ads stay hidden at launch before StoreKit answers.
    static let cacheKey = "ghostlane.removeAdsEntitled"

    /// Whether a single transaction grants Remove Ads at `now`.
    static func grants(_ record: EntitlementRecord, productID: String = productID, now: Date = Date()) -> Bool {
        guard record.isVerified, record.productID == productID else { return false }
        if record.revocationDate != nil { return false }   // refunded / revoked
        if record.isUpgraded { return false }
        if let expiry = record.expirationDate, expiry <= now { return false }
        return true                                        // purchased or family shared
    }

    /// Whether any current entitlement grants Remove Ads.
    static func isEntitled(_ records: [EntitlementRecord], productID: String = productID, now: Date = Date()) -> Bool {
        records.contains { grants($0, productID: productID, now: now) }
    }

    /// The answer to use: StoreKit's when it has answered (even "not entitled", e.g. after a refund),
    /// otherwise the cached one from the last launch.
    static func resolve(cached: Bool, checked: Bool?) -> Bool {
        checked ?? cached
    }

    /// Applies one `Transaction.updates` record to the current state. A verified grant hides ads at once; a
    /// revocation of this product shows them again; anything else leaves the state for a full refresh.
    static func apply(update: EntitlementRecord, to current: Bool, productID: String = productID, now: Date = Date()) -> Bool {
        guard update.isVerified, update.productID == productID else { return current }
        if grants(update, productID: productID, now: now) { return true }
        if update.revocationDate != nil || update.isUpgraded { return false }
        return current
    }

    /// Ads are hidden immediately after a verified purchase; nothing else changes the entitlement here.
    static func entitlement(after outcome: PurchaseOutcome, current: Bool) -> Bool {
        if case .success(verified: true) = outcome { return true }
        return current
    }

    /// Short line for the Remove Ads row, or nil when nothing needs saying.
    static func message(for outcome: PurchaseOutcome) -> String? {
        switch outcome {
        case .success(verified: true): return "Ads removed. Thanks for supporting Ghost Lap."
        case .success(verified: false): return "The App Store could not confirm this purchase. Try Restore Purchases."
        case .pending: return "Purchase pending approval. Ads go away as soon as it is approved."
        case .cancelled: return nil
        case .failed: return "The purchase did not go through. You were not charged."
        case .productUnavailable: return "Remove Ads is not available right now. Try again later."
        }
    }

    static func restoreMessage(entitled: Bool, failed: Bool) -> String {
        if failed { return "Could not reach the App Store. Try again later." }
        return entitled ? "Purchase restored. Ads are off." : "No Remove Ads purchase was found for this Apple Account."
    }
}
