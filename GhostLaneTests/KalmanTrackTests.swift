import Foundation
import XCTest
@testable import GhostLane

final class KalmanTrackTests: XCTestCase {
    /// Deterministic Gaussian noise (LCG + Box–Muller), so the test never flakes.
    private struct Noise {
        var state: UInt64
        mutating func uniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        mutating func gaussian(sigma: Double) -> Double {
            let u1 = uniform(), u2 = uniform()
            return sigma * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
        }
    }

    private let origin = GeoPoint(latitude: 40, longitude: -74)
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    /// Runs the filter over a 1 Hz track with σ-meter noise; returns (raw RMS, smoothed RMS) error in meters
    /// over the samples after a 10 s warm-up, and the final estimate.
    private func run(seconds: Int, sigma: Double, seed: UInt64,
                     truth: (Double) -> (east: Double, north: Double)) -> (raw: Double, smooth: Double, last: KalmanTrack.Estimate) {
        var noise = Noise(state: seed)
        var kalman = KalmanTrack()
        var rawSq = 0.0, smoothSq = 0.0, n = 0.0
        var last = kalman.estimate
        for i in 0...seconds {
            let t = Double(i)
            let p = truth(t)
            let truePoint = origin.offset(east: p.east, north: p.north)
            let measured = origin.offset(east: p.east + noise.gaussian(sigma: sigma),
                                         north: p.north + noise.gaussian(sigma: sigma))
            last = kalman.update(point: measured, accuracy: sigma, time: t0.addingTimeInterval(t))
            if i >= 10 {
                rawSq += pow(measured.distance(to: truePoint), 2)
                smoothSq += pow(last.point.distance(to: truePoint), 2)
                n += 1
            }
        }
        return ((rawSq / n).squareRoot(), (smoothSq / n).squareRoot(), last)
    }

    func testStraightTrackSmoothedErrorIsBelowRaw() {
        let r = run(seconds: 300, sigma: 5, seed: 42) { t in (east: 3 * t, north: 22 * t) }
        XCTAssertLessThan(r.smooth, r.raw)
        XCTAssertLessThan(r.smooth, r.raw * 0.8, "raw \(r.raw) m, smoothed \(r.smooth) m")
        XCTAssertEqual(r.last.speed, (9.0 + 484.0).squareRoot(), accuracy: 1.5)
    }

    func testCurvedVaryingSpeedTrackSmoothedErrorIsBelowRaw() {
        // A 400 m radius bend at 18 m/s, then speeding up.
        let r = run(seconds: 240, sigma: 8, seed: 7) { t in
            let s = 18 * t + 0.02 * t * t
            let angle = s / 400
            return (east: 400 * sin(angle), north: 400 * (1 - cos(angle)))
        }
        XCTAssertLessThan(r.smooth, r.raw, "raw \(r.raw) m, smoothed \(r.smooth) m")
    }

    func testLongDriveRecentersWithoutDrift() {
        // 30 km north at 30 m/s with no noise: the estimate stays on the truth across re-centers.
        let r = run(seconds: 1_000, sigma: 0.01, seed: 1) { t in (east: 0, north: 30 * t) }
        XCTAssertLessThan(r.smooth, 1)
    }

    func testGapRestartsAtTheNewFix() {
        var k = KalmanTrack()
        _ = k.update(point: origin, accuracy: 5, time: t0)
        let far = origin.offset(east: 0, north: 1_000)
        let e = k.update(point: far, accuracy: 5, time: t0.addingTimeInterval(30))
        XCTAssertLessThan(e.point.distance(to: far), 0.01)
        XCTAssertEqual(e.speed, 0, accuracy: 1e-9)
    }

    func testDopplerVelocitySeedsTheStart() {
        let v = KalmanTrack.velocity(speed: 20, course: 90, courseAccuracy: 5)
        XCTAssertEqual(v?.east ?? 0, 20, accuracy: 1e-9)
        XCTAssertEqual(v?.north ?? 1, 0, accuracy: 1e-9)
        XCTAssertNil(KalmanTrack.velocity(speed: 20, course: -1, courseAccuracy: 5))
        XCTAssertNil(KalmanTrack.velocity(speed: nil, course: 90, courseAccuracy: 5))
        var k = KalmanTrack()
        XCTAssertEqual(k.update(point: origin, accuracy: 5, time: t0, velocity: v).speed, 20, accuracy: 1e-9)
    }
}
