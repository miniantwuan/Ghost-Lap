import SwiftUI
import UIKit
import GoogleMobileAds

extension View {
    /// Anchored adaptive banner laid out in a `VStack` under this screen, so it takes real height above the tab
    /// bar (a `safeAreaInset` sat over Plan's scroll content and cut off the chart caption). The slot is 0 pt until
    /// an ad loads, so there is never a blank band, and it disappears during a session or after Remove Ads.
    func adBanner(_ screen: AdScreen, height: Binding<CGFloat>? = nil) -> some View {
        VStack(spacing: 0) {
            self
            AdBannerSlot(screen: screen, reportedHeight: height)
        }
    }
}

struct AdBannerSlot: View {
    let screen: AdScreen
    var reportedHeight: Binding<CGFloat>?
    @Environment(DriveCoordinator.self) private var coordinator
    @Environment(PurchaseStore.self) private var purchases
    @Environment(AdUnitStore.self) private var adUnits
    @Environment(\.rootTabIsActive) private var rootTabIsActive
    /// True once the SDK has delivered an ad into the locked adaptive slot. Failures and a hidden placement clear it.
    @State private var hasAd = false
    @State private var containerWidth: Double = 0

    private var allowed: Bool {
        // Hidden tab roots stay in the tree, so do not start or refresh a banner off-screen.
        #if DEBUG
        if UITestLaunch.hideAppStoreAds { return false }
        #endif
        // `AdsGate`: nothing until StoreKit has answered this launch and said Remove Ads is not owned (a cached
        // "not owned" is not enough; a cached or later "owned" closes it for the launch and tears the banner down).
        return rootTabIsActive
            && purchases.adsGate.mayShowBanner(on: screen,
                                               sessionActive: coordinator.active != nil,
                                               adsRemoved: purchases.adsRemoved)
    }

    /// Full-width anchored adaptive height, or 0 until an ad loads / if the placement is hidden. The slot never
    /// follows a creative's own size (a 320x100 test ad used to open a taller strip with black bars).
    private var slotHeight: CGFloat {
        guard allowed, hasAd,
              let width = AdPlacementPolicy.bannerWidth(containerWidth: containerWidth) else { return 0 }
        let h = BannerContainer.height(for: CGFloat(width))
        return CGFloat(AdPlacementPolicy.reservedHeight(loadedAdHeight: Double(h)))
    }

    var body: some View {
        ZStack {
            // No banner (and no SDK start) until the ad unit is chosen: never the real unit before production is confirmed.
            if allowed, let unitID = adUnits.bannerID,
               let width = AdPlacementPolicy.bannerWidth(containerWidth: containerWidth) {
                // The banner view always gets the anchored adaptive size, even while the slot is still 0 pt tall
                // (a 0-pt-tall request never fills). The slot below clips it until `bannerViewDidReceiveAd`.
                BannerContainer(unitID: unitID,
                                width: CGFloat(width),
                                gate: purchases.adsGate,
                                adsRemoved: purchases.adsRemoved,
                                sessionActive: coordinator.active != nil,
                                onLoad: { hasAd = true },
                                onFail: { hasAd = false })
                    .frame(width: CGFloat(width), height: BannerContainer.height(for: CGFloat(width)))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: slotHeight, alignment: .center)
        .clipped()
        .allowsHitTesting(slotHeight > 0)
        .background(slotHeight > 0 ? Theme.background : Color.clear)
        .overlay(alignment: .top) {
            if slotHeight > 0 {
                Rectangle().fill(Theme.cardStroke).frame(height: 1)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { containerWidth = Double(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, newWidth in containerWidth = Double(newWidth) }
            }
        )
        .onChange(of: allowed) { _, nowAllowed in
            if !nowAllowed { hasAd = false }
        }
        .onChange(of: slotHeight) { _, newHeight in
            if let reportedHeight { reportedHeight.wrappedValue = newHeight }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Advertisement")
        .accessibilityIdentifier(AccessibilityID.adBanner)
        .accessibilityHidden(slotHeight == 0)
    }
}

/// UIKit `BannerView` in SwiftUI, inside a plain host view. Requests and is framed to the anchored adaptive size at
/// `width`. The `BannerView` is built only after `AdsSDK.startIfNeeded(gate:...)` says the launch gate is open
/// (`AdsGate`), and it is torn down (delegate cleared, removed) if the gate closes while it is on screen, for
/// example a Restore that finds the purchase.
private struct BannerContainer: UIViewRepresentable {
    let unitID: String
    let width: CGFloat
    let gate: AdsGate
    let adsRemoved: Bool
    let sessionActive: Bool
    let onLoad: () -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoad: onLoad, onFail: onFail) }

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .clear
        attachBannerIfAllowed(to: host, context: context)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        context.coordinator.onLoad = onLoad
        context.coordinator.onFail = onFail
        guard gate.mayStartSDK(adsRemoved: adsRemoved, sessionActive: sessionActive) else {
            Self.tearDown(context.coordinator)
            return
        }
        guard let banner = context.coordinator.banner else {
            attachBannerIfAllowed(to: host, context: context)
            return
        }
        if banner.rootViewController == nil {
            banner.rootViewController = host.window?.rootViewController
        }
        Self.applyBackground(banner)
        let unitChanged = banner.adUnitID != unitID
        if unitChanged { banner.adUnitID = unitID }
        if unitChanged || AdPlacementPolicy.needsReload(loadedWidth: context.coordinator.loadedWidth, newWidth: Double(width)) {
            context.coordinator.loadedWidth = Double(width)
            banner.adSize = Self.size(width)
            banner.load(AdsSDK.request())
        }
    }

