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
        return rootTabIsActive
            && AdPlacementPolicy.showsBanner(on: screen,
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

/// UIKit `BannerView` in SwiftUI. Requests and is framed to the anchored adaptive size at `width`.
private struct BannerContainer: UIViewRepresentable {
    let unitID: String
    let width: CGFloat
    let onLoad: () -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoad: onLoad, onFail: onFail) }

    func makeUIView(context: Context) -> BannerView {
        AdsSDK.startIfNeeded()
        let banner = BannerView(adSize: Self.size(width))
        banner.adUnitID = unitID
        banner.delegate = context.coordinator
        Self.applyBackground(banner)
        context.coordinator.loadedWidth = Double(width)
        banner.load(AdsSDK.request())
        return banner
    }

    func updateUIView(_ banner: BannerView, context: Context) {
        context.coordinator.onLoad = onLoad
        context.coordinator.onFail = onFail
        if banner.rootViewController == nil {
            banner.rootViewController = banner.window?.rootViewController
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
