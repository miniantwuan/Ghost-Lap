import Foundation
import XCTest
@testable import GhostLane

/// The on-foot fix-filter and Kalman profiles, and the per-mode tuning. Drive values must stay exactly as before.
final class OnFootProfileTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let origin = GeoPoint(latitude: 40, longitude: -74)

    private func fix(_ seconds: Double, north: Double, acc: Double = 5, speed: Double? = nil) -> FixSample {
        FixSample(point: origin.offset(east: 0, north: north), timestamp: t0.addingTimeInterval(seconds),
                  horizontalAccuracy: acc, speed: speed)
    }

    func testDriveProfileIsUnchanged() {
        XCTAssertEqual(FixFilter.MotionProfile.drive.maxImpliedSpeed, 75)
        XCTAssertEqual(FixFilter.MotionProfile.drive.maxAcceleration, 12)
        XCTAssertEqual(FixFilter.maxImpliedSpeed, 75)
        XCTAssertEqual(FixFilter.maxAcceleration, 12)
        XCTAssertEqual(FixFilter().profile, .drive)
        XCTAssertEqual(KalmanTrack.Profile.drive.accelerationNoise, 2)
        XCTAssertEqual(KalmanTrack.Profile.drive.initialVelocitySigma, 10)
        XCTAssertEqual(KalmanTrack().profile, .drive)
        XCTAssertEqual(ActivityMode.drive.fixProfile, .drive)
        XCTAssertEqual(ActivityMode.drive.kalmanProfile, .drive)
        XCTAssertEqual(ActivityMode.drive.breadcrumbSpacing, 20)
        XCTAssertEqual(ActivityMode.drive.policy.noHistorySpeed, DrivePolicy().noHistorySpeed)
        XCTAssertTrue(ActivityMode.drive.allowsMarkers)
        XCTAssertFalse(ActivityMode.drive.showsPace)
    }

    func testOnFootThresholds() {
        XCTAssertEqual(FixFilter.MotionProfile.onFoot.maxImpliedSpeed, 12)
        // Proportional: 12 m/s² × (12 / 75) = 1.92, rounded to 2.
        XCTAssertEqual(FixFilter.MotionProfile.onFoot.maxAcceleration, 2)
        XCTAssertEqual(12 * 12 / 75.0, 1.92, accuracy: 1e-9)
        XCTAssertLessThan(KalmanTrack.Profile.onFoot.accelerationNoise, KalmanTrack.Profile.drive.accelerationNoise)
        for mode in [ActivityMode.walk, .run] {
            XCTAssertEqual(mode.fixProfile, .onFoot)
            XCTAssertEqual(mode.kalmanProfile, .onFoot)
            XCTAssertEqual(mode.breadcrumbSpacing, 5)
            XCTAssertEqual(mode.policy.noHistorySpeed, 1)
            XCTAssertFalse(mode.allowsMarkers, "marker drops and spoken marker warnings are off on foot")
            XCTAssertTrue(mode.showsPace)
        }
    }

    func testWalkFilterRejectsACarSpeedJumpThatTheDriveFilterAccepts() {
        // 25 m in 1 s with 5 m fixes: 15 m/s after the 10 m allowance.
        var walk = FixFilter(profile: .onFoot)
        var drive = FixFilter()
        for f in [fix(0, north: 0), fix(1, north: 1.4)] {
            XCTAssertTrue(walk.evaluate(f, now: f.timestamp).isAccepted)
            XCTAssertTrue(drive.evaluate(f, now: f.timestamp).isAccepted)
        }
        let jump = fix(2, north: 26.4)
        XCTAssertEqual(walk.evaluate(jump, now: jump.timestamp), .rejected(.teleport))
        XCTAssertTrue(drive.evaluate(jump, now: jump.timestamp).isAccepted)
    }

    func testWalkFilterAcceptsAnHonestRunAndRejectsDopplerSpikes() {
        var f = FixFilter(profile: .onFoot)
        // A 3.5 m/s run, Doppler steady within 0.3 m/s.
        for i in 0..<30 {
            let s = fix(Double(i), north: 3.5 * Double(i), speed: 3.5 + (i % 2 == 0 ? 0.3 : -0.3))
            XCTAssertTrue(f.evaluate(s, now: s.timestamp).isAccepted, "fix \(i)")
        }
        // Doppler jumps 3.5 -> 7 m/s in 1 s (3.5 m/s²): over the 2 m/s² on-foot limit.
        let spike = fix(30, north: 3.5 * 30, speed: 7)
        XCTAssertEqual(f.evaluate(spike, now: spike.timestamp), .rejected(.acceleration))
        // The drive limit (12 m/s²) would have accepted it.
        XCTAssertNil(FixFilter.motionRejection(from: fix(29, north: 3.5 * 29, speed: 3.5), to: spike, dt: 1))
    }

    func testProfileSurvivesResetAndSetProfileKeepsTheAnchor() {
        var f = FixFilter(profile: .onFoot)
        f.reset()
        XCTAssertEqual(f.profile, .onFoot)
        let a = fix(0, north: 0)
        _ = f.evaluate(a, now: a.timestamp)
        f.setProfile(.drive)
        XCTAssertEqual(f.profile, .drive)
        XCTAssertEqual(f.lastAccepted, a, "switching profile keeps the crossing partner")
        f.reset(profile: .onFoot)
        XCTAssertNil(f.lastAccepted)
        XCTAssertEqual(f.profile, .onFoot)

        var k = KalmanTrack(profile: .onFoot)
        k.reset()
        XCTAssertEqual(k.profile, .onFoot)
        k.reset(profile: .drive)
        XCTAssertEqual(k.profile, .drive)
    }

    /// Deterministic Gaussian noise (LCG + Box–Muller).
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

    private func smoothedRMS(profile: KalmanTrack.Profile, seed: UInt64) -> (raw: Double, smooth: Double) {
        var noise = Noise(state: seed)
        var k = KalmanTrack(profile: profile)
        var rawSq = 0.0, smoothSq = 0.0, n = 0.0
        for i in 0...600 {
            let t = Double(i)
            // A 1.4 m/s walk with a gentle turn.
            let east = 1.4 * t * 0.6, north = 1.4 * t * 0.8 + 0.0005 * t * t
            let truth = origin.offset(east: east, north: north)
            let measured = origin.offset(east: east + noise.gaussian(sigma: 4), north: north + noise.gaussian(sigma: 4))
            let est = k.update(point: measured, accuracy: 4, time: t0.addingTimeInterval(t))
            if i >= 20 {
                rawSq += pow(measured.distance(to: truth), 2)
                smoothSq += pow(est.point.distance(to: truth), 2)
                n += 1
            }
        }
        return ((rawSq / n).squareRoot(), (smoothSq / n).squareRoot())
    }

    func testOnFootKalmanSmoothsAWalkBetterThanTheDriveTuning() {
        let foot = smoothedRMS(profile: .onFoot, seed: 11)
        let car = smoothedRMS(profile: .drive, seed: 11)
        XCTAssertLessThan(foot.smooth, foot.raw * 0.6, "raw \(foot.raw) m, on-foot smoothed \(foot.smooth) m")
        XCTAssertLessThan(foot.smooth, car.smooth, "on-foot \(foot.smooth) m vs drive tuning \(car.smooth) m")
    }
}
