import SwiftUI
import SwiftData

@main
@MainActor
struct GhostLaneApp: App {
    @State private var store = AppStore()
    @State private var coordinator: DriveCoordinator
    /// Remove Ads (StoreKit 2). Created at launch so the cached entitlement hides ads before StoreKit answers.
    @State private var purchases = PurchaseStore.shared
    /// Banner ad unit (real only for a production App Store install). Re-resolved from AppTransaction each launch.
    @State private var adUnits = AdUnitStore.shared

    init() {
        // Create the coordinator right away so location events are handled as soon as the app is open.
        // Background location runs only during a user-started session. `AppStore` configures it once the store is open.
        _coordinator = State(initialValue: DriveCoordinator.shared)
    }

    var body: some Scene {
        WindowGroup {
            switch store.phase {
            case .waitingForUnlock:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(store.waitMessage)
                        .font(.footnote)
                }
                .padding(24)
                .preferredColorScheme(.dark)
            case .ready(let container, let storeProblem):
                RootView()
                    .environment(coordinator)
                    .environment(purchases)
                    .environment(adUnits)
                    .task { await purchases.start() }
                    .task { await adUnits.resolve() }
                    .preferredColorScheme(.dark)
                    .tint(Theme.accent)
                    .optionalTopBanner(storeProblem)
                    .modelContainer(container)
            case .failed(let problem):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                    Text("Ghost Lap could not start")
                        .font(.title3.weight(.bold))
                    Text(problem)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .preferredColorScheme(.dark)
            }
        }
    }
}
