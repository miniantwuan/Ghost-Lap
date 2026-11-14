import Foundation

/// How a run was done. Routes are shared by every mode, but the ghost, best times, stats, charts, Plan predictions,
/// segments and stretch rankings only ever compare runs of the SAME mode (see `countsTowardGhost` / `matches`).
/// Stored on `Drive.activityRaw`: `nil` (every run before schema V5) and any unknown value mean `.drive`.
/// Pure Foundation (unit tested). See docs/modes.md.
enum ActivityMode: String, CaseIterable, Identifiable, Codable {
    case drive
    case walk
    case run
    /// Shown greyed out with "Soon" in the picker. Not selectable yet.
    case track

    var id: String { rawValue }

    /// `nil` or an unknown raw value maps to `.drive`.
    init(raw: String?) {
        self = raw.flatMap(ActivityMode.init(rawValue:)) ?? .drive
    }

    /// The value stored on `Drive.activityRaw`: `nil` for a drive (identical to every pre-V5 run), else the raw value.
    var storedRaw: String? {
        self == .drive ? nil : rawValue
    }

    /// UserDefaults / `@AppStorage` key of the mode the Drive button starts.
    static let storageKey = "activityMode"

    /// The mode the Drive button starts, from a stored raw value (unknown or not selectable = drive).
    static func selected(raw: String?) -> ActivityMode {
        let mode = ActivityMode(raw: raw)
        return mode.isSelectable ? mode : .drive
    }

    var isOnFoot: Bool { self == .walk || self == .run }

    /// Every mode is selectable (Track since 6.0: phone-only track mode).
    var isSelectable: Bool { true }

    var isTrack: Bool { self == .track }

    var title: String {
        switch self {
        case .drive: return "Drive"
        case .walk: return "Walk"
        case .run: return "Run"
        case .track: return "Track"
        }
    }

    /// SF Symbol (all exist on iOS 17).
    var systemImage: String {
        switch self {
        case .drive: return "car.fill"
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .track: return "flag.checkered"
        }
    }

    /// "drive"/"drives", "walk"/"walks", "run"/"runs", for counts.
    func noun(count: Int) -> String {
        let one: String
        switch self {
        case .drive: one = "drive"
        case .walk: one = "walk"
        case .run: one = "run"
        case .track: one = "session"
        }
        return count == 1 ? one : one + "s"
    }

    // MARK: The shared predicate

    /// True when a stored run (`activityRaw`) belongs to `mode`.
    static func matches(_ activityRaw: String?, _ mode: ActivityMode) -> Bool {
        ActivityMode(raw: activityRaw) == mode
    }

    /// THE predicate for "does this run count toward the ghost / best / stats / predictions of `mode`":
    /// same mode AND the existing rule (`AlternateRoutes.countsTowardGhost`: counted and on the usual path).
    /// Every place that picks a ghost or best, or aggregates runs, goes through this (or `matches` where it
    /// previously used only the alternate-route exclusion).
    static func countsTowardGhost(eligible: Bool, groupId: UUID?, activityRaw: String?, mode: ActivityMode) -> Bool {
        matches(activityRaw, mode) && AlternateRoutes.countsTowardGhost(eligible: eligible, groupId: groupId)
    }

    // MARK: Tuning (docs/modes.md)

    /// Fix-filter motion limits: on foot 12 m/s teleport and 2 m/s² acceleration.
    var fixProfile: FixFilter.MotionProfile {
        switch self {
        case .walk, .run: return .onFoot
        case .track: return .track
        case .drive: return .drive
        }
    }

    /// Kalman process noise: on foot 0.5 m/s² instead of 2.
    var kalmanProfile: KalmanTrack.Profile {
        switch self {
        case .walk, .run: return .onFoot
        case .track: return .track
        case .drive: return .drive
        }
    }

    /// Minimum movement (m) between stored breadcrumbs. 20 m for a car (unchanged); 5 m on foot, where 20 m is
    /// 15 s of walking and would starve crossings, splits and auto-pause of points.
    /// Track: 2 m, so every 1 Hz fix at speed is kept for line crossings (only standing still in the pits is thinned).
    var breadcrumbSpacing: Double {
        switch self {
        case .walk, .run: return 5
        case .track: return 2
        case .drive: return 20
        }
    }

    /// Drop-a-marker button and spoken police/marker warnings: drive only (off on foot and on a track).
    var allowsMarkers: Bool { self == .drive }

    /// Speeds shown as pace (min/mi) instead of mph.
    var showsPace: Bool { isOnFoot }

