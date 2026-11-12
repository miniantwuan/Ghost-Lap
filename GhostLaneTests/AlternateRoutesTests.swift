import Foundation
import XCTest
@testable import GhostLane

/// Geometry helpers: a local tangent plane around (40° N, 74° W).
private enum Track {
    static let originLat = 40.0
    static let originLon = -74.0
    static let metersPerDegLat = 111_320.0
    static var metersPerDegLon: Double { metersPerDegLat * cos(originLat * .pi / 180) }

    static func geo(north: Double, east: Double) -> GeoPoint {
        GeoPoint(latitude: originLat + north / metersPerDegLat,
                 longitude: originLon + east / metersPerDegLon)
    }

    static func crumbs(_ points: [GeoPoint], dt: Double = 4, speed: Double = 12.5) -> [BreadcrumbPoint] {
        points.enumerated().map { i, p in
            BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * dt, speed: speed)
        }
    }

    /// Sample a polyline of (north, east) waypoints every `step` meters.
    static func polyline(_ waypoints: [(north: Double, east: Double)], step: Double = 40) -> [GeoPoint] {
        guard var prev = waypoints.first else { return [] }
        var out = [geo(north: prev.north, east: prev.east)]
        for next in waypoints.dropFirst() {
            let dn = next.north - prev.north
            let de = next.east - prev.east
            let len = (dn * dn + de * de).squareRoot()
            let n = max(1, Int((len / step).rounded(.up)))
            for i in 1...n {
                let t = Double(i) / Double(n)
                out.append(geo(north: prev.north + dn * t, east: prev.east + de * t))
            }
            prev = next
        }
        return out
    }

    /// Straight north, `length` meters, sampled every 40 m.
    static func usual(length: Double = 2000) -> [BreadcrumbPoint] {
        crumbs(polyline([(0, 0), (length, 0)]))
    }

    /// Leave the usual path at `leaveAt` meters, go `side` meters east (negative = west),
    /// run parallel for `parallel` meters, then return to the path (or stay off until B).
    static func branched(leaveAt: Double,
                         side: Double,
                         parallel: Double,
                         returnToPath: Bool,
                         endAt: Double = 2000,
                         jitter: Double = 0) -> [BreadcrumbPoint] {
        var waypoints: [(Double, Double)] = [(0, 0), (leaveAt, 0), (leaveAt, side)]
        let after = leaveAt + parallel
        waypoints.append((after, side))
        if returnToPath {
            waypoints.append((after, 0))
            waypoints.append((endAt, 0))
        } else {
            // Stay off until the last point, which is the destination B.
            waypoints.append((endAt, side))
            waypoints.append((endAt, 0))
        }
        var pts = polyline(waypoints)
        if jitter > 0 {
            pts = pts.enumerated().map { i, p in
                let phase = Double(i) * 0.7
                return geo(north: (p.latitude - originLat) * metersPerDegLat + jitter * sin(phase),
                           east: (p.longitude - originLon) * metersPerDegLon + jitter * cos(phase * 1.3))
            }
        }
        return crumbs(pts)
    }

    static func noisyUsual(length: Double = 2000, amplitude: Double = 20) -> [BreadcrumbPoint] {
        let pts = polyline([(0, 0), (length, 0)]).enumerated().map { i, p in
            let phase = Double(i) * 0.85
            return geo(north: (p.latitude - originLat) * metersPerDegLat,
                       east: amplitude * sin(phase))
        }
        return crumbs(pts)
    }

    /// A brief jog off the path and back, shorter than the branch threshold.
    static func shortExcursion(leaveAt: Double = 500, side: Double = 80, endAt: Double = 2000) -> [BreadcrumbPoint] {
        crumbs(polyline([
            (0, 0), (leaveAt, 0), (leaveAt, side), (leaveAt + 40, side), (leaveAt + 40, 0), (endAt, 0)
        ]))
    }
}

final class AlternateRoutesTests: XCTestCase {

    // MARK: - Detection

    func testSamePathIsNotABranch() {
        let usual = Track.usual()
        XCTAssertNil(AlternateRoutes.detect(drive: usual, usual: usual))
        XCTAssertNil(AlternateRoutes.assignment(drive: usual, usual: usual, existing: []))
    }

    func testOneBranchWithRejoin() {
        let usual = Track.usual()
        // Leave at 500 m, go 400 m east, parallel 400 m, return at 900 m.
        let drive = Track.branched(leaveAt: 500, side: 400, parallel: 400, returnToPath: true)
        let det = AlternateRoutes.detect(drive: drive, usual: usual)
        XCTAssertNotNil(det, "a 1.2 km detour must count as a branch")
        guard let det else { return }
        XCTAssertEqual(det.splitMeters, 500, accuracy: 80, "split is the last on-path point, near 500 m")
        XCTAssertEqual(det.rejoinMeters, 900, accuracy: 80, "rejoin is the first point back, near 900 m")
        XCTAssertGreaterThanOrEqual(det.offPathDriveMeters, 350)
        XCTAssertGreaterThan(det.rejoinMeters, det.splitMeters)
    }

