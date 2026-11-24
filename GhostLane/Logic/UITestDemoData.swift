#if DEBUG
import Foundation

/// DEBUG-only launch arguments for GhostLaneUITests and the ios-ui-screenshots workflow. None of this is compiled
/// into a Release (TestFlight / App Store) build: every file and call site is inside `#if DEBUG`.
enum UITestLaunch {
    /// In-memory store seeded with demo routes, drives, a segment and markers. No real data is read or written.
    static let demoArgument = "-uitest-demo"
    /// Also start a free drive at launch and feed it scripted fixes (no real GPS needed).
    static let freeDriveArgument = "-uitest-free-drive"
    /// Keep the center-tab mode picker visible, for a still screenshot.
    static let showModePickerArgument = "-uitest-show-mode-picker"

    /// `-uitest-hold-linger-ms 1500`: after a REAL hold (the 0.4 s long press reached) ends, keep the picker up this
    /// many milliseconds, so a UI test can look at it from the main thread. A short tap never shows it.
    static let holdLingerArgument = "-uitest-hold-linger-ms"

    /// Show the first-launch tutorial (a demo run marks it as seen and never shows it otherwise).
    static let showTutorialArgument = "-uitest-show-tutorial"

    /// App Store stills (6.9-inch pass): a live drive on a seeded route with a scripted ghost gap.
    static let appStoreDriveGhostArgument = "-uitest-appstore-drive-ghost"
    /// App Store stills: a live Track session on a seeded circuit.
    static let appStoreTrackArgument = "-uitest-appstore-track"
    /// App Store stills: a live Walk/Run lap session on a seeded lap line.
    static let appStoreWalkLapArgument = "-uitest-appstore-walk-lap"

    /// Which App Store live scene to start, if any. Requires `-uitest-demo`.
    enum AppStoreScene: String, Equatable {
        case driveGhost
        case trackLive
        case walkLap
    }

    static func isDemo(_ arguments: [String]) -> Bool { arguments.contains(demoArgument) }
    static func wantsFreeDrive(_ arguments: [String]) -> Bool { isDemo(arguments) && arguments.contains(freeDriveArgument) }
    static func wantsModePicker(_ arguments: [String]) -> Bool { arguments.contains(showModePickerArgument) }
    static func appStoreScene(_ arguments: [String]) -> AppStoreScene? {
        guard isDemo(arguments) else { return nil }
        if arguments.contains(appStoreDriveGhostArgument) { return .driveGhost }
        if arguments.contains(appStoreTrackArgument) { return .trackLive }
        if arguments.contains(appStoreWalkLapArgument) { return .walkLap }
        return nil
    }
    /// The app mode the tab bar should show for that scene.
    static func appStoreMode(_ arguments: [String]) -> AppMode? {
        switch appStoreScene(arguments) {
        case .driveGhost: return .drive
        case .trackLive: return .track
        case .walkLap: return .onFoot
        case nil: return nil
        }
    }

    /// The linger in milliseconds, or nil. Only honored with `-uitest-demo`; capped at 10 s.
    static func holdLingerMilliseconds(_ arguments: [String]) -> Int? {
        guard isDemo(arguments), let i = arguments.firstIndex(of: holdLingerArgument), i + 1 < arguments.count,
              let ms = Int(arguments[i + 1]), ms > 0 else { return nil }
        return min(ms, 10_000)
    }

    static var holdLingerMs: Int? { holdLingerMilliseconds(ProcessInfo.processInfo.arguments) }

    static func wantsTutorial(_ arguments: [String]) -> Bool { arguments.contains(showTutorialArgument) }

    static var isUITest: Bool { isDemo(ProcessInfo.processInfo.arguments) }
    static var showTutorial: Bool { wantsTutorial(ProcessInfo.processInfo.arguments) }
    static var freeDrive: Bool { wantsFreeDrive(ProcessInfo.processInfo.arguments) }
    static var showModePicker: Bool { wantsModePicker(ProcessInfo.processInfo.arguments) }
    static var appStoreScene: AppStoreScene? { appStoreScene(ProcessInfo.processInfo.arguments) }
    static var appStoreMode: AppMode? { appStoreMode(ProcessInfo.processInfo.arguments) }
}

/// Pure demo geometry for the UI tests: a straight eastbound road from Apple Park, sampled once a second.
enum UITestDemoData {
    static let origin = GeoPoint(latitude: 37.3349, longitude: -122.0090)
    /// Meters per degree of longitude at the origin's latitude (and per degree of latitude).
    static let metersPerDegreeLat = 111_320.0
    static var metersPerDegreeLon: Double { metersPerDegreeLat * cos(origin.latitude * .pi / 180) }

    /// Breadcrumbs for one demo drive: `seconds` long at `speed` m/s, with `lane` meters north offset.
    static func breadcrumbs(seconds: Int, speed: Double, lane: Double = 0) -> [BreadcrumbPoint] {
        (0...max(1, seconds)).map { t in
            let east = Double(t) * speed
            return BreadcrumbPoint(lat: origin.latitude + lane / metersPerDegreeLat,
                                   lon: origin.longitude + east / metersPerDegreeLon,
                                   t: Double(t), speed: speed, acc: 5)
        }
    }