    /// The drive rules for this mode. Only the no-history time cap changes on foot: it assumes 1 m/s instead of a
    /// car's 5 m/s, so a long first walk is not cancelled as overdue.
    var policy: DrivePolicy {
        var p = DrivePolicy()
        if isOnFoot { p.noHistorySpeed = 1 }
        return p
    }
}

// MARK: - Pace

/// Pace (minutes per mile) for walks and runs. Pure, unit tested.
enum PaceFormat {
    static let metersPerMile = 1_609.344
    /// Slower than this (m/s) has no meaningful pace (it is the auto-pause threshold, about 53:38 /mi),
    /// so a stopped runner shows "—" instead of a pace of hours or infinity.
    static let minSpeed: Double = AutoPause.stopSpeed

    /// Seconds per mile, or nil for nil, non-finite, negative, or slower-than-`minSpeed` speeds.
    static func secondsPerMile(metersPerSecond mps: Double?) -> Double? {
        guard let mps, mps.isFinite, mps >= minSpeed else { return nil }
        return metersPerMile / mps
    }

    /// "m:ss". Whole seconds are rounded first, so 11:59.5 becomes "12:00", never "11:60".
    static func clock(secondsPerMile: Double) -> String {
        guard secondsPerMile.isFinite, secondsPerMile >= 0 else { return "—" }
        let total = Int(secondsPerMile.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// "12:05 /mi", or "—" when there is no meaningful pace.
    static func string(metersPerSecond mps: Double?) -> String {
        guard let spm = secondsPerMile(metersPerSecond: mps) else { return "—" }
        return clock(secondsPerMile: spm) + " /mi"
    }

    static func string(mph: Double) -> String {
        string(metersPerSecond: mph.isFinite ? SpeedHeatmap.metersPerSecond(fromMph: mph) : nil)
    }

    /// VoiceOver: "12 minutes 5 seconds per mile", or "no pace".
    static func spoken(metersPerSecond mps: Double?) -> String {
        guard let spm = secondsPerMile(metersPerSecond: mps) else { return "no pace" }
        let total = Int(spm.rounded())
        let m = total / 60, s = total % 60
        let minutes = "\(m) minute\(m == 1 ? "" : "s")"
        return s == 0 ? "\(minutes) per mile" : "\(minutes) \(s) second\(s == 1 ? "" : "s") per mile"
    }
}

/// Speed text by mode: mph for a drive (unchanged), pace on foot.
enum SpeedDisplay {
    static func string(metersPerSecond mps: Double?, mode: ActivityMode) -> String {
        mode.showsPace ? PaceFormat.string(metersPerSecond: mps) : DriveTrack.speedString(metersPerSecond: mps)
    }

    static func averageTitle(_ mode: ActivityMode) -> String { mode.showsPace ? "Avg pace" : "Average" }
    static func topTitle(_ mode: ActivityMode) -> String { mode.showsPace ? "Best pace" : "Top speed" }

    /// The heat-map legend in this mode's units. The color ramp itself is unchanged (it is driven by speed),
    /// so the fast end stays the fast end: on foot the right label is simply the quickest pace.
    /// A slow end below `PaceFormat.minSpeed` reads "Stopped" (no infinite or absurd pace).
    static func legend(_ legend: HeatmapLegend, mode: ActivityMode) -> HeatmapLegend {
        guard mode.showsPace else { return legend }
        func clock(_ mph: Double) -> String? {
            let mps = mph.isFinite ? SpeedHeatmap.metersPerSecond(fromMph: mph) : nil
            return PaceFormat.secondsPerMile(metersPerSecond: mps).map { PaceFormat.clock(secondsPerMile: $0) }
        }
        let low = clock(legend.lowMph), mid = clock(legend.midMph), high = clock(legend.highMph)
        var out = legend
        out.lowLabel = low.map { $0 + " /mi" } ?? "Stopped"
        out.highLabel = high.map { $0 + " /mi" } ?? "Stopped"
        out.midLabel = mid ?? ""
        out.showsMid = legend.showsMid && mid != nil && mid != low && mid != high
        return out
    }
}

// MARK: - Auto-pause

/// Auto-pause for walks and runs: standing still is excluded from MOVING time (used for the average pace).
/// The official run time (`Drive.duration`, what the ghost and bests compare) stays start-to-finish, as for drives.
///
/// Speed is the implied speed between consecutive track points (on foot they are stored every 5 m of movement), so
/// a stop shows up as one long, slow segment even though no new points arrive while standing.
/// - A pause starts when the speed has stayed under `stopSpeed` (0.5 m/s) for `stopSeconds` (5 s); the pause is
///   counted from the moment the speed first dropped, so those 5 s are excluded too.
/// - It ends when the speed goes above `resumeSpeed` (0.8 m/s, hysteresis); the moving segment that ends it
///   counts as moving from its start. Speeds between 0.5 and 0.8 m/s keep the current state.
/// Pure, unit tested.
enum AutoPause {
    static let stopSpeed: Double = 0.5
    static let stopSeconds: Double = 5
    static let resumeSpeed: Double = 0.8

    /// One sample: seconds since the start and a position.
    struct Sample: Equatable {
        var t: Double
        var point: GeoPoint
    }

    /// Paused stretches, as (start, end) seconds since the start, in order and non-overlapping, and whether the
    /// last one is still open at the last sample (it then ends at that sample).
    static func evaluate(_ samples: [Sample]) -> (pauses: [DrivePause], pausedAtEnd: Bool) {
        var result: [DrivePause] = []
        var paused = false
        var pauseStart = 0.0
        var belowSince: Double?
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.t - a.t
            guard dt > 0, dt.isFinite else { continue }
            let speed = a.point.distance(to: b.point) / dt
            guard speed.isFinite else { continue }
            if paused {
                if speed > resumeSpeed {
                    if a.t > pauseStart { result.append(DrivePause(start: pauseStart, end: a.t)) }
                    paused = false
                    belowSince = nil
                }
            } else if speed < stopSpeed {
                let since = belowSince ?? a.t
                belowSince = since
                if b.t - since >= stopSeconds {
                    paused = true
                    pauseStart = since
                }
            } else {
                belowSince = nil
            }
        }
        if paused, let last = samples.last, last.t > pauseStart {
            result.append(DrivePause(start: pauseStart, end: last.t))
        }
        return (result, paused)
    }

    static func intervals(_ samples: [Sample]) -> [DrivePause] {
        evaluate(samples).pauses
    }

    static func intervals(points: [BreadcrumbPoint]) -> [DrivePause] {
        intervals(points.map { Sample(t: $0.t, point: $0.geo) })
    }

    /// `total` seconds minus the paused time inside 0...total. Never negative.
    static func movingTime(total: Double, pauses: [DrivePause]) -> Double {
        guard total.isFinite, total > 0 else { return 0 }
        let paused = pauses.reduce(0.0) { sum, p in
            let s = max(0, p.start), e = min(total, p.end)
            return sum + max(0, e - s)
        }
        return max(0, total - paused)
    }

    /// Average pace speed (m/s) over moving time, or nil when there is no moving time.
    static func averageSpeed(distanceMeters: Double, movingSeconds: Double) -> Double? {
        guard distanceMeters.isFinite, distanceMeters > 0, movingSeconds.isFinite, movingSeconds > 0 else { return nil }
        return distanceMeters / movingSeconds
    }
}

// MARK: - Picker hit test

/// Which chip a finger is over while sliding across the long-press mode chips. Pure, unit tested.
enum ModePickerHitTest {
    /// Extra touch slop around each chip (points).
    static let slop: CGFloat = 6