    static func dismantleUIView(_ host: UIView, coordinator: Coordinator) {
        tearDown(coordinator)
    }

    /// Starts the SDK and builds the banner only when the launch gate is open.
    private func attachBannerIfAllowed(to host: UIView, context: Context) {
        guard context.coordinator.banner == nil,
              AdsSDK.startIfNeeded(gate: gate, adsRemoved: adsRemoved, sessionActive: sessionActive) else { return }
        let banner = BannerView(adSize: Self.size(width))
        banner.adUnitID = unitID
        banner.delegate = context.coordinator
        banner.rootViewController = host.window?.rootViewController
        Self.applyBackground(banner)
        banner.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            banner.topAnchor.constraint(equalTo: host.topAnchor),
            banner.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        context.coordinator.banner = banner
        context.coordinator.loadedWidth = Double(width)
        banner.load(AdsSDK.request())
    }

    /// No further loads or callbacks from a banner whose gate closed.
    private static func tearDown(_ coordinator: Coordinator) {
        guard let banner = coordinator.banner else { return }
        banner.delegate = nil
        banner.removeFromSuperview()
        coordinator.banner = nil
        coordinator.loadedWidth = nil
        // `hasAd` is cleared by AdBannerSlot's onChange(of: allowed); no state write from inside a view update.
    }

    /// Standard anchored adaptive size (about 50–60 pt on an iPhone). SDK 13 deprecates this in favour of the
    /// large (up to 150 pt) size, which would not fit the 6.1" summary; the deprecation is a warning only.
    private static func size(_ width: CGFloat) -> AdSize {
        currentOrientationAnchoredAdaptiveBanner(width: width)
    }

    /// The anchored adaptive banner's height at `width` (about 50–60 pt on an iPhone), for the slot and the request.
    static func height(for width: CGFloat) -> CGFloat {
        size(width).size.height
    }

    /// Theme.background, never the SDK's default black, so a narrower creative cannot show black bars.
    static func applyBackground(_ banner: BannerView) {
        banner.isOpaque = false
        banner.backgroundColor = UIColor(Theme.background)
    }

    final class Coordinator: NSObject, BannerViewDelegate {
        var onLoad: () -> Void
        var onFail: () -> Void
        var loadedWidth: Double?
        /// The banner inside the host view, nil until the gate opens and after a teardown.
        var banner: BannerView?

        init(onLoad: @escaping () -> Void, onFail: @escaping () -> Void) {
            self.onLoad = onLoad
            self.onFail = onFail
        }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) {
            // Keep the request size even if the SDK reports a creative of a different size, and
            // re-apply the background: the SDK can reset it to black when the creative arrives.
            if let width = loadedWidth {
                bannerView.adSize = BannerContainer.size(CGFloat(width))
            }
            BannerContainer.applyBackground(bannerView)
            onLoad()
        }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            onFail()
        }
    }
}
