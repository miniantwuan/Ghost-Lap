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
    private static var sessionRouteID: UUID?
    private static var appStoreScene: UITestLaunch.AppStoreScene?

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
        if let mode = UITestLaunch.appStoreMode {
            defaults.set(mode.rawValue, forKey: AppMode.storageKey)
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
        if let scene = UITestLaunch.appStoreScene {
            sessionRouteID = seedAppStore(context, scene: scene, now: now)
        }
        try? context.save()
    }

    /// Fictional Shore Road / Cedar Circuit / Willow Path, plus enough prior runs for a ghost or best lap.
    @discardableResult
    private static func seedAppStore(_ context: ModelContext, scene: UITestLaunch.AppStoreScene,
                                     now: Date) -> UUID {
        switch scene {
        case .driveGhost:
            let route = SavedRoute(name: UITestAppStoreDemo.driveName,
                                   startLabel: UITestAppStoreDemo.driveStartLabel,
                                   endLabel: UITestAppStoreDemo.driveEndLabel,
                                   start: UITestAppStoreDemo.origin,
                                   end: UITestAppStoreDemo.driveEnd(),
                                   autoDetect: false)
            context.insert(route)
            let speed = UITestAppStoreDemo.driveGhostSpeed
            let seconds = UITestAppStoreDemo.driveSeconds
            for (i, extra) in [0, 20, -8, 30].enumerated() {
                let duration = seconds + extra
                let pace = speed * Double(seconds) / Double(duration)
                let departure = UITestDemoData.departure(now: now, index: i)
                let points = UITestAppStoreDemo.driveBreadcrumbs(seconds: duration, speed: pace)
                context.insert(Drive(departure: departure, arrival: departure.addingTimeInterval(Double(duration)),
                                     breadcrumbs: points, distanceMeters: speed * Double(seconds),
                                     wasAutoStarted: false, route: route))
            }
            return route.id
        case .trackLive:
            let center = UITestAppStoreDemo.trackCenter
            let radius = UITestAppStoreDemo.trackRadius
            let route = SavedRoute(name: UITestAppStoreDemo.trackName,
                                   startLabel: "Start / Finish",
                                   endLabel: "Start / Finish",
                                   start: center, end: center, autoDetect: false)
            route.trackLayout = TrackLayout(startFinish: UITestAppStoreDemo.trackLine(center: center, radius: radius),
                                            sectors: [], isTrackCircuit: true)
            context.insert(route)
            insertPriorLoop(context, route: route, now: now, center: center, radius: radius,
                            speed: UITestAppStoreDemo.trackBestSpeed, mode: .track)
            return route.id
        case .walkLap:
            let center = UITestAppStoreDemo.walkCenter
            let radius = UITestAppStoreDemo.walkRadius
            let route = SavedRoute(name: UITestAppStoreDemo.walkName,
                                   startLabel: "Lap line",
                                   endLabel: "Lap line",
                                   start: center, end: center, autoDetect: false)
            route.walkLapLayout = TrackLayout(startFinish: UITestAppStoreDemo.walkLine(center: center, radius: radius),
                                              sectors: [], isTrackCircuit: false)
            context.insert(route)
            insertPriorLoop(context, route: route, now: now, center: center, radius: radius,
                            speed: UITestAppStoreDemo.walkBestSpeed, mode: .walk)
            return route.id
        }
    }

    /// One prior session with two counted laps, slower than the live script, so the live gap is ahead (green).
    private static func insertPriorLoop(_ context: ModelContext, route: SavedRoute, now: Date,
                                        center: GeoPoint, radius: Double, speed: Double, mode: ActivityMode) {
        let first = UITestAppStoreDemo.firstCountedLapAt(radius: radius, speed: speed)
        let period = 2 * .pi * radius / speed
        let seconds = Int((first + period).rounded()) + 2
        let points = UITestAppStoreDemo.loopBreadcrumbs(center: center, radius: radius, speed: speed, seconds: seconds)
        let departure = UITestDemoData.departure(now: now, index: 0)
        let drive = Drive(departure: departure, arrival: departure.addingTimeInterval(Double(seconds)),
                          breadcrumbs: points, distanceMeters: Double(seconds) * speed,
                          wasAutoStarted: false, route: route, activityRaw: mode.storedRaw)
        // Out-lap ends at `first - period` wait: first counted lap starts at the first line crossing
        // (`0.5π r / v`) and ends one period later (`first`).
        let start1 = first - period
        let laps = [
            Lap(number: 1, start: start1, end: first, sectors: [], topSpeed: speed,
                distanceMeters: 2 * .pi * radius),
            Lap(number: 2, start: first, end: first + period, sectors: [], topSpeed: speed,
                distanceMeters: 2 * .pi * radius),
        ]
        drive.lapData = Lap.encode(laps)
        context.insert(drive)
    }

    /// `-uitest-free-drive` or an App Store live scene: start the session and feed one scripted fix a second.
    static func startIfRequested(coordinator: DriveCoordinator) {
        guard !started else { return }
        if UITestLaunch.freeDrive {
            started = true
            coordinator.startFreeDrive(mode: .drive)
            beginFeeding(coordinator)
            return
        }
        guard let scene = UITestLaunch.appStoreScene else { return }
        started = true
        appStoreScene = scene
        let now = Date()
        coordinator.ingest([fix(index: 0, now: now)])
        fixIndex = 1
        if let id = sessionRouteID, let route = coordinator.fetchRoute(id: id) {
            let mode: ActivityMode
            switch scene {
            case .driveGhost: mode = .drive
            case .trackLive: mode = .track
            case .walkLap: mode = .walk
            }
            coordinator.startDrive(route: route, auto: false, at: now, mode: mode)
        }
        beginFeeding(coordinator)
    }

    private static func beginFeeding(_ coordinator: DriveCoordinator) {
        feed(coordinator)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in feed(coordinator) }
        }
    }

    private static func fix(index: Int, now: Date) -> LocationFix {
        switch appStoreScene {
        case .driveGhost:
            return UITestAppStoreDemo.driveFix(index: index, now: now)
        case .trackLive:
            return UITestAppStoreDemo.loopFix(center: UITestAppStoreDemo.trackCenter,
                                              radius: UITestAppStoreDemo.trackRadius,
                                              speed: UITestAppStoreDemo.trackLiveSpeed,
                                              index: index, now: now)
        case .walkLap:
            return UITestAppStoreDemo.loopFix(center: UITestAppStoreDemo.walkCenter,
                                              radius: UITestAppStoreDemo.walkRadius,
                                              speed: UITestAppStoreDemo.walkLiveSpeed,
                                              index: index, now: now)
        case nil:
            return UITestDemoData.freeDriveFix(index: index, now: now)
        }
    }

    private static func feed(_ coordinator: DriveCoordinator) {
        coordinator.ingest([fix(index: fixIndex, now: Date())])
        fixIndex += 1
    }
}
#endif
