import Foundation
import Observation
import StoreKit

/// StoreKit 2 for the one non-consumable, Remove Ads (`RemoveAdsEntitlement.productID`).
///
/// The entitlement comes from `Transaction.currentEntitlements` (on launch, after purchase and after Restore)
/// and is kept current by a `Transaction.updates` listener (refunds, Ask to Buy approvals, other devices).
/// A cached copy in UserDefaults keeps ads hidden at launch until StoreKit answers. The rules themselves live
/// in `RemoveAdsEntitlement` (pure, tested).
@MainActor
@Observable
final class PurchaseStore {
    static let shared = PurchaseStore()

    /// True when Remove Ads is owned. Banners read this, so a purchase hides them at once.
    private(set) var adsRemoved: Bool
    private(set) var product: StoreKit.Product?
    private(set) var isBusy = false
    private(set) var message: String?

    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        adsRemoved = RemoveAdsEntitlement.resolve(cached: defaults.bool(forKey: RemoveAdsEntitlement.cacheKey),
                                                  checked: nil)
    }

    /// Call once at launch: starts the updates listener, then checks entitlements and loads the price.
    func start() async {
        guard !started else { return }
        started = true
        updatesTask = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                await self?.handle(update)
            }
        }
        await refreshEntitlements()
        await loadProduct()
    }

    func loadProduct() async {
        do {
            product = try await StoreKit.Product.products(for: [RemoveAdsEntitlement.productID]).first
        } catch {
            product = nil
        }
    }

    func refreshEntitlements() async {
        var records: [EntitlementRecord] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            records.append(Self.record(result))
        }
        setEntitled(RemoveAdsEntitlement.resolve(cached: adsRemoved,
                                                 checked: RemoveAdsEntitlement.isEntitled(records)))
    }

    func purchase() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        if product == nil { await loadProduct() }
        guard let product else {
            message = RemoveAdsEntitlement.message(for: .productUnavailable)
            return
        }
        let outcome: PurchaseOutcome
        do {
            switch try await product.purchase() {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    outcome = .success(verified: true)
                case .unverified:
                    outcome = .success(verified: false)
                }
            case .pending:
                outcome = .pending
            case .userCancelled:
                outcome = .cancelled
            @unknown default:
                outcome = .failed
            }
        } catch {
            outcome = .failed
        }
        setEntitled(RemoveAdsEntitlement.entitlement(after: outcome, current: adsRemoved))
        message = RemoveAdsEntitlement.message(for: outcome)
    }

    /// Restore Purchases (App Review requires it for non-consumables): syncs with the App Store, then re-reads.
    func restore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        var failed = false
        do {
            // Module-qualified: our SwiftData `AppStore` class (Services/AppStore.swift) shadows StoreKit's.
            try await StoreKit.AppStore.sync()
        } catch {
            failed = true
        }
        await refreshEntitlements()
        message = RemoveAdsEntitlement.restoreMessage(entitled: adsRemoved, failed: failed && !adsRemoved)
    }

    private func handle(_ result: StoreKit.VerificationResult<StoreKit.Transaction>) async {
        if case .verified(let transaction) = result {
            await transaction.finish()
        }
        setEntitled(RemoveAdsEntitlement.apply(update: Self.record(result), to: adsRemoved))
        // A refund or revocation elsewhere: re-read the full list so the state matches StoreKit exactly.
        await refreshEntitlements()
    }

    private func setEntitled(_ value: Bool) {
        if adsRemoved != value { adsRemoved = value }
        defaults.set(value, forKey: RemoveAdsEntitlement.cacheKey)
    }

    private static func record(_ result: StoreKit.VerificationResult<StoreKit.Transaction>) -> EntitlementRecord {
        switch result {
        case .verified(let t):
            return record(t, verified: true)
        case .unverified(let t, _):
            return record(t, verified: false)
        }
    }

    private static func record(_ t: StoreKit.Transaction, verified: Bool) -> EntitlementRecord {
        EntitlementRecord(productID: t.productID,
                          isVerified: verified,
                          revocationDate: t.revocationDate,
                          isUpgraded: t.isUpgraded,
                          expirationDate: t.expirationDate,
                          ownership: t.ownershipType == .familyShared ? .familyShared : .purchased)
    }
}