    func testRejoinAtEndB() {
        let usual = Track.usual()
        // Leave at 800 m, stay 400 m east until the destination, then the last point is B.
        let drive = Track.branched(leaveAt: 800, side: 400, parallel: 1200, returnToPath: false, endAt: 2000)
        let det = AlternateRoutes.detect(drive: drive, usual: usual)
        XCTAssertNotNil(det)
        guard let det else { return }
        XCTAssertEqual(det.splitMeters, 800, accuracy: 80)
        XCTAssertEqual(det.rejoinMeters, 2000, accuracy: 150, "rejoin is the end B")
    }

    func testShortExcursionIsNotABranch() {
        let usual = Track.usual()
        // Off-path travel is about 80 + 40 + 80 = 200 m, under the 350 m threshold.
        let drive = Track.shortExcursion()
        XCTAssertNil(AlternateRoutes.detect(drive: drive, usual: usual),
                     "a short jog must not count as a branch")
    }

    func testGPSNoiseIsNotABranch() {
        let usual = Track.usual()
        // 20 m sinusoidal wander — well inside the 90 m corridor.
        let drive = Track.noisyUsual(amplitude: 20)
        XCTAssertNil(AlternateRoutes.detect(drive: drive, usual: usual),
                     "GPS jitter inside the corridor must not count as a branch")
        // Occasional 70 m blip is still under 90 most of the time; a single sample outside
        // should be cancelled when the next samples come back.
        let blip = Track.noisyUsual(amplitude: 25)
        XCTAssertNil(AlternateRoutes.detect(drive: blip, usual: usual))
    }

    func testTwoDifferentAlternatesGetDifferentGroups() {
        let usual = Track.usual()
        let east = Track.branched(leaveAt: 500, side: 400, parallel: 400, returnToPath: true)
        let west = Track.branched(leaveAt: 500, side: -400, parallel: 400, returnToPath: true)
        let eastDet = AlternateRoutes.detect(drive: east, usual: usual)
        let westDet = AlternateRoutes.detect(drive: west, usual: usual)
        XCTAssertNotNil(eastDet)
        XCTAssertNotNil(westDet)
        let a = AlternateRoutes.assignment(drive: east, usual: usual, existing: [])
        XCTAssertNotNil(a)
        guard let a else { return }
        let existing = [AlternateRoutes.ExistingBranch(groupId: a.groupId, points: east)]
        let b = AlternateRoutes.assignment(drive: west, usual: usual, existing: existing)
        XCTAssertNotNil(b)
        guard let b else { return }
        XCTAssertNotEqual(a.groupId, b.groupId, "east and west turns are different alternates")
        XCTAssertFalse(AlternateRoutes.followsBranch(drive: west, prototype: east, detection: westDet!, usual: usual))
        XCTAssertFalse(AlternateRoutes.followsBranch(drive: east, prototype: west, detection: eastDet!, usual: usual))
    }

    func testSameBranchReusesGroup() {
        let usual = Track.usual()
        let first = Track.branched(leaveAt: 500, side: 400, parallel: 400, returnToPath: true)
        let second = Track.branched(leaveAt: 520, side: 380, parallel: 420, returnToPath: true, jitter: 15)
        let a = AlternateRoutes.assignment(drive: first, usual: usual, existing: [])
        XCTAssertNotNil(a)
        guard let a else { return }
        let existing = [AlternateRoutes.ExistingBranch(groupId: a.groupId, points: first)]
        let b = AlternateRoutes.assignment(drive: second, usual: usual, existing: existing)
        XCTAssertNotNil(b)
        XCTAssertEqual(a.groupId, b?.groupId, "a second run of the same turn keeps the same group")
    }

    // MARK: - Ghost isolation and summaries

    func testCountsTowardGhostExcludesAlternates() {
        XCTAssertTrue(AlternateRoutes.countsTowardGhost(eligible: true, groupId: nil))
        XCTAssertFalse(AlternateRoutes.countsTowardGhost(eligible: false, groupId: nil))
        XCTAssertFalse(AlternateRoutes.countsTowardGhost(eligible: true, groupId: UUID()))
        XCTAssertFalse(AlternateRoutes.countsTowardGhost(eligible: false, groupId: UUID()))
    }