    /// Departure of the `index`-th demo drive: exactly `index + 1` weeks before `now`, at the same time of day (a
    /// little earlier each time). Same weekday means same day type, so the Drive card's "If you leave now" prediction
    /// (weekday vs weekend pool, time-of-day kernel) always has demo drives to use, whatever day the test runs.
    /// (Seeding "yesterday, the day before..." left the pool empty on a weekend: "No drives yet".)
    static func departure(now: Date, index: Int, calendar: Calendar = .current) -> Date {
        let weeks = calendar.date(byAdding: .day, value: -7 * (index + 1), to: now) ?? now.addingTimeInterval(-Double(7 * (index + 1)) * 86_400)
        return weeks.addingTimeInterval(-Double(index) * 20)
    }

    /// The route end for `seconds` at `speed`.
    static func end(seconds: Int, speed: Double) -> GeoPoint {
        GeoPoint(latitude: origin.latitude, longitude: origin.longitude + Double(seconds) * speed / metersPerDegreeLon)
    }

    /// The `index`-th scripted fix of the fake free drive, 1 s apart and timestamped `now`, heading east at `speed`.
    static func freeDriveFix(index: Int, now: Date, speed: Double = 15) -> LocationFix {
        let east = Double(index) * speed
        return LocationFix(latitude: origin.latitude + 0.002,
                           longitude: origin.longitude + east / metersPerDegreeLon,
                           timestamp: now, horizontalAccuracy: 5, speed: speed, course: 90)
    }
}


/// Fictional geometry for the 6.9-inch App Store stills. A quiet basin with no house addresses,
/// never Anthony's coordinates, and never mixed into the 6.1-inch visual-gate seed.
enum UITestAppStoreDemo {
    /// Roughly 41°N, 117°W: open basin, no street names or house numbers on the map tiles.
    static let origin = GeoPoint(latitude: 41.0000, longitude: -117.0000)

    static let driveName = "Shore Road"
    static let driveStartLabel = "North Dock"
    static let driveEndLabel = "South Lookout"
    static let trackName = "Cedar Circuit"
    static let walkName = "Willow Path"

    static let driveGhostSpeed = 22.0
    static let driveLiveSpeed = 28.0
    static let driveSeconds = 360

    static let trackRadius = 80.0
    static let trackLiveSpeed = 18.0
    static let trackBestSpeed = 16.0
    static let trackCenter = origin.offset(east: 0, north: 400)

    static let walkRadius = 25.0
    static let walkLiveSpeed = 3.2
    static let walkBestSpeed = 2.8
    static let walkCenter = origin.offset(east: 400, north: 0)

    static func driveEnd() -> GeoPoint {
        origin.offset(east: Double(driveSeconds) * driveGhostSpeed, north: 0)
    }

    static func driveBreadcrumbs(seconds: Int, speed: Double) -> [BreadcrumbPoint] {
        (0...max(1, seconds)).map { t in
            let p = origin.offset(east: Double(t) * speed, north: 0)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(t), speed: speed, acc: 5)
        }
    }

    /// Eastbound live fix for the Shore Road drive. Faster than the seeded ghost, so the gap is ahead (green).
    static func driveFix(index: Int, now: Date) -> LocationFix {
        let p = origin.offset(east: Double(index) * driveLiveSpeed, north: 0)
        return LocationFix(latitude: p.latitude, longitude: p.longitude, timestamp: now,
                           horizontalAccuracy: 5, speed: driveLiveSpeed, course: 90)
    }

    /// Counterclockwise from the south point. Start/finish sits at the east point, crossed going north.
    static func loopPoint(center: GeoPoint, radius: Double, index: Int, speed: Double,
                          startTheta: Double = -.pi / 2) -> (point: GeoPoint, course: Double) {
        let theta = startTheta + Double(index) * speed / radius
        let point = center.offset(east: radius * cos(theta), north: radius * sin(theta))
        // Math θ = 0 is east; counterclockwise tangent heading, clockwise from north.
        var course = 90 - theta * 180 / .pi
        course = course.truncatingRemainder(dividingBy: 360)
        if course < 0 { course += 360 }
        return (point, course)
    }

    static func loopBreadcrumbs(center: GeoPoint, radius: Double, speed: Double, seconds: Int,
                                startTheta: Double = -.pi / 2) -> [BreadcrumbPoint] {
        (0...max(1, seconds)).map { t in
            let p = loopPoint(center: center, radius: radius, index: t, speed: speed, startTheta: startTheta)
            return BreadcrumbPoint(lat: p.point.latitude, lon: p.point.longitude, t: Double(t), speed: speed, acc: 5)
        }
    }

    static func loopFix(center: GeoPoint, radius: Double, speed: Double, index: Int, now: Date,
                        startTheta: Double = -.pi / 2) -> LocationFix {
        let p = loopPoint(center: center, radius: radius, index: index, speed: speed, startTheta: startTheta)
        return LocationFix(latitude: p.point.latitude, longitude: p.point.longitude, timestamp: now,
                           horizontalAccuracy: 5, speed: speed, course: p.course)
    }

    static func trackLine(center: GeoPoint, radius: Double) -> TrackLine {
        TrackLine.across(center: center.offset(east: radius, north: 0), headingDegrees: 0)
    }

    static func walkLine(center: GeoPoint, radius: Double) -> TrackLine {
        TrackLine.across(center: center.offset(east: radius, north: 0), headingDegrees: 0,
                         width: LineCrossingPolicy.walkLineWidth)
    }

    /// Wall-clock seconds after session start when lap 1 completes (out-lap to the line, then one full lap).
    static func firstCountedLapAt(radius: Double, speed: Double) -> TimeInterval {
        (0.5 * .pi * radius / speed) + (2 * .pi * radius / speed)
    }
}

#endif
