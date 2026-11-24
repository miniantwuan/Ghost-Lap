import Foundation
import GoogleMobileAds

/// Google Mobile Ads SDK setup (targets SDK 13.x Swift names: `MobileAds`, `Request`, `Extras`, `BannerView`).
///
/// Non-personalized ads only: no App Tracking Transparency prompt, no IDFA (the app never asks, so iOS returns
/// zeros), no NSUserTrackingUsageDescription. Every request carries `npa=1`, the request configuration turns
/// personalization off (publisher privacy treatment) and marks requests as not under the age of consent, and
/// the SDK's own coarse-location collection (on by default from 13.12.0) is turned off, so the app's location
/// stays on the phone, and the publisher first-party ID (on by default since 10.14) is turned off before
/// `start()`. Started lazily, only when a banner may show and the launch gate is open (`AdsGate.mayStartSDK`); with
/// `GADDelayInitialization` in Info.plist the SDK does no early work before that `start()`.
@MainActor
enum AdsSDK {
    private static var started = false

    /// Starts the SDK once, and only while the launch gate is open (`AdsGate.mayStartSDK`: StoreKit answered this
    /// launch that Remove Ads is not owned, no session is running). Returns whether a banner may be built now.
    @discardableResult
    static func startIfNeeded(gate: AdsGate, adsRemoved: Bool, sessionActive: Bool) -> Bool {
        guard gate.mayStartSDK(adsRemoved: adsRemoved, sessionActive: sessionActive) else { return false }
        guard !started else { return true }
        started = true
        let configuration = MobileAds.shared.requestConfiguration
        configuration.tagForUnderAgeOfConsent = false
        configuration.publisherPrivacyPersonalizationState = .disabled
        configuration.coarseLocationCollectionEnabled = false
        // SDK 13.x (pinned at major 13.12.0). The publisher first-party ID is on by
        // default since 10.14; Compliance requires it off, and it must be set before start().
        // https://developers.google.com/admob/ios/privacy/strategies
        configuration.setPublisherFirstPartyIDEnabled(false)
        MobileAds.shared.start(completionHandler: nil)
        return true
    }

    /// A banner request with the non-personalized extra.
    static func request() -> Request {
        let request = Request()
        let extras = Extras()
        extras.additionalParameters = AdConfig.nonPersonalizedExtras
        request.register(extras)
        return request
    }
}
