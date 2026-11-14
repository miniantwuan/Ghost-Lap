import Foundation
import Observation
import StoreKit

/// Chooses the banner ad unit at runtime from StoreKit 2's `AppTransaction` (iOS 16+), via the pure
/// `AdUnitSelector`. Uses only `AppTransaction.shared` (never `AppTransaction.refresh()`, which can ask the user
/// to sign in). A verified production transaction in a release build means real ads; unverified results, thrown
/// errors, TestFlight (sandbox), Xcode and unknown environments all mean Google's test banner.
///
/// `bannerID` starts from the cached environment of the last launch, is nil (no banner, SDK not started) when
/// there is no cache yet, and is re-resolved on every launch.
@MainActor
@Observable
final class AdUnitStore {
    static let shared = AdUnitStore()

    /// The banner ad unit to request, or nil until it has been chosen.
    private(set) var bannerID: String?
    private(set) var environment: AdEnvironment?

    @ObservationIgnored private var resolved = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let cached = AdUnitSelector.cachedEnvironment(defaults)
        environment = cached
        bannerID = AdUnitSelector.launchBannerID(cached: cached, isDebug: AdUnitSelector.isDebugBuild)
    }

    /// Call once at launch.
    func resolve() async {
        guard !resolved else { return }
        resolved = true
        let current = await Self.currentEnvironment()
        AdUnitSelector.storeEnvironment(current, in: defaults)
        environment = current
        let id = AdUnitSelector.bannerID(for: current, isDebug: AdUnitSelector.isDebugBuild)
        if bannerID != id { bannerID = id }
    }

    private static func currentEnvironment() async -> AdEnvironment {
        do {
            switch try await StoreKit.AppTransaction.shared {
            case .verified(let transaction):
                // Module-qualified: our SwiftData `AppStore` class (Services/AppStore.swift) shadows StoreKit's.
                let env: StoreKit.AppStore.Environment = transaction.environment
                if env == StoreKit.AppStore.Environment.production { return .production }
                if env == StoreKit.AppStore.Environment.sandbox { return .sandbox }
                if env == StoreKit.AppStore.Environment.xcode { return .xcode }
                return .unknown
            case .unverified:
                return .error
            }
        } catch {
            return .error
        }
    }
}
