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
        let now = Date()
        if UITestLaunch.isAppStoreCapture {
            sessionRouteID = seedAppStoreGallery(context, now: now)
            try? context.save()
            return
        }
        let speed = 22.0
        let seconds = 360
        let route = SavedRoute(name: "Home to Work", startLabel: "Home", endLabel: "Work",
                               start: UITestDemoData.origin, end: UITestDemoData.end(seconds: seconds, speed: speed),
                               autoDetect: false)
        context.insert(route)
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

    /// Fictional Shore Road / Cedar Circuit / Willow Path, plus enough prior runs for a ghost or best lap,
    /// and markers only on the public interstate (never the 6.1-inch Cupertino seed).
    @discardableResult
    private static func seedAppStoreGallery(_ context: ModelContext, now: Date) -> UUID? {
        let drive = SavedRoute(name: UITestAppStoreDemo.driveName,
                               startLabel: UITestAppStoreDemo.driveStartLabel,
                               endLabel: UITestAppStoreDemo.driveEndLabel,
                               start: UITestAppStoreDemo.origin,
                               end: UITestAppStoreDemo.driveEnd(),
                               autoDetect: false)
        context.insert(drive)
        let length = UITestAppStoreDemo.highwayLength
        let seconds = UITestAppStoreDemo.driveSeconds
        for (i, extra) in [0, 20, -8, 30].enumerated() {
            let duration = seconds + extra
            let pace = length / Double(duration)
            let departure = UITestDemoData.departure(now: now, index: i + 1)
            let points = UITestAppStoreDemo.driveBreadcrumbs(seconds: duration, speed: pace)
            context.insert(Drive(departure: departure, arrival: departure.addingTimeInterval(Double(duration)),
                                 breadcrumbs: points, distanceMeters: length,
                                 wasAutoStarted: false, route: drive))
        }
        // A completed Shore Road run with varied speeds, newest in History, used for
        // the summary still. Omitted from the live mid-run scene so this quicker
        // (or even a slower) completed drive cannot become the live ghost: ModeFiltering
        // picks the shortest counted duration, and a 10-minute partial used to beat
        // the ~22-minute full-highway priors, leaving the HUD "even" then slipping behind.
        if UITestLaunch.appStoreScene != .driveGhost {
            let summaryDeparture = now.addingTimeInterval(-20 * 3_600)
            let summaryPoints = UITestAppStoreDemo.driveSummaryBreadcrumbs()
            let summarySeconds = summaryPoints.last?.t ?? UITestAppStoreDemo.driveSummaryDuration()
            context.insert(Drive(departure: summaryDeparture,
                                 arrival: summaryDeparture.addingTimeInterval(summarySeconds),
                                 breadcrumbs: summaryPoints,
                                 distanceMeters: length,
                                 wasAutoStarted: false, route: drive))
        }

        let trackCenter = UITestAppStoreDemo.trackCenter
        let trackRadius = UITestAppStoreDemo.trackRadius
        let track = SavedRoute(name: UITestAppStoreDemo.trackName,
                               startLabel: "Start / Finish",
                               endLabel: "Start / Finish",
                               start: trackCenter, end: trackCenter, autoDetect: false)
        track.trackLayout = TrackLayout(startFinish: UITestAppStoreDemo.trackLine(center: trackCenter, radius: trackRadius),
                                        sectors: UITestAppStoreDemo.trackSectors(center: trackCenter, radius: trackRadius),
                                        isTrackCircuit: true)
        context.insert(track)
        insertPriorLoop(context, route: track, now: now, index: 5, center: trackCenter, radius: trackRadius,
                        speed: UITestAppStoreDemo.trackBestSpeed, mode: .track,
                        lapDuration: UITestAppStoreDemo.trackBestLap)

        let walkCenter = UITestAppStoreDemo.walkCenter
        let walkRadius = UITestAppStoreDemo.walkRadius
        let walk = SavedRoute(name: UITestAppStoreDemo.walkName,
                              startLabel: "Lap line",
                              endLabel: "Lap line",
                              start: walkCenter, end: walkCenter, autoDetect: false)
        walk.walkLapLayout = TrackLayout(startFinish: UITestAppStoreDemo.walkLine(center: walkCenter, radius: walkRadius),
                                         sectors: [], isTrackCircuit: false)
        context.insert(walk)
        insertPriorLoop(context, route: walk, now: now, index: 6, center: walkCenter, radius: walkRadius,
                        speed: UITestAppStoreDemo.walkBestSpeed, mode: .walk,
                        lapDuration: UITestAppStoreDemo.walkBestLap)

        for marker in UITestAppStoreDemo.markerPoints() {
            context.insert(PoliceSighting(location: marker.point,
                                          timestamp: now.addingTimeInterval(-marker.age),
                                          tag: marker.tag, isPinned: marker.pinned))
        }
        for sighting in UITestAppStoreDemo.patternSightings(now: now) {
            context.insert(PoliceSighting(location: sighting.location,
                                          timestamp: sighting.timestamp,
                                          tag: sighting.tag, isPinned: sighting.isPinned))
        }

        switch UITestLaunch.appStoreScene {
        case .driveGhost: return drive.id
        case .trackLive: return track.id
        case .walkLap: return walk.id
        case .plan, .summary, .markers, .history, nil: return nil
        }
    }

    /// One prior session with two counted laps at `lapDuration`, used as the best-lap ghost.
    private static func insertPriorLoop(_ context: ModelContext, route: SavedRoute, now: Date,
                                        index: Int, center: GeoPoint, radius: Double, speed: Double,
                                        mode: ActivityMode, lapDuration: TimeInterval) {
        let first = UITestAppStoreDemo.firstCountedLapAt(radius: radius, speed: speed)
        let period = 2 * .pi * radius / speed
        let seconds = Int((first + period).rounded()) + 2
        let points = UITestAppStoreDemo.loopBreadcrumbs(center: center, radius: radius, speed: speed, seconds: seconds)
        let departure = UITestDemoData.departure(now: now, index: index)
        let drive = Drive(departure: departure, arrival: departure.addingTimeInterval(Double(seconds)),
                          breadcrumbs: points, distanceMeters: Double(seconds) * speed,
                          wasAutoStarted: false, route: route, activityRaw: mode.storedRaw)
        let start1 = first - period
        // Recorded lap times match the requested duration so BEST/LAST stills are predictable.
        let laps = [
            Lap(number: 1, start: start1, end: start1 + lapDuration, sectors: [], topSpeed: speed,
                distanceMeters: 2 * .pi * radius),
            Lap(number: 2, start: first, end: first + lapDuration, sectors: [], topSpeed: speed,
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
        switch scene {
        case .plan, .summary, .markers, .history:
            return
        case .driveGhost, .trackLive, .walkLap:
            break
        }
        let now = Date()
        coordinator.ingest([fix(index: 0, now: now)])
        if let id = sessionRouteID, let route = coordinator.fetchRoute(id: id) {
            let mode: ActivityMode
            switch scene {
            case .driveGhost: mode = .drive
            case .trackLive: mode = .track
            case .walkLap: mode = .walk
            case .plan, .summary, .markers, .history:
                return
            }
            coordinator.startDrive(route: route, auto: false, at: now, mode: mode)
        }
        let (elapsed, points, nextIndex) = demoClock(for: scene)
        coordinator.applyDemoClock(elapsed: elapsed, points: points, now: now)
        fixIndex = nextIndex
        beginFeeding(coordinator)
    }

    /// Pre-seeded mid-session path and elapsed clock, so stills do not wait out a real 8–12 minute run.
    private static func demoClock(for scene: UITestLaunch.AppStoreScene)
        -> (elapsed: TimeInterval, points: [BreadcrumbPoint], nextIndex: Int) {
        switch scene {
        case .driveGhost:
            let points = UITestAppStoreDemo.driveLivePoints()
            return (UITestAppStoreDemo.driveElapsed, points, Int((points.last?.t ?? 0).rounded()) + 1)
        case .trackLive:
            let points = UITestAppStoreDemo.trackLivePoints()
            return (UITestAppStoreDemo.trackLiveElapsed, points, Int((points.last?.t ?? 0).rounded()) + 1)
        case .walkLap:
            let points = UITestAppStoreDemo.walkLivePoints()
            return (UITestAppStoreDemo.walkLiveElapsed, points, Int((points.last?.t ?? 0).rounded()) + 1)
        case .plan, .summary, .markers, .history:
            return (0, [], 0)
        }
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
            return UITestAppStoreDemo.liveLoopFix(center: UITestAppStoreDemo.trackCenter,
                                                  radius: UITestAppStoreDemo.trackRadius,
                                                  completedSpeed: UITestAppStoreDemo.trackCompletedSpeed,
                                                  liveSpeed: UITestAppStoreDemo.trackLiveSpeed,
                                                  completedLaps: UITestAppStoreDemo.trackCompletedLaps,
                                                  index: index, now: now)
        case .walkLap:
            return UITestAppStoreDemo.liveLoopFix(center: UITestAppStoreDemo.walkCenter,
                                                  radius: UITestAppStoreDemo.walkRadius,
                                                  completedSpeed: UITestAppStoreDemo.walkCompletedSpeed,
                                                  liveSpeed: UITestAppStoreDemo.walkLiveSpeed,
                                                  completedLaps: UITestAppStoreDemo.walkCompletedLaps,
                                                  index: index, now: now)
        case .plan, .summary, .markers, .history:
            // Gallery stills have no live session and are not fed. Stay parked on the
            // demo highway so a stray call cannot drop the user at the 6.1-inch origin.
            return UITestAppStoreDemo.driveFix(index: Int(UITestAppStoreDemo.driveElapsed), now: now)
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