    /// The selectable mode whose chip frame (plus `slop`) contains `point`, or nil (lifting there cancels).
    /// Track is never returned: it is shown greyed out with "Soon".
    static func mode(at point: CGPoint, frames: [ActivityMode: CGRect]) -> ActivityMode? {
        ActivityMode.allCases.first { mode in
            guard mode.isSelectable, let frame = frames[mode], !frame.isNull, !frame.isEmpty else { return false }
            return frame.insetBy(dx: -slop, dy: -slop).contains(point)
        }
    }
}

// MARK: - Live on-foot captions

/// Captions for the live screen during a walk or run: auto-pause state, moving time and average pace.
/// `nil` for a drive (and while waiting for the start), so the drive screen is exactly as before. Pure, unit tested.
struct OnFootLive: Equatable {
    var movingSeconds: Double
    var paused: Bool
    /// Average speed over moving time (m/s), nil before any movement.
    var averageSpeed: Double?

    init?(state: ActiveDriveState, elapsed: Double) {
        guard state.mode.isOnFoot, !state.waitingForStart else { return nil }
        let result = AutoPause.evaluate(state.autoPauseSamples)
        var pauses = result.pauses
        // An open pause lasts until now, not just until the last fix.
        if result.pausedAtEnd, var last = pauses.popLast() {
            last.end = max(last.end, elapsed)
            pauses.append(last)
        }
        movingSeconds = AutoPause.movingTime(total: elapsed, pauses: pauses)
        paused = result.pausedAtEnd
        averageSpeed = AutoPause.averageSpeed(distanceMeters: state.smoothedDistanceMeters, movingSeconds: movingSeconds)
    }