    func testPathSummariesUsualAndAlternates() {
        let usualID = UUID()
        let altA = UUID()
        let altB = UUID()
        let drives: [AlternateRoutes.PathDrive] = [
            .init(id: usualID, duration: 600, ghostEligible: true, groupId: nil, splitMeters: nil, rejoinMeters: nil),
            .init(id: UUID(), duration: 620, ghostEligible: true, groupId: nil, splitMeters: nil, rejoinMeters: nil),
            .init(id: UUID(), duration: 580, ghostEligible: true, groupId: altA, splitMeters: 500, rejoinMeters: 900),
            .init(id: UUID(), duration: 590, ghostEligible: true, groupId: altA, splitMeters: 510, rejoinMeters: 910),
            .init(id: UUID(), duration: 700, ghostEligible: true, groupId: altB, splitMeters: 800, rejoinMeters: 1500),
            .init(id: UUID(), duration: 400, ghostEligible: false, groupId: altB, splitMeters: 800, rejoinMeters: 1500),
        ]
        let summaries = AlternateRoutes.pathSummaries(drives)
        XCTAssertEqual(summaries.count, 3)
        XCTAssertEqual(summaries[0].title, "Usual path")
        XCTAssertEqual(summaries[0].groupId, nil)
        XCTAssertEqual(summaries[0].bestDuration, 600)
        XCTAssertEqual(summaries[0].driveCount, 2)
        XCTAssertEqual(summaries[0].bestID, usualID)
        XCTAssertEqual(summaries[1].title, "Alternate 1")
        XCTAssertEqual(summaries[1].groupId, altA)
        XCTAssertEqual(summaries[1].bestDuration, 580)
        XCTAssertEqual(summaries[1].driveCount, 2)
        XCTAssertEqual(summaries[2].title, "Alternate 2")
        XCTAssertEqual(summaries[2].groupId, altB)
        XCTAssertEqual(summaries[2].bestDuration, 700, "ineligible drive is not the best and is not counted")
        XCTAssertEqual(summaries[2].driveCount, 1)
    }

    func testPathSummariesWithoutAlternatesIsJustUsual() {
        let drives: [AlternateRoutes.PathDrive] = [
            .init(id: UUID(), duration: 500, ghostEligible: true, groupId: nil, splitMeters: nil, rejoinMeters: nil),
        ]
        let summaries = AlternateRoutes.pathSummaries(drives)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].title, "Usual path")
        XCTAssertNil(summaries[0].groupId)
    }

    // MARK: - Split comparison

    func testComparisonCopy() {
        let ahead = AlternateRoutes.comparisonCopy(delta: -12)
        XCTAssertEqual(ahead.copy, "Beat your best by 0:12")
        XCTAssertEqual(ahead.spoken, "Beat your best by 0:12")
        let behind = AlternateRoutes.comparisonCopy(delta: 12)
        XCTAssertEqual(behind.copy, "0:12 behind your best")
        let even = AlternateRoutes.comparisonCopy(delta: 0.2)
        XCTAssertEqual(even.copy, "Even with your best")
        // 72 seconds → 1:12
        XCTAssertEqual(AlternateRoutes.comparisonCopy(delta: -72).copy, "Beat your best by 1:12")
    }

    func testSplitComparisonTimesThisDriveAgainstOtherBest() {
        let usual = Track.usual()
        // Usual path: 4 s per 40 m ≈ 12.5 m/s. From 500 to 900 is 400 m ≈ 32 s.
        let east = Track.branched(leaveAt: 500, side: 400, parallel: 400, returnToPath: true)
        // The east detour is 400+400+400 = 1200 m ≈ 96 s, longer than the usual 32 s.
        let det = AlternateRoutes.detect(drive: east, usual: usual)!
        let split = det.splitPoint
        let rejoin = det.rejoinPoint
        let comparison = AlternateRoutes.comparison(thisPoints: east,
                                                    split: split,
                                                    rejoin: rejoin,
                                                    otherDrives: [usual])
        XCTAssertNotNil(comparison)
        guard let comparison else { return }
        XCTAssertGreaterThan(comparison.thisDuration, comparison.otherBest)
        XCTAssertGreaterThan(comparison.delta, 0)
        XCTAssertTrue(comparison.copy.hasSuffix("behind your best"), comparison.copy)
        XCTAssertEqual(GhostDeltaStyle.state(comparison.delta), .behind)

        // A faster "other" vs a slower this is behind; flip: usual vs the long alternate
        // should be ahead ("Beat your best").
        let ahead = AlternateRoutes.comparison(thisPoints: usual,
                                               split: split,
                                               rejoin: rejoin,
                                               otherDrives: [east])
        XCTAssertNotNil(ahead)
        XCTAssertEqual(GhostDeltaStyle.state(ahead!.delta), .ahead)
        XCTAssertTrue(ahead!.copy.hasPrefix("Beat your best by "), ahead!.copy)
    }

    func testBranchElapsedNilWhenPinsDoNotSnap() {
        let usual = Track.usual()
        let far = Track.geo(north: 500, east: 5000)
        XCTAssertNil(AlternateRoutes.branchElapsed(points: usual, split: far, rejoin: far))
    }
}
