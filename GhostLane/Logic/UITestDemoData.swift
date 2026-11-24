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
    /// App Store stills: the Plan tab with seeded fictional routes.
    static let appStorePlanArgument = "-uitest-appstore-plan"
    /// App Store stills: a completed session summary (History detail) for the fictional drive.
    static let appStoreSummaryArgument = "-uitest-appstore-summary"
    /// App Store stills: the Markers tab, with pins only on the fictional public road.
    static let appStoreMarkersArgument = "-uitest-appstore-markers"
    /// App Store stills: the History list of seeded fictional sessions.
    static let appStoreHistoryArgument = "-uitest-appstore-history"
    /// App Store stills only: hide the AdMob banner. DEBUG-only; ignored without `-uitest-demo`.
    static let hideAdsArgument = "-uitest-appstore-hide-ads"

    /// Which App Store live scene to start, if any. Requires `-uitest-demo`.
    enum AppStoreScene: String, Equatable {
        case driveGhost
        case trackLive
        case walkLap
        case plan
        case summary
        case markers
        case history
    }

    static func isDemo(_ arguments: [String]) -> Bool { arguments.contains(demoArgument) }
    static func wantsFreeDrive(_ arguments: [String]) -> Bool { isDemo(arguments) && arguments.contains(freeDriveArgument) }
    static func wantsModePicker(_ arguments: [String]) -> Bool { arguments.contains(showModePickerArgument) }
    static func appStoreScene(_ arguments: [String]) -> AppStoreScene? {
        guard isDemo(arguments) else { return nil }
        if arguments.contains(appStoreDriveGhostArgument) { return .driveGhost }
        if arguments.contains(appStoreTrackArgument) { return .trackLive }
        if arguments.contains(appStoreWalkLapArgument) { return .walkLap }
        if arguments.contains(appStorePlanArgument) { return .plan }
        if arguments.contains(appStoreSummaryArgument) { return .summary }
        if arguments.contains(appStoreMarkersArgument) { return .markers }
        if arguments.contains(appStoreHistoryArgument) { return .history }
        return nil
    }
    /// True when this launch is the 6.9-inch App Store capture pass (any scene or the hide-ads flag).
    static func isAppStoreCapture(_ arguments: [String]) -> Bool {
        isDemo(arguments) && (appStoreScene(arguments) != nil || arguments.contains(hideAdsArgument))
    }
    /// Hide banners only for a demo App Store capture. Release builds do not compile this flag.
    static func hideAppStoreAds(_ arguments: [String]) -> Bool {
        isDemo(arguments) && arguments.contains(hideAdsArgument)
    }
    /// The app mode the tab bar should show for that scene. Gallery stills stay on Drive.
    static func appStoreMode(_ arguments: [String]) -> AppMode? {
        switch appStoreScene(arguments) {
        case .driveGhost: return .drive
        case .trackLive: return .track
        case .walkLap: return .onFoot
        case .plan, .summary, .markers, .history: return .drive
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
    static var isAppStoreCapture: Bool { isAppStoreCapture(ProcessInfo.processInfo.arguments) }
    static var hideAppStoreAds: Bool { hideAppStoreAds(ProcessInfo.processInfo.arguments) }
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


/// Fictional geometry for the 6.9-inch App Store stills. A public interstate Apple Maps
/// actually draws, never Ohio, never Anthony's coordinates, and never mixed into the
/// 6.1-inch visual-gate seed (that one stays at the Cupertino test origin).
enum UITestAppStoreDemo {
    /// I-70 in Utah's San Rafael Swell, west of Green River: a public eastbound interstate
    /// with no house addresses on this stretch, far from Ohio.
    static let origin = GeoPoint(latitude: 38.9920, longitude: -110.5500)

    static let driveName = "Shore Road"
    static let driveStartLabel = "West Overlook"
    static let driveEndLabel = "East Mesa"
    static let trackName = "Cedar Circuit"
    static let walkName = "Willow Path"

    /// Mid-run still: 10 minutes in, about 9.3 miles, 42 seconds ahead of the seeded ghost.
    static let driveElapsed: TimeInterval = 10 * 60
    static let driveLiveSpeed = 25.0
    static let driveGhostSpeed = 15_000.0 / (driveElapsed + 42)
    /// Full saved route is 20 minutes of ghost driving, still west of Green River.
    static let driveSeconds = 1_200

    /// 400 m running track (radius 400 / 2π). Prior best is 90.0 s; the live mid-lap-4
    /// pace is about 0.6 s ahead at halfway.
    static let trackRadius = 400 / (2 * Double.pi)
    static let trackBestLap: TimeInterval = 90.0
    static let trackCompletedLaps = 3
    static let trackMidLapFraction = 0.65
    /// Chosen so the mid-lap gap versus a 90 s best is -0.6 s at `trackMidLapFraction`.
    static var trackLiveLap: TimeInterval {
        let mid = trackMidLapFraction * trackBestLap
        return (mid - 0.6) / trackMidLapFraction
    }
    static var trackBestSpeed: Double { 2 * .pi * trackRadius / trackBestLap }
    static var trackLiveSpeed: Double { 2 * .pi * trackRadius / trackLiveLap }
    static let trackCenter = origin.offset(east: 0, north: 800)

    /// Loop around the Arches National Park visitor-center footprint (a public building
    /// in Utah, not a residential address).
    static let walkCenter = GeoPoint(latitude: 38.6165, longitude: -109.6198)
    static let walkRadius = 45.0
    static let walkBestLap: TimeInterval = 180.0
    static let walkLiveLap: TimeInterval = 170.0
    static var walkBestSpeed: Double { 2 * .pi * walkRadius / walkBestLap }
    static var walkLiveSpeed: Double { 2 * .pi * walkRadius / walkLiveLap }
    static let walkCompletedLaps = 2
    static let walkMidLapFraction = 0.55

    static func driveEnd() -> GeoPoint {
        origin.offset(east: Double(driveSeconds) * driveGhostSpeed, north: 0)
    }

    static func drivePoint(elapsed: TimeInterval, speed: Double) -> GeoPoint {
        origin.offset(east: elapsed * speed, north: 0)
    }

    static func driveBreadcrumbs(seconds: Int, speed: Double) -> [BreadcrumbPoint] {
        (0...max(1, seconds)).map { t in
            let p = drivePoint(elapsed: Double(t), speed: speed)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(t), speed: speed, acc: 5)
        }
    }

    /// Live mid-run path, one point per second, ending at `driveElapsed`.
    static func driveLivePoints() -> [BreadcrumbPoint] {
        driveBreadcrumbs(seconds: Int(driveElapsed.rounded()), speed: driveLiveSpeed)
    }

    static func driveFix(index: Int, now: Date) -> LocationFix {
        let p = drivePoint(elapsed: Double(index), speed: driveLiveSpeed)
        return LocationFix(latitude: p.latitude, longitude: p.longitude, timestamp: now,
                           horizontalAccuracy: 5, speed: driveLiveSpeed, course: 90)
    }

    /// Counterclockwise from the south point. Start/finish sits at the east point, crossed going north.
    static func loopPoint(center: GeoPoint, radius: Double, index: Int, speed: Double,
                          startTheta: Double = -.pi / 2) -> (point: GeoPoint, course: Double) {
        let theta = startTheta + Double(index) * speed / radius
        let point = center.offset(east: radius * cos(theta), north: radius * sin(theta))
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

    /// Continue a piecewise mid-session loop: completed laps at `completedSpeed`, current lap at `liveSpeed`.
    static func liveLoopFix(center: GeoPoint, radius: Double, completedSpeed: Double, liveSpeed: Double,
                            completedLaps: Int, index: Int, now: Date) -> LocationFix {
        let first = firstCountedLapAt(radius: radius, speed: completedSpeed)
        let slowEnd = first + Double(max(0, completedLaps - 1)) * (2 * .pi * radius / completedSpeed)
        let t = Double(index)
        let startTheta = -Double.pi / 2
        let theta: Double
        let speed: Double
        if t <= slowEnd {
            theta = startTheta + t * completedSpeed / radius
            speed = completedSpeed
        } else {
            theta = startTheta + slowEnd * completedSpeed / radius + (t - slowEnd) * liveSpeed / radius
            speed = liveSpeed
        }
        let point = center.offset(east: radius * cos(theta), north: radius * sin(theta))
        var course = 90 - theta * 180 / .pi
        course = course.truncatingRemainder(dividingBy: 360)
        if course < 0 { course += 360 }
        return LocationFix(latitude: point.latitude, longitude: point.longitude, timestamp: now,
                           horizontalAccuracy: 5, speed: speed, course: course)
    }

    static func trackLine(center: GeoPoint, radius: Double) -> TrackLine {
        TrackLine.across(center: center.offset(east: radius, north: 0), headingDegrees: 0)
    }

    /// Sector lines at the north and west points, crossed in that order on a counterclockwise lap.
    static func trackSectors(center: GeoPoint, radius: Double) -> [TrackLine] {
        [
            TrackLine.across(center: center.offset(east: 0, north: radius), headingDegrees: 270),
            TrackLine.across(center: center.offset(east: -radius, north: 0), headingDegrees: 180),
        ]
    }

    static func walkLine(center: GeoPoint, radius: Double) -> TrackLine {
        TrackLine.across(center: center.offset(east: radius, north: 0), headingDegrees: 0,
                         width: LineCrossingPolicy.walkLineWidth)
    }

    /// Wall-clock seconds after session start when lap 1 completes (out-lap to the line, then one full lap).
    static func firstCountedLapAt(radius: Double, speed: Double) -> TimeInterval {
        (0.5 * .pi * radius / speed) + (2 * .pi * radius / speed)
    }

    /// Session time to land mid-way through a later lap (`completedLaps` already finished).
    static func elapsedToLap(radius: Double, speed: Double, completedLaps: Int,
                             midLapFraction: Double) -> TimeInterval {
        let period = 2 * .pi * radius / speed
        let first = firstCountedLapAt(radius: radius, speed: speed)
        let afterFirst = max(0, completedLaps - 1)
        return first + Double(afterFirst) * period + midLapFraction * period
    }

    /// Completed laps run slightly slower than the prior best so they do not replace it;
    /// the current lap uses the faster live speed so the mid-lap gap is ahead (green).
    static var trackCompletedLap: TimeInterval { 91.5 }
    static var trackCompletedSpeed: Double { 2 * .pi * trackRadius / trackCompletedLap }
    static var walkCompletedLap: TimeInterval { walkBestLap }
    static var walkCompletedSpeed: Double { walkBestSpeed }

    static func liveLoopElapsed(radius: Double, completedSpeed: Double, liveSpeed: Double,
                                completedLaps: Int, midLapFraction: Double) -> TimeInterval {
        let done = elapsedToLap(radius: radius, speed: completedSpeed,
                                completedLaps: completedLaps, midLapFraction: 0)
        return done + midLapFraction * (2 * .pi * radius / liveSpeed)
    }

    static var trackLiveElapsed: TimeInterval {
        liveLoopElapsed(radius: trackRadius, completedSpeed: trackCompletedSpeed,
                        liveSpeed: trackLiveSpeed, completedLaps: trackCompletedLaps,
                        midLapFraction: trackMidLapFraction)
    }

    static var walkLiveElapsed: TimeInterval {
        liveLoopElapsed(radius: walkRadius, completedSpeed: walkCompletedSpeed,
                        liveSpeed: walkLiveSpeed, completedLaps: walkCompletedLaps,
                        midLapFraction: walkMidLapFraction)
    }

    /// Piecewise loop: out-lap + completed laps at `completedSpeed`, then the current lap at `liveSpeed`.
    static func liveLoopPoints(center: GeoPoint, radius: Double, completedSpeed: Double,
                               liveSpeed: Double, completedLaps: Int,
                               midLapFraction: Double) -> [BreadcrumbPoint] {
        let first = firstCountedLapAt(radius: radius, speed: completedSpeed)
        let period = 2 * .pi * radius / completedSpeed
        let slowEnd = first + Double(max(0, completedLaps - 1)) * period
        let midSeconds = midLapFraction * (2 * .pi * radius / liveSpeed)
        var theta = -Double.pi / 2
        let start = center.offset(east: radius * cos(theta), north: radius * sin(theta))
        var points: [BreadcrumbPoint] = [
            BreadcrumbPoint(lat: start.latitude, lon: start.longitude, t: 0, speed: completedSpeed, acc: 5)
        ]
        var t = 0.0
        func append(seconds: Int, speed: Double) {
            guard seconds > 0 else { return }
            for _ in 0..<seconds {
                t += 1
                theta += speed / radius
                let point = center.offset(east: radius * cos(theta), north: radius * sin(theta))
                points.append(BreadcrumbPoint(lat: point.latitude, lon: point.longitude,
                                              t: t, speed: speed, acc: 5))
            }
        }
        append(seconds: max(1, Int(slowEnd.rounded())), speed: completedSpeed)
        append(seconds: max(1, Int(midSeconds.rounded())), speed: liveSpeed)
        return points
    }

    static func trackLivePoints() -> [BreadcrumbPoint] {
        liveLoopPoints(center: trackCenter, radius: trackRadius, completedSpeed: trackCompletedSpeed,
                       liveSpeed: trackLiveSpeed, completedLaps: trackCompletedLaps,
                       midLapFraction: trackMidLapFraction)
    }

    static func walkLivePoints() -> [BreadcrumbPoint] {
        liveLoopPoints(center: walkCenter, radius: walkRadius, completedSpeed: walkCompletedSpeed,
                       liveSpeed: walkLiveSpeed, completedLaps: walkCompletedLaps,
                       midLapFraction: walkMidLapFraction)
    }

    /// Police / hazard pins on Shore Road only, well west of Green River (no homes).
    static func markerPoints() -> [(point: GeoPoint, tag: MarkerTag, pinned: Bool, age: TimeInterval)] {
        [
            (drivePoint(elapsed: 120, speed: driveLiveSpeed), .police, true, 7_200),
            (drivePoint(elapsed: 300, speed: driveLiveSpeed), .hazard, false, 86_400),
            (drivePoint(elapsed: 480, speed: driveLiveSpeed), .speedTrap, false, 3_600),
        ]
    }
}

#endif