    var elapsedCaption: String {
        paused ? "Auto-paused" : "Moving \(TimeUtils.stopwatchString(movingSeconds))"
    }

    var elapsedSpoken: String {
        paused ? "auto-paused" : "moving \(TimeUtils.durationString(movingSeconds))"
    }

    var paceCaption: String {
        PaceFormat.string(metersPerSecond: averageSpeed) + " avg"
    }

    var paceSpoken: String {
        PaceFormat.spoken(metersPerSecond: averageSpeed)
    }
}

// MARK: - History filter

/// History's mode filter. "All" lists every run; its stats, chart and paths use the selected mode, because stats
/// never mix modes. Pure, unit tested.
enum HistoryModeFilter: String, CaseIterable, Identifiable {
    case all, drive, walk, run, track

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .drive: return "Drive"
        case .walk: return "Walk"
        case .run: return "Run"
        case .track: return "Track"
        }
    }

    /// The single mode this filter shows, nil for All.
    var mode: ActivityMode? {
        switch self {
        case .all: return nil
        case .drive: return .drive
        case .walk: return .walk
        case .run: return .run
        case .track: return .track
        }
    }

    func includes(_ activityRaw: String?) -> Bool {
        guard let mode else { return true }
        return ActivityMode.matches(activityRaw, mode)
    }

    /// The mode whose stats are shown: the filter's, or the selected mode for All.
    func statsMode(selected: ActivityMode) -> ActivityMode {
        mode ?? selected
    }
}

// MARK: - Mode filtering of a route's runs

/// What the mode filter needs from a stored run. The SwiftData `Drive` conforms (Models/Drive.swift); tests use a
/// plain struct, so the exact selection the app uses is unit tested on Linux.
protocol ModeRun {
    var duration: Double { get }
    var ghostEligible: Bool { get }
    var alternateGroupId: UUID? { get }
    var activityRaw: String? { get }
    var record: DriveRecord { get }
    /// Track mode: the session's laps (JSON `[Lap]`), nil for every other run.
    var lapData: Data? { get }
}

extension ModeRun {
    var lapData: Data? { nil }
}

/// The ghost / best / stats / prediction inputs of a route for ONE mode. `SavedRoute` delegates here.
enum ModeFiltering {
    /// Runs of `mode` (`ActivityMode.matches`).
    static func runs<T: ModeRun>(_ runs: [T], mode: ActivityMode) -> [T] {
        runs.filter { ActivityMode.matches($0.activityRaw, mode) }
    }

    /// Runs of `mode` on the usual path (counted or not).
    static func usualPath<T: ModeRun>(_ runs: [T], mode: ActivityMode) -> [T] {
        self.runs(runs, mode: mode).filter { $0.alternateGroupId == nil }
    }

    /// The quickest run that counts toward `mode`'s ghost (`ActivityMode.countsTowardGhost`).
    /// Track: the session holding the best lap on this track (laps compare only within track mode).
    static func ghost<T: ModeRun>(_ runs: [T], mode: ActivityMode) -> T? {
        if mode == .track { return bestTrackLap(runs)?.run }
        return runs.filter {
            ActivityMode.countsTowardGhost(eligible: $0.ghostEligible, groupId: $0.alternateGroupId,
                                           activityRaw: $0.activityRaw, mode: mode)
        }.min(by: { $0.duration < $1.duration })
    }

    /// Clean usual-path runs of `mode`: predictions, typical time.
    /// Track: one record per counted lap (id = its session).
    static func records<T: ModeRun>(_ runs: [T], mode: ActivityMode) -> [DriveRecord] {
        if mode == .track { return lapRecords(runs) }
        return DriveRecord.countable(usualPath(runs, mode: mode).map(\.record))
    }

    /// Best / average / worst of `mode`'s usual-path runs.
    /// Track: best / average / worst LAP, `bestID` = the session with the best lap.
    static func stats<T: ModeRun>(_ runs: [T], mode: ActivityMode) -> RouteStats? {
        if mode == .track { return RouteStats(drives: lapRecords(runs)) }
        return RouteStats(drives: usualPath(runs, mode: mode).map(\.record))
    }
}
