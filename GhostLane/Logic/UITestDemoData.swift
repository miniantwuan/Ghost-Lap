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

    static func isDemo(_ arguments: [String]) -> Bool { arguments.contains(demoArgument) }
    static func wantsFreeDrive(_ arguments: [String]) -> Bool { isDemo(arguments) && arguments.contains(freeDriveArgument) }
    static func wantsModePicker(_ arguments: [String]) -> Bool { arguments.contains(showModePickerArgument) }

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
#endif


