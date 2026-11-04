import SwiftUI
import SwiftData

@main
@MainActor
struct GhostLaneApp: App {
    @State private var store = AppStore()
    @State private var coordinator: DriveCoordinator

    init() {
        // Create the coordinator right away so location events are handled as soon as the app is open.
        // Ghost Lane has no background tracking. `AppStore` configures it once the store is open.
        _coordinator = State(initialValue: DriveCoordinator.shared)
    }

    var body: some Scene {
        WindowGroup {
            switch store.phase {
            case .waitingForUnlock:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Waiting for your phone to unlock...")
                        .font(.footnote)
                }
                .padding(24)
                .preferredColorScheme(.dark)
            case .ready(let container, let storeProblem):
                RootView()
                    .environment(coordinator)
                    .preferredColorScheme(.dark)
                    .tint(Theme.accent)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let storeProblem {
                            Text(storeProblem)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.warning)
                        }
                    }
                    .modelContainer(container)
            case .failed(let problem):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                    Text("Ghost Lane could not start")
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
