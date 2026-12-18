import Foundation

/// Pre-trigger GPS kept while the app is open and no session is running, so an auto-start can
/// find the exact moment the car left the start circle and keep the fixes it already saw past
/// the line. Pure Foundation so Linux tests can drive it.
///
/// Fixes are only stored if they already pass `StartPathGate` at the moment they arrive (20 m
/// accuracy, not more than 2 s old). That keeps a stale cached driveway fix out of the path.
/// On trigger, the run starts at the last start-circle exit (`lastExit`), and only fixes after
/// it are kept (`path(from:exitPoint:exitTime:)`).
enum AutoStartBackfill {
    /// How far back from the trigger the buffer keeps fixes (seconds).
    static let windowSeconds: TimeInterval = 180
    static let maxCount: Int = 360

    struct Result: Equatable {
        /// Official session start: the moment the path left the start circle.
        var startedAt: Date
        /// The exit point, then chronological good fixes after it through the trigger, original timestamps.
        var points: [FixSample]
    }

    /// Ring buffer of recent, already-gated fixes. Filled only while the app is open and idle.
    struct Buffer: Equatable {
        private(set) var fixes: [FixSample] = []

        /// Store a fix that is fresh and accurate at `now`. Stale or inaccurate samples are ignored.
        mutating func append(_ fix: FixSample, now: Date) {
            guard StartPathGate.accepts(accuracy: fix.horizontalAccuracy,
                                        timestamp: fix.timestamp,
                                        sessionStart: fix.timestamp,
                                        now: now) else { return }
            if let last = fixes.last, fix.timestamp <= last.timestamp { return }
            fixes.append(fix)
            let cutoff = now.addingTimeInterval(-windowSeconds)
            if let i = fixes.firstIndex(where: { $0.timestamp >= cutoff }) {
                if i > 0 { fixes.removeFirst(i) }
            } else {
                fixes.removeAll()
            }
            if fixes.count > maxCount {
                fixes.removeFirst(fixes.count - maxCount)
            }
        }

        mutating func removeAll() { fixes = [] }

        var snapshot: [FixSample] { fixes }
    }

    /// Where the path last left the start circle (radius `radius` around `center`), along the buffered fixes and
    /// any newer accepted fixes, merged oldest first. This is the official start of an auto-started run: the clock
    /// begins at the circle edge, never at the first sign of motion inside the circle.
    static func lastExit(buffer: [FixSample], recent: [(point: GeoPoint, time: Date)],
                         center: GeoPoint, radius: Double) -> CrossingInterpolator.TimedCrossing? {
        var merged = buffer.map { (point: $0.point, time: $0.timestamp) }
        for fix in recent where !merged.contains(where: { $0.time == fix.time }) {
            merged.append(fix)
        }
        merged.sort { $0.time < $1.time }
        return CrossingInterpolator.lastCircleExit(along: merged, center: center, radius: radius)
    }

    /// The opening path of an auto-started run: the start-circle exit as `t = 0`, then the buffered good fixes
    /// that came after it (the confirming fixes past the line), so they are not lost. Nothing from inside the
    /// circle is kept and the official start is the exit time, however long the app was open before it.
    ///
    /// Before Dec 18 2026 the start was moved back to the first buffered fix that looked like motion (up to
    /// 180 s earlier). GPS drift while parked, or walking to the car, counted as motion, so the clock picked up
    /// extra time that grew with how long the app had been open.
    static func path(from buffer: [FixSample], exitPoint: GeoPoint, exitTime: Date,
                     exitSpeed: Double? = nil) -> Result {
        var after: [FixSample] = []
        for fix in buffer where fix.timestamp > exitTime {
            // Judge freshness as of the fix itself (these samples are already in the past at trigger time).
            if StartPathGate.accepts(accuracy: fix.horizontalAccuracy,
                                     timestamp: fix.timestamp,
                                     sessionStart: exitTime,
                                     now: fix.timestamp) {
                after.append(fix)
            }
        }
        // The exit is interpolated between two fixes; it takes the accuracy of the next kept one.
        let start = FixSample(point: exitPoint, timestamp: exitTime,
                              horizontalAccuracy: after.first?.horizontalAccuracy ?? -1,
                              speed: exitSpeed ?? after.first?.speed)
        let kept = [start] + after
        return Result(startedAt: exitTime, points: kept)
    }

    /// Breadcrumbs rebased so the exit is `t = 0`.
    static func breadcrumbs(from result: Result) -> [BreadcrumbPoint] {
        result.points.map { fix in
            BreadcrumbPoint(lat: fix.point.latitude, lon: fix.point.longitude,
                            t: max(0, fix.timestamp.timeIntervalSince(result.startedAt)),
                            speed: fix.speed,
                            acc: fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil)
        }
    }
}
