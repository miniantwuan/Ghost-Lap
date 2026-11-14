import Foundation

/// Constant-velocity Kalman filter for the drawn path and the distance readout.
/// Pure Foundation. Works in a local east/north tangent plane (meters) around an origin that
/// starts at the first fix and is moved to the current estimate every 2 km, so the flat-plane
/// approximation stays exact enough on long drives. East and north are filtered as two
/// independent position/velocity pairs; measurement noise is `horizontalAccuracy`² (at least 1 m).
struct KalmanTrack: Equatable {
    struct Estimate: Equatable {
        var point: GeoPoint
        var velocityEast: Double
        var velocityNorth: Double
        var speed: Double { (velocityEast * velocityEast + velocityNorth * velocityNorth).squareRoot() }
    }

    /// Standard deviation of the unmodelled acceleration (m/s²). Cars rarely exceed this for long.
    static let accelerationNoise: Double = 2
    /// Initial velocity uncertainty (m/s, 1σ) when no Doppler velocity seeds the filter.
    static let initialVelocitySigma: Double = 10
    /// A longer gap than this between fixes restarts the filter at the new fix.
    static let resetGapSeconds: Double = 10
    /// Re-center the tangent plane when the estimate is this far from the origin.
    static let recenterMeters: Double = 2_000

    private struct Axis: Equatable {
        var p: Double
        var v: Double
        var pp: Double
        var pv: Double
        var vv: Double

        mutating func predict(dt: Double, q: Double) {
            p += v * dt
            let dt2 = dt * dt
            pp += 2 * dt * pv + dt2 * vv + q * dt2 * dt2 / 4
            pv += dt * vv + q * dt2 * dt / 2
            vv += q * dt2
        }

        mutating func update(z: Double, r: Double) {
            let s = pp + r
            guard s > 0 else { return }
            let k0 = pp / s
            let k1 = pv / s
            let innovation = z - p
            p += k0 * innovation
            v += k1 * innovation
            let oldPP = pp, oldPV = pv
            pp = (1 - k0) * oldPP
            pv = (1 - k0) * oldPV
            vv -= k1 * oldPV
        }
    }

    private var origin: GeoPoint?
    private var east = Axis(p: 0, v: 0, pp: 0, pv: 0, vv: 0)
    private var north = Axis(p: 0, v: 0, pp: 0, pv: 0, vv: 0)
    private var lastTime: Date?

    init() {}

    var isStarted: Bool { origin != nil }

    mutating func reset() { self = KalmanTrack() }

    /// Feed one accepted fix. `velocity` (east, north in m/s), when known from Doppler speed and
    /// course, seeds the velocity on (re)start so the first estimates do not lag.
    mutating func update(point: GeoPoint, accuracy: Double, time: Date,
                         velocity: (east: Double, north: Double)? = nil) -> Estimate {
        let r = pow(max(1, accuracy.isFinite ? accuracy : 1), 2)
        let dt = lastTime.map { time.timeIntervalSince($0) } ?? -1
        guard let origin, dt > 0, dt <= Self.resetGapSeconds else {
            start(at: point, r: r, time: time, velocity: velocity)
            return estimate
        }
        let z = project(point, origin: origin)
        let q = Self.accelerationNoise * Self.accelerationNoise
        east.predict(dt: dt, q: q)
        north.predict(dt: dt, q: q)
        east.update(z: z.east, r: r)
        north.update(z: z.north, r: r)
        lastTime = time
        if (east.p * east.p + north.p * north.p).squareRoot() > Self.recenterMeters {
            let here = unproject(east: east.p, north: north.p, origin: origin)
            self.origin = here
            east.p = 0
            north.p = 0
        }
        return estimate
    }

    var estimate: Estimate {
        guard let origin else { return Estimate(point: GeoPoint(latitude: 0, longitude: 0), velocityEast: 0, velocityNorth: 0) }
        return Estimate(point: unproject(east: east.p, north: north.p, origin: origin),
                        velocityEast: east.v, velocityNorth: north.v)
    }

    private mutating func start(at point: GeoPoint, r: Double, time: Date, velocity: (east: Double, north: Double)?) {
        origin = point
        let vSigma2 = velocity == nil ? Self.initialVelocitySigma * Self.initialVelocitySigma : 4
        east = Axis(p: 0, v: velocity?.east ?? 0, pp: r, pv: 0, vv: vSigma2)
        north = Axis(p: 0, v: velocity?.north ?? 0, pp: r, pv: 0, vv: vSigma2)
        lastTime = time
    }

    /// Equirectangular projection with a fixed origin scale, so project/unproject round-trip exactly.
    private func project(_ point: GeoPoint, origin: GeoPoint) -> (east: Double, north: Double) {
        let m = 111_320.0
        let cosLat = max(1e-9, cos(origin.latitude * .pi / 180))
        return ((point.longitude - origin.longitude) * m * cosLat, (point.latitude - origin.latitude) * m)
    }

    private func unproject(east: Double, north: Double, origin: GeoPoint) -> GeoPoint {
        let m = 111_320.0
        let cosLat = max(1e-9, cos(origin.latitude * .pi / 180))
        return GeoPoint(latitude: origin.latitude + north / m,
                        longitude: origin.longitude + east / (m * cosLat))
    }

    /// Velocity (east, north) from a Doppler speed and a course in degrees clockwise from north, or nil.
    static func velocity(speed: Double?, course: Double, courseAccuracy: Double) -> (east: Double, north: Double)? {
        guard let speed, course.isFinite, course >= 0, courseAccuracy.isFinite, courseAccuracy >= 0 else { return nil }
        let rad = course * .pi / 180
        return (speed * sin(rad), speed * cos(rad))
    }
}
