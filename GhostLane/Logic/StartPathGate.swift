import Foundation

/// Whether a GPS fix is good enough to be the first point of a session's path.
///
/// The first location the phone already has when the user taps Start is often a cached or
/// still-settling fix (tens of meters off, sometimes a few seconds old). Seeding the track with
/// that point draws a straight cut across yards until a real fix arrives. This gate drops those
/// opening fixes until accuracy settles. It never map-matches to roads; everything stays on the phone.
///
/// After `settleSeconds` with no accepted start fix (a garage, a tree cover), a weaker but still
/// valid fix is allowed so the path is not left empty. Once the first point is on the track,
/// `FixFilter` takes over.
enum StartPathGate {
    /// Horizontal accuracy (meters) at or under which a start fix is trusted.
    static let maxAccuracy: Double = 20
    /// A fix older than this, relative to `now` or to the session start, is treated as cached.
    static let maxAgeSeconds: TimeInterval = 2
    /// After this many seconds from the session start, accept a weaker (still valid) fix so a
    /// start under poor sky is not lost.
    static let settleSeconds: TimeInterval = 8

    /// Whether this fix may be the first point of the path.
    /// - Parameters:
    ///   - accuracy: CoreLocation `horizontalAccuracy` (negative = invalid).
    ///   - timestamp: the fix's own time.
    ///   - sessionStart: when the user started the session (the clock is already running).
    ///   - now: the evaluation time (usually "now").
    static func accepts(accuracy: Double, timestamp: Date, sessionStart: Date, now: Date) -> Bool {
        guard accuracy.isFinite, accuracy >= 0 else { return false }
        if now.timeIntervalSince(timestamp) > maxAgeSeconds { return false }
        if sessionStart.timeIntervalSince(timestamp) > maxAgeSeconds { return false }
        let waited = now.timeIntervalSince(sessionStart)
        if waited >= settleSeconds {
            return accuracy <= FixFilter.maxFallbackAccuracy
        }
        return accuracy <= maxAccuracy
    }

    static func accepts(_ fix: FixSample, sessionStart: Date, now: Date) -> Bool {
        accepts(accuracy: fix.horizontalAccuracy, timestamp: fix.timestamp, sessionStart: sessionStart, now: now)
    }
}
