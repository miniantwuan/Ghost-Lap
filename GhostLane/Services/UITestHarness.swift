#if DEBUG
import Foundation
import SwiftData
import SwiftUI

/// DEBUG-only seeding and fake location for GhostLaneUITests (`-uitest-demo`, `-uitest-free-drive`).
///
/// - The store is in memory only and seeded with demo data, so a UI test run never touches real drives.
/// - The free drive is fed by `DriveCoordinator.ingest(_:)` (the same pipeline a non-phone `LocationSource` uses),
///   from a timer here. It never touches `CLLocationManager`, background modes or permissions, so the location
///   rules (ci/check-location.py) are unchanged, and none of it exists in a Release build.
/// UI tests only: accessibility probes that show what RootView and ModeTabBar last rendered (`debugState`,
/// `debugBarState`), read and attached by GhostLaneUITests, so a failing simulator run shows the truth.
@MainActor
enum UITestDebugProbe {
    static let rootID = "debugState"
    static let barID = "debugBarState"
    private static var rootRenders = 0
    private static var barRenders = 0

    /// Called from RootView's body: how many times it has been evaluated.
    static func countRootRender() -> Int {
        rootRenders += 1
        return rootRenders
    }

    /// Called from ModeTabBar's body: how many times it has been evaluated.
    static func countBarRender() -> Int {
        barRenders += 1
        return barRenders
    }

    static func appending(_ entry: String, to log: [String]) -> [String] {
        Array((log + [entry]).suffix(12))
    }

    /// A 1 pt, invisible, non-interactive accessibility element whose label is `label`.
    static func element(id: String, label: String) -> some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Text(label))
            .accessibilityIdentifier(id)
    }
}

@MainActor
enum UITestHarness {
    private static var timer: Timer?
    private static var fixIndex = 0
    private static var started = false

    /// An in-memory container with demo data, for `AppStore` when `-uitest-demo` is set.
    static func makeDemoContainer(schema: Schema) throws -> ModelContainer {
        resetPreferences()
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        seed(container.mainContext)
        return container
    }

    /// Every demo launch starts as a fresh install for the settings the UI tests change (the mode picker test
    /// switches to Walk/Run), so tests never depend on each other or on an earlier failed run.
    static func resetPreferences() {
        let defaults = UserDefaults.standard
        for key in [AppMode.storageKey, AppMode.legacyStorageKey, MapOrientation.storageKey, TrackPreferences.speakLapsKey] {
            defaults.removeObject(forKey: key)
        }
        // A demo run counts as having seen the tutorial, except when the test asked to show it:
        // Skip / Get started writes this key, and `Tutorial.shouldShow(forced:)` honors it, so a later
        // RootView reset cannot bring the cover back.
        if UITestLaunch.showTutorial {
            defaults.removeObject(forKey: Tutorial.seenKey)
        } else {
            defaults.set(true, forKey: Tutorial.seenKey)
        }
    }

    static func seed(_ context: ModelContext) {
        let speed = 22.0
        let seconds = 360
        let route = SavedRoute(name: "Home to Work", startLabel: "Home", endLabel: "Work",
                               start: UITestDemoData.origin, end: UITestDemoData.end(seconds: seconds, speed: speed),
                               autoDetect: false)
        context.insert(route)
        let now = Date()
        for (i, extra) in [0, 25, -12, 40].enumerated() {
            let duration = seconds + extra
            let pace = speed * Double(seconds) / Double(duration)
            let departure = UITestDemoData.departure(now: now, index: i)
            let points = UITestDemoData.breadcrumbs(seconds: duration, speed: pace, lane: Double(i))
            let drive = Drive(departure: departure, arrival: departure.addingTimeInterval(Double(duration)),
                              breadcrumbs: points, distanceMeters: speed * Double(seconds),
                              wasAutoStarted: false, route: route)
            context.insert(drive)
        }
        let segmentStart = UITestDemoData.end(seconds: 60, speed: speed)
        let segmentEnd = UITestDemoData.end(seconds: 180, speed: speed)
        context.insert(SavedSegment(name: "Main Street", start: segmentStart, end: segmentEnd, sourceRouteID: route.id))
        context.insert(PoliceSighting(location: UITestDemoData.end(seconds: 120, speed: speed),
                                      timestamp: now.addingTimeInterval(-7_200), tag: .police, isPinned: true))
        context.insert(PoliceSighting(location: UITestDemoData.end(seconds: 240, speed: speed),
                                      timestamp: now.addingTimeInterval(-86_400)))
        try? context.save()
    }

    /// `-uitest-free-drive`: start a free drive and feed one scripted fix a second.
    static func startIfRequested(coordinator: DriveCoordinator) {
        guard UITestLaunch.freeDrive, !started else { return }
        started = true
        coordinator.startFreeDrive(mode: .drive)
        feed(coordinator)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in feed(coordinator) }
        }
    }

    private static func feed(_ coordinator: DriveCoordinator) {
        coordinator.ingest([UITestDemoData.freeDriveFix(index: fixIndex, now: Date())])
        fixIndex += 1
    }
}
#endif
