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
    /// Eastbound I-70 through Utah's San Rafael Swell, from the Ghost Rock View Area to
    /// the Spotted Wolf Canyon View Area. A public interstate with no house addresses
    /// on this stretch, far from Ohio.
    ///
    /// Viewpoint coordinates from published rest-area listings (not invented):
    /// - Ghost Rock View Area (eastbound): 38.86206, -110.81213 (usaletsgo.de; cf.
    ///   Waymarking WMFW58 ≈ 38.86363, -110.81377).
    /// - Spotted Wolf Canyon View Area (eastbound): 38.939333, -110.482027
    ///   (usaletsgo.de; cf. findrestareas.com westbound 38.939745, -110.482009).
    /// Utah I-70 mileposts (Wikipedia, "Interstate 70 in Utah"): Ghost Rocks view area
    /// MM 122.566, Spotted Wolf Canyon view area MM 142.585, about 20 miles (32 km).
    ///
    /// Vertices are a distance-and-heading subsample of the OpenStreetMap I-70
    /// geometry returned by the public OSRM demo server for a driving route between
    /// those two viewpoints
    /// (`https://router.project-osrm.org/route/v1/driving/-110.81213,38.86206;-110.482027,38.939333?overview=full&geometries=geojson`),
    /// retrieved 24 November 2026. The raw route continued east of Spotted Wolf and
    /// doubled back into the viewpoint parking; only the first eastbound pass
    /// (Ghost Rock to the closest I-70 point to the Spotted Wolf viewpoint, 32.0 km)
    /// is kept. Demo fixes and ghost/live positions are interpolated by distance
    /// along this polyline.
    static let highway: [GeoPoint] = [
        GeoPoint(latitude: 38.862283, longitude: -110.812004),
        GeoPoint(latitude: 38.865465, longitude: -110.808716),
        GeoPoint(latitude: 38.866121, longitude: -110.804241),
        GeoPoint(latitude: 38.865747, longitude: -110.801648),
        GeoPoint(latitude: 38.864442, longitude: -110.795989),
        GeoPoint(latitude: 38.864598, longitude: -110.793375),
        GeoPoint(latitude: 38.867174, longitude: -110.782483),
        GeoPoint(latitude: 38.868591, longitude: -110.776593),
        GeoPoint(latitude: 38.870572, longitude: -110.768272),
        GeoPoint(latitude: 38.873340, longitude: -110.756648),
        GeoPoint(latitude: 38.874731, longitude: -110.750508),
        GeoPoint(latitude: 38.874908, longitude: -110.743751),
        GeoPoint(latitude: 38.871837, longitude: -110.731425),
        GeoPoint(latitude: 38.867338, longitude: -110.715240),
        GeoPoint(latitude: 38.866886, longitude: -110.708433),
        GeoPoint(latitude: 38.872395, longitude: -110.683309),
        GeoPoint(latitude: 38.876008, longitude: -110.667930),
        GeoPoint(latitude: 38.878106, longitude: -110.662838),
        GeoPoint(latitude: 38.880786, longitude: -110.658809),
        GeoPoint(latitude: 38.885678, longitude: -110.651650),
        GeoPoint(latitude: 38.888653, longitude: -110.647013),
        GeoPoint(latitude: 38.890668, longitude: -110.641300),
        GeoPoint(latitude: 38.891748, longitude: -110.634300),
        GeoPoint(latitude: 38.892531, longitude: -110.628948),
        GeoPoint(latitude: 38.893986, longitude: -110.618989),
        GeoPoint(latitude: 38.895005, longitude: -110.611987),
        GeoPoint(latitude: 38.895813, longitude: -110.606417),
        GeoPoint(latitude: 38.896606, longitude: -110.600983),
        GeoPoint(latitude: 38.897181, longitude: -110.593430),
        GeoPoint(latitude: 38.897454, longitude: -110.583945),
        GeoPoint(latitude: 38.897864, longitude: -110.577571),
        GeoPoint(latitude: 38.900689, longitude: -110.567956),
        GeoPoint(latitude: 38.903609, longitude: -110.558936),
        GeoPoint(latitude: 38.905091, longitude: -110.552683),
        GeoPoint(latitude: 38.905099, longitude: -110.546841),
        GeoPoint(latitude: 38.904684, longitude: -110.541520),
        GeoPoint(latitude: 38.904636, longitude: -110.536025),
        GeoPoint(latitude: 38.905557, longitude: -110.532936),
        GeoPoint(latitude: 38.908390, longitude: -110.528525),
        GeoPoint(latitude: 38.911815, longitude: -110.523435),
        GeoPoint(latitude: 38.913892, longitude: -110.519649),
        GeoPoint(latitude: 38.914553, longitude: -110.515996),
        GeoPoint(latitude: 38.914053, longitude: -110.512064),
        GeoPoint(latitude: 38.913122, longitude: -110.507187),
        GeoPoint(latitude: 38.913731, longitude: -110.504701),
        GeoPoint(latitude: 38.915303, longitude: -110.502541),
        GeoPoint(latitude: 38.917073, longitude: -110.501675),
        GeoPoint(latitude: 38.921179, longitude: -110.500195),
        GeoPoint(latitude: 38.925049, longitude: -110.497307),
        GeoPoint(latitude: 38.928557, longitude: -110.494588),
        GeoPoint(latitude: 38.929902, longitude: -110.492195),
        GeoPoint(latitude: 38.931652, longitude: -110.489412),
        GeoPoint(latitude: 38.933650, longitude: -110.488272),
        GeoPoint(latitude: 38.936469, longitude: -110.486740),
        GeoPoint(latitude: 38.937150, longitude: -110.485936),
        GeoPoint(latitude: 38.937668, longitude: -110.484884),
        GeoPoint(latitude: 38.937995, longitude: -110.483600),
        GeoPoint(latitude: 38.938048, longitude: -110.482378)
    ]

    static var origin: GeoPoint { highway[0] }

    static let driveName = "Shore Road"
    static let driveStartLabel = "West Overlook"
    static let driveEndLabel = "East Mesa"
    static let trackName = "Cedar Circuit"
    static let walkName = "Willow Path"

    /// Mid-run still: 10 minutes in, about 9.3 miles, 42 seconds ahead of the seeded ghost.
    static let driveElapsed: TimeInterval = 10 * 60
    static let driveLiveSpeed = 25.0
    static let driveGhostSpeed = 15_000.0 / (driveElapsed + 42)
    /// Full saved route follows the whole Ghost Rock → Spotted Wolf polyline.
    static var highwayLength: Double { polylineLength(highway) }
    static var driveSeconds: Int { max(1, Int((highwayLength / driveGhostSpeed).rounded())) }

    /// 400 m running track (radius 400 / 2π). Prior best is 90.0 s; the live mid-lap-4
    /// pace is about 0.6 s ahead at halfway. Anchored near I-70 west of Green River,
    /// independent of the swell polyline origin so the 02 Track still stays put.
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
    static let trackCenter = GeoPoint(latitude: 38.999186, longitude: -110.5500)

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

    /// Relative speeds versus `driveGhostSpeed` on eight equal-distance stretches of the
    /// summary drive. Most are faster (ahead / green chips); two are slower (behind).
    static let summarySpeedFactors: [Double] = [1.10, 1.06, 0.90, 1.08, 1.12, 0.94, 1.07, 1.05]

    static func driveEnd() -> GeoPoint { highway.last ?? origin }

    static func drivePoint(elapsed: TimeInterval, speed: Double) -> GeoPoint {
        pointOnHighway(distance: max(0, elapsed * speed))
    }

    static func driveCourse(elapsed: TimeInterval, speed: Double) -> Double {
        courseOnHighway(distance: max(0, elapsed * speed))
    }

    static func driveBreadcrumbs(seconds: Int, speed: Double) -> [BreadcrumbPoint] {
        (0...max(1, seconds)).map { t in
            let distance = min(Double(t) * speed, highwayLength)
            let p = pointOnHighway(distance: distance)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(t), speed: speed, acc: 5)
        }
    }

    /// Live mid-run path, one point per second, ending at `driveElapsed`.
    static func driveLivePoints() -> [BreadcrumbPoint] {
        driveBreadcrumbs(seconds: Int(driveElapsed.rounded()), speed: driveLiveSpeed)
    }

    static func driveFix(index: Int, now: Date) -> LocationFix {
        let elapsed = Double(index)
        let p = drivePoint(elapsed: elapsed, speed: driveLiveSpeed)
        return LocationFix(latitude: p.latitude, longitude: p.longitude, timestamp: now,
                           horizontalAccuracy: 5, speed: driveLiveSpeed,
                           course: driveCourse(elapsed: elapsed, speed: driveLiveSpeed))
    }

    /// Time to cover the whole highway at `summarySpeedFactors`. About 22 minutes,
    /// average ~54 mph, under the fastest stretch.
    static func driveSummaryDuration() -> TimeInterval {
        let n = max(1, summarySpeedFactors.count)
        let slice = highwayLength / Double(n)
        return summarySpeedFactors.reduce(0) { total, factor in
            total + slice / max(1, factor * driveGhostSpeed)
        }
    }

    /// Distance along the highway and instantaneous speed at elapsed time `t`.
    static func summaryDistanceAndSpeed(at t: TimeInterval) -> (distance: Double, speed: Double) {
        let factors = summarySpeedFactors
        let n = max(1, factors.count)
        let slice = highwayLength / Double(n)
        var remaining = max(0, t)
        var distance = 0.0
        var speed = max(1, factors[0] * driveGhostSpeed)
        for (index, factor) in factors.enumerated() {
            speed = max(1, factor * driveGhostSpeed)
            let sliceTime = slice / speed
            if remaining <= sliceTime || index == n - 1 {
                return (min(highwayLength, distance + remaining * speed), speed)
            }
            remaining -= sliceTime
            distance += slice
        }
        return (highwayLength, speed)
    }

    /// A full-highway run whose speed varies by stretch, for the 05 Summary still.
    /// Points are one per second plus the exact end, so `last.t` equals
    /// `driveSummaryDuration()` and the path covers the whole polyline. The previous
    /// step-along-the-line loop broke out at a stretch boundary (`dt <= 1e-6`) after
    /// only three stretches (~8m 25s, ~12 km) while the seed still stored the full
    /// 19.8 mi, which made average speed 141 mph, above the 57 mph top speed.
    static func driveSummaryBreadcrumbs() -> [BreadcrumbPoint] {
        let duration = driveSummaryDuration()
        var points: [BreadcrumbPoint] = []
        var t = 0.0
        while t < duration - 0.5 {
            let state = summaryDistanceAndSpeed(at: t)
            let p = pointOnHighway(distance: state.distance)
            points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: t, speed: state.speed, acc: 5))
            t += 1
        }
        let end = summaryDistanceAndSpeed(at: duration)
        let p = pointOnHighway(distance: highwayLength)
        points.append(BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: duration, speed: end.speed, acc: 5))
        return points
    }

    /// Mid-swell stretch used to frame the 05 summary map so I-70 stays visible
    /// under the trace, instead of fitting all 32 km.
    static func driveSummaryCameraPoints() -> [GeoPoint] {
        let mid = 15_000.0
        let half = 3_500.0
        return stride(from: mid - half, through: mid + half, by: 200).map {
            pointOnHighway(distance: min(highwayLength, max(0, $0)))
        }
    }

    /// Every completed App Store demo session the harness can seed, for consistency checks.
    struct SeededSession {
        var name: String
        var points: [BreadcrumbPoint]
        var duration: TimeInterval
        var distanceMeters: Double
    }

    static func seededHighwayPriors() -> [SeededSession] {
        let length = highwayLength
        let seconds = driveSeconds
        return [0, 20, -8, 30].enumerated().map { i, extra in
            let duration = TimeInterval(seconds + extra)
            let pace = length / duration
            return SeededSession(name: "highway-prior-\(i)",
                                 points: driveBreadcrumbs(seconds: Int(duration.rounded()), speed: pace),
                                 duration: duration,
                                 distanceMeters: length)
        }
    }

    static func seededSummarySession() -> SeededSession {
        SeededSession(name: "summary",
                      points: driveSummaryBreadcrumbs(),
                      duration: driveSummaryDuration(),
                      distanceMeters: highwayLength)
    }

    static func seededTrackPrior() -> SeededSession {
        let speed = trackBestSpeed
        let first = firstCountedLapAt(radius: trackRadius, speed: speed)
        let period = 2 * .pi * trackRadius / speed
        let seconds = Int((first + period).rounded()) + 2
        return SeededSession(name: "track-prior",
                             points: loopBreadcrumbs(center: trackCenter, radius: trackRadius, speed: speed, seconds: seconds),
                             duration: TimeInterval(seconds),
                             distanceMeters: Double(seconds) * speed)
    }

    static func seededWalkPrior() -> SeededSession {
        let speed = walkBestSpeed
        let first = firstCountedLapAt(radius: walkRadius, speed: speed)
        let period = 2 * .pi * walkRadius / speed
        let seconds = Int((first + period).rounded()) + 2
        return SeededSession(name: "walk-prior",
                             points: loopBreadcrumbs(center: walkCenter, radius: walkRadius, speed: speed, seconds: seconds),
                             duration: TimeInterval(seconds),
                             distanceMeters: Double(seconds) * speed)
    }

    /// Sessions seeded for a given App Store scene (and, for `nil`, the live-drive priors only).
    static func seededSessions(for scene: UITestLaunch.AppStoreScene?) -> [SeededSession] {
        var sessions = seededHighwayPriors()
        switch scene {
        case .driveGhost:
            break
        case .trackLive, .walkLap, .plan, .summary, .markers, .history, nil:
            sessions.append(seededSummarySession())
        }
        sessions.append(seededTrackPrior())
        sessions.append(seededWalkPrior())
        return sessions
    }

    /// Off-path distance from `point` to the closest segment of `highway`.
    static func distanceOffHighway(_ point: GeoPoint) -> Double {
        distanceOffPolyline(point, polyline: highway)
    }

    /// Greatest perpendicular distance from the start–end chord of `points`.
    static func straightLineDeviation(_ points: [GeoPoint]) -> Double {
        guard let start = points.first, let end = points.last, points.count >= 3 else { return 0 }
        let chord = start.distance(to: end)
        if chord < 1 { return 0 }
        var maxDev = 0.0
        for p in points {
            let snapped = GeoPoint.closestPoint(onSegmentFrom: start, to: end, target: p)
            maxDev = max(maxDev, snapped.distance)
        }
        return maxDev
    }

    static func polylineLength(_ points: [GeoPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    static func pointOnHighway(distance: Double) -> GeoPoint {
        point(along: highway, distance: distance)
    }

    static func courseOnHighway(distance: Double) -> Double {
        course(along: highway, distance: distance)
    }

    static func point(along points: [GeoPoint], distance: Double) -> GeoPoint {
        guard let first = points.first else { return origin }
        if points.count == 1 || distance <= 0 { return first }
        var remaining = distance
        for (a, b) in zip(points, points.dropFirst()) {
            let len = a.distance(to: b)
            if remaining <= len {
                if len < 1e-6 { return b }
                let f = remaining / len
                return GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f,
                                longitude: a.longitude + (b.longitude - a.longitude) * f)
            }
            remaining -= len
        }
        return points.last ?? first
    }

    static func course(along points: [GeoPoint], distance: Double) -> Double {
        guard points.count >= 2 else { return 90 }
        var remaining = max(0, distance)
        var last = (a: points[0], b: points[1])
        for (a, b) in zip(points, points.dropFirst()) {
            last = (a, b)
            let len = a.distance(to: b)
            if remaining <= len { break }
            remaining -= len
        }
        let en = last.a.eastNorth(to: last.b)
        var course = atan2(en.east, en.north) * 180 / .pi
        if course < 0 { course += 360 }
        return course
    }

    static func distanceOffPolyline(_ point: GeoPoint, polyline: [GeoPoint]) -> Double {
        var best = Double.greatestFiniteMagnitude
        for (a, b) in zip(polyline, polyline.dropFirst()) {
            let snapped = GeoPoint.closestPoint(onSegmentFrom: a, to: b, target: point)
            best = min(best, snapped.distance)
        }
        return best.isFinite ? best : 0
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

    /// A Police cluster just east of the mid-swell markers, used to seed a visible
    /// recurring pattern (2+ of the last 4 same weekdays, around the same time).
    static func patternPoint() -> GeoPoint {
        pointOnHighway(distance: 9_000)
    }

    /// Past same-weekday reports at `patternPoint`, excluding today (SightingAnalyzer
    /// lookback starts at yesterday). Three of the last four weekdays, at today's
    /// time of day, so a pattern appears whenever the still is captured.
    static func patternSightings(now: Date, calendar: Calendar = .current) -> [SightingRecord] {
        let analyzer = SightingAnalyzer(calendar: calendar)
        let weekday = calendar.component(.weekday, from: now)
        let days = analyzer.pastOccurrences(of: weekday, count: 4, before: now)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let point = patternPoint()
        return days.prefix(3).compactMap { day in
            var comps = calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            guard let stamp = calendar.date(from: comps) else { return nil }
            return SightingRecord(location: point, timestamp: stamp, tag: .police, isPinned: false)
        }
    }
}

#endif
