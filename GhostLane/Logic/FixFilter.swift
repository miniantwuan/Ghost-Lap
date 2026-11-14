import Foundation

/// One GPS fix as plain values (no CLLocation), so the filter builds and is tested on Linux.
struct FixSample: Equatable {
    var point: GeoPoint
    var timestamp: Date
    /// CoreLocation `horizontalAccuracy` in meters (negative = invalid).
    var horizontalAccuracy: Double
    /// Doppler speed in m/s when CoreLocation marks it valid (`speedAccuracy >= 0` and `speed >= 0`), else nil.
    var speed: Double?

    init(point: GeoPoint, timestamp: Date, horizontalAccuracy: Double, speed: Double? = nil) {
        self.point = point
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
        self.speed = speed
    }

    /// The Doppler speed if CoreLocation says it is valid, else nil.
    static func validSpeed(speed: Double, speedAccuracy: Double) -> Double? {
        guard speed.isFinite, speed >= 0, speedAccuracy.isFinite, speedAccuracy >= 0 else { return nil }
        return speed
    }
}

/// Fix-quality gate for the drive track and all crossing times. Pure Foundation, value inputs.
///
/// Rules, in order:
/// 1. `horizontalAccuracy < 0` (invalid) or `> 50 m`: rejected.
/// 2. Stale or cached: timestamp more than 2 s older than `now`, or not newer than the last accepted fix.
/// 3. Accuracy 25–50 m is accepted only as a fallback, when no fix of 25 m or better has been
///    accepted for 3 s (by fix time), so tunnels and urban canyons do not leave gaps. Once a good
///    fix arrives, the fallback is closed again for 3 s.
/// 4. Teleports: implied speed above 75 m/s against the last accepted fix. The two fixes'
///    accuracies are subtracted from the jump first (noise allowance), so two honest 25 m fixes
///    one second apart cannot look like a teleport.
/// 5. Acceleration above 12 m/s² against the last accepted fix, judged from the Doppler speeds
///    when both fixes have one. Speeds implied from positions are too noisy at 1 Hz (3–5 m of noise
///    is already ±5 m/s² of phantom acceleration), so without Doppler only rule 4 applies.
///
/// Recovery: rules 4 and 5 compare against the last accepted fix, so one bad accepted fix could
/// otherwise reject every good fix after it. After 3 consecutive motion rejections, or when the next
/// fix is more than 10 s after the last accepted one, the next fix that passes rules 1–3 is accepted
/// as a new anchor without the motion tests (`reanchored == true`). At most 3 good fixes are lost.
struct FixFilter: Equatable {
    enum Rejection: Equatable {
        case invalidAccuracy
        case inaccurate
        case stale
        case notNewer
        case fallbackNotNeeded
        case teleport
        case acceleration
    }

    enum Decision: Equatable {
        case accepted(reanchored: Bool)
        case rejected(Rejection)

        var isAccepted: Bool {
            if case .accepted = self { return true }
            return false
        }
    }

    static let maxGoodAccuracy: Double = 25
    static let maxFallbackAccuracy: Double = 50
    static let fallbackAfterSeconds: Double = 3
    static let maxAgeSeconds: Double = 2
    static let maxImpliedSpeed: Double = 75
    static let maxAcceleration: Double = 12
    static let reanchorAfterRejections: Int = 3
    static let reanchorAfterGapSeconds: Double = 10

    private(set) var lastAccepted: FixSample?
    private(set) var lastGoodAt: Date?
    private(set) var consecutiveMotionRejections: Int = 0

    init() {}

    mutating func reset() { self = FixFilter() }

    mutating func evaluate(_ fix: FixSample, now: Date) -> Decision {
        let acc = fix.horizontalAccuracy
        guard acc.isFinite, acc >= 0 else { return .rejected(.invalidAccuracy) }
        guard acc <= Self.maxFallbackAccuracy else { return .rejected(.inaccurate) }
        if now.timeIntervalSince(fix.timestamp) > Self.maxAgeSeconds { return .rejected(.stale) }
        if let last = lastAccepted, fix.timestamp <= last.timestamp { return .rejected(.notNewer) }
        if acc > Self.maxGoodAccuracy, let good = lastGoodAt,
           fix.timestamp.timeIntervalSince(good) < Self.fallbackAfterSeconds {
            return .rejected(.fallbackNotNeeded)
        }

        var reanchored = false
        if let last = lastAccepted {
            let dt = fix.timestamp.timeIntervalSince(last.timestamp)
            if dt > Self.reanchorAfterGapSeconds || consecutiveMotionRejections >= Self.reanchorAfterRejections {
                reanchored = true
            } else if let why = Self.motionRejection(from: last, to: fix, dt: dt) {
                consecutiveMotionRejections += 1
                return .rejected(why)
            }
        }

        consecutiveMotionRejections = 0
        lastAccepted = fix
        if acc <= Self.maxGoodAccuracy { lastGoodAt = fix.timestamp }
        return .accepted(reanchored: reanchored)
    }

    /// Rules 4 and 5 for a positive `dt`.
    static func motionRejection(from a: FixSample, to b: FixSample, dt: Double) -> Rejection? {
        guard dt > 0 else { return .notNewer }
        let jump = a.point.distance(to: b.point)
        let allowance = max(0, a.horizontalAccuracy) + max(0, b.horizontalAccuracy)
        if max(0, jump - allowance) / dt > maxImpliedSpeed { return .teleport }
        if let v0 = a.speed, let v1 = b.speed, abs(v1 - v0) / dt > maxAcceleration { return .acceleration }
        return nil
    }
}
