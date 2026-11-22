import SwiftUI
import UIKit
import GoogleMobileAds

extension View {
    /// Anchored adaptive banner pinned to the bottom of this screen, above the tab bar (a bottom `safeAreaInset`
    /// inside the tab, so scroll content ends above it and nothing hides behind it). The slot is 0 pt until an ad
    /// loads, so there is never a blank band, and it disappears during a session or after Remove Ads.
    func adBanner(_ screen: AdScreen, height: Binding<CGFloat>? = nil) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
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
    @State private var loadedAdHeight: Double?
    @State private var containerWidth: Double = 0

    private var allowed: Bool {
        // Hidden tab roots stay in the tree, so do not start or refresh a banner off-screen.
        rootTabIsActive
            && AdPlacementPolicy.showsBanner(on: screen,
                                             sessionActive: coordinator.active != nil,
                                             adsRemoved: purchases.adsRemoved)
    }

    private var slotHeight: CGFloat {
        allowed ? CGFloat(AdPlacementPolicy.reservedHeight(loadedAdHeight: loadedAdHeight)) : 0
    }

    var body: some View {
        ZStack {
            // No banner (and no SDK start) until the ad unit is chosen: never the real unit before production is confirmed.
            if allowed, let unitID = adUnits.bannerID,
               let width = AdPlacementPolicy.bannerWidth(containerWidth: containerWidth) {
                // The banner view always gets its real ad size, even while the slot is still 0 pt tall: the slot
                // used to squeeze it to a 0-pt-tall frame, the Google SDK then never delivered an ad (not even the
                // always-fill test unit in the DEBUG simulator runs), so the slot never opened. The slot below still
                // clips it to 0 pt (no blank band) until `bannerViewDidReceiveAd`.
                BannerContainer(unitID: unitID,
                                width: CGFloat(width),
                                onLoad: { loadedAdHeight = $0 },
                                onFail: { loadedAdHeight = nil })
                    .frame(width: CGFloat(width), height: BannerContainer.height(for: CGFloat(width)))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: slotHeight, alignment: .top)
        .clipped()
        // Not tappable while it is collapsed (the full-size banner view sits under the 0-pt slot until it loads).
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
            if !nowAllowed { loadedAdHeight = nil }
        }
        .onChange(of: slotHeight) { _, newHeight in
            if let reportedHeight { reportedHeight.wrappedValue = newHeight }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(slotHeight == 0)
    }
}

/// UIKit `BannerView` in SwiftUI. Loads once per width; reports the loaded ad's height (or a failure).
private struct BannerContainer: UIViewRepresentable {
    let unitID: String
    let width: CGFloat
    let onLoad: (Double) -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoad: onLoad, onFail: onFail) }

    func makeUIView(context: Context) -> BannerView {
        AdsSDK.startIfNeeded()
        let banner = BannerView(adSize: Self.size(width))
        banner.adUnitID = unitID
        banner.delegate = context.coordinator
        banner.backgroundColor = .clear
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

    /// The anchored adaptive banner's height at `width` (about 50–60 pt on an iPhone), for the view's frame.
    static func height(for width: CGFloat) -> CGFloat {
        size(width).size.height
    }

    final class Coordinator: NSObject, BannerViewDelegate {
        var onLoad: (Double) -> Void
        var onFail: () -> Void
        var loadedWidth: Double?

        init(onLoad: @escaping (Double) -> Void, onFail: @escaping () -> Void) {
            self.onLoad = onLoad
            self.onFail = onFail
        }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) {
            onLoad(Double(bannerView.adSize.size.height))
        }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            onFail()
        }
    }
}
