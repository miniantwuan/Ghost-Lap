import Foundation

/// Pre-trigger GPS kept while the app is open and no session is running, so an auto-start can
/// begin the path where the car actually started moving, not at the start-circle exit (~250 m
/// later). Pure Foundation so Linux tests can drive it.
///
/// Fixes are only stored if they already pass `StartPathGate` at the moment they arrive (20 m
/// accuracy, not more than 2 s old). That keeps a stale cached driveway fix out of the path.
/// On trigger, parked points from before motion began are dropped; only the moving stretch is
/// kept, and each kept fix must still pass `StartPathGate` relative to the motion start (the
/// 50 m fallback after 8 s is allowed, same as a manual start).
enum AutoStartBackfill {
    /// How far back from the trigger we may look for the start of motion (seconds).
    static let windowSeconds: TimeInterval = 180
    /// A fix at or above this Doppler or implied speed (m/s, about 4.5 mph) counts as moving.
    static let motionSpeed: Double = 2
    /// A point this far from the parked cluster (meters) has left the driveway.
    static let motionMeters: Double = 20
    static let maxCount: Int = 360

    struct Result: Equatable {
        /// Official session start: the first kept (moving) fix.
        var startedAt: Date
        /// Chronological good fixes from motion start through the trigger, original timestamps.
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

    /// Build the opening path from a buffer snapshot. `triggerTime` is when the start circle
    /// was left (or "now" on a geofence exit with no interpolated crossing).
    /// Returns nil when nothing usable was buffered, so the caller can fall back.
    static func path(from buffer: [FixSample], triggerTime: Date) -> Result? {
        let candidates = buffer.filter { $0.timestamp <= triggerTime + 0.5 }
        guard !candidates.isEmpty else { return nil }
        guard let motionIndex = firstMotionIndex(in: candidates) else { return nil }
        let motionStart = candidates[motionIndex].timestamp
        var kept: [FixSample] = []
        for fix in candidates[motionIndex...] {
            // Judge freshness as of the fix itself, not wall-clock now (these samples are already
            // in the past at trigger time). Accuracy still follows StartPathGate, including the
            // 50 m fallback after 8 s of trying to start.
            if StartPathGate.accepts(accuracy: fix.horizontalAccuracy,
                                     timestamp: fix.timestamp,
                                     sessionStart: motionStart,
                                     now: fix.timestamp) {
                kept.append(fix)
            }
        }
        guard let first = kept.first else { return nil }
        return Result(startedAt: first.timestamp, points: kept)
    }

    /// Breadcrumbs rebased so the first kept fix is `t = 0`.
    static func breadcrumbs(from result: Result) -> [BreadcrumbPoint] {
        result.points.map { fix in
            BreadcrumbPoint(lat: fix.point.latitude, lon: fix.point.longitude,
                            t: max(0, fix.timestamp.timeIntervalSince(result.startedAt)),
                            speed: fix.speed,
                            acc: fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil)
        }
    }

    /// Index of the first fix that has left the initial parked cluster. `0` if the buffer is
    /// already moving (do not invent a start after the fact). `nil` if every fix stayed put:
    /// parked points must not be backfilled, and the caller should fall back.
    static func firstMotionIndex(in fixes: [FixSample]) -> Int? {
        guard let first = fixes.first else { return nil }
        if (first.speed ?? 0) >= motionSpeed { return 0 }
        var cluster: [GeoPoint] = [first.point]
        for i in 1..<fixes.count {
            let fix = fixes[i]
            let center = GeoPoint.centroid(of: cluster) ?? first.point
            let speed = fix.speed ?? 0
            if center.distance(to: fix.point) <= motionMeters, speed < motionSpeed {
                cluster.append(fix.point)
            } else {
                return i
            }
        }
        return nil
    }
}
