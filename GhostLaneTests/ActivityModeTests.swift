import Foundation
import XCTest
@testable import GhostLane

/// Walk/run mode: the raw-value mapping (schema V5 migration default), the shared predicate, and mode filtering of
/// the ghost, best times, stats, predictions and segment rankings.
final class ActivityModeTests: XCTestCase {
    private struct Run: ModeRun {
        var id = UUID()
        var duration: Double
        var ghostEligible = true
        var alternateGroupId: UUID? = nil
        var activityRaw: String? = nil
        var departure = Date(timeIntervalSince1970: 1_700_000_000)
        var points: [BreadcrumbPoint] = []
        var record: DriveRecord {
            DriveRecord(id: id, departure: departure, duration: duration, ghostEligible: ghostEligible)
        }
    }

    // MARK: Mapping / migration defaults

    func testNilAndUnknownRawValuesMeanDrive() {
        // Every run stored before V5 has activityRaw == nil after the lightweight migration: it must stay a drive.
        XCTAssertEqual(ActivityMode(raw: nil), .drive)
        XCTAssertEqual(ActivityMode(raw: ""), .drive)
        XCTAssertEqual(ActivityMode(raw: "skateboard"), .drive)
        XCTAssertEqual(ActivityMode(raw: "WALK"), .drive, "raw values are case-sensitive")
        XCTAssertEqual(ActivityMode(raw: "walk"), .walk)
        XCTAssertEqual(ActivityMode(raw: "run"), .run)
        XCTAssertEqual(ActivityMode(raw: "track"), .track)
    }

    func testDriveIsStoredAsNilSoNewAndMigratedDrivesMatch() {
        XCTAssertNil(ActivityMode.drive.storedRaw)
        XCTAssertEqual(ActivityMode.walk.storedRaw, "walk")
        XCTAssertEqual(ActivityMode.run.storedRaw, "run")
        for mode in ActivityMode.allCases {
            XCTAssertEqual(ActivityMode(raw: mode.storedRaw), mode)
        }
        XCTAssertTrue(ActivityMode.matches(nil, .drive))
        XCTAssertTrue(ActivityMode.matches("drive", .drive))
        XCTAssertFalse(ActivityMode.matches(nil, .walk))
        XCTAssertTrue(ActivityMode.matches("walk", .run), "walk and run are one on-foot mode")
        XCTAssertTrue(ActivityMode.matches("run", .walk))
    }

    func testSelectedModeAcceptsTrackButNotUnknown() {
        XCTAssertEqual(ActivityMode.selected(raw: nil), .drive)
        XCTAssertEqual(ActivityMode.selected(raw: "track"), .track, "Track is a valid stored value since 6.0")
        XCTAssertEqual(ActivityMode.selected(raw: "bogus"), .drive)
        XCTAssertEqual(ActivityMode.selected(raw: "run"), .run)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "run"), .onFoot)
        XCTAssertTrue(ActivityMode.track.isSelectable)
        XCTAssertEqual(ActivityMode.allCases.filter(\.isSelectable), [.drive, .walk, .run, .track])
        XCTAssertEqual(ActivityMode.track.storedRaw, "track")
    }

    func testIconsAndOnFoot() {
        XCTAssertEqual(ActivityMode.drive.systemImage, "car.fill")
        XCTAssertEqual(ActivityMode.walk.systemImage, "figure.walk")
        XCTAssertEqual(ActivityMode.run.systemImage, "figure.run")
        XCTAssertFalse(ActivityMode.drive.isOnFoot)
        XCTAssertTrue(ActivityMode.walk.isOnFoot && ActivityMode.run.isOnFoot)
        XCTAssertEqual(ActivityMode.walk.noun(count: 1), "walk")
        XCTAssertEqual(ActivityMode.run.noun(count: 3), "runs")
        XCTAssertEqual(ActivityMode.drive.noun(count: 0), "drives")
    }

    func testActiveDriveSnapshotWithoutModeDecodesAsDrive() throws {
        let old = #"{"routeID":"\#(UUID().uuidString)","routeName":"Commute","startedAt":0,"autoStarted":false,"points":[],"distanceMeters":0,"pauses":[]}"#
        let state = try JSONDecoder().decode(ActiveDriveState.self, from: Data(old.utf8))
        XCTAssertNil(state.activityRaw)
        XCTAssertEqual(state.mode, .drive)

        let walk = ActiveDriveState(routeID: UUID(), routeName: "Park", startedAt: Date(timeIntervalSince1970: 0),
                                    autoStarted: false, activityRaw: ActivityMode.walk.storedRaw)
        let decoded = try JSONDecoder().decode(ActiveDriveState.self, from: JSONEncoder().encode(walk))
        XCTAssertEqual(decoded.mode, .walk)
    }

    // MARK: The shared predicate

    func testPredicateNeedsSameModeAndTheExistingGhostRule() {
        let group = UUID()
        XCTAssertTrue(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: nil, mode: .drive))
        XCTAssertFalse(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: nil, mode: .walk))
        XCTAssertTrue(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: "walk", mode: .walk))
        XCTAssertTrue(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: "walk", mode: .run),
                       "walk and run share a ghost")
        // The existing exclusions still apply inside a mode.
        XCTAssertFalse(ActivityMode.countsTowardGhost(eligible: false, groupId: nil, activityRaw: "walk", mode: .walk))
        XCTAssertFalse(ActivityMode.countsTowardGhost(eligible: true, groupId: group, activityRaw: "walk", mode: .walk))
    }

    // MARK: Ghost and best times

    func testGhostIsPickedOnlyFromTheSameMode() {
        let drive = Run(duration: 600)                       // legacy run, nil = drive
        let walk = Run(duration: 2_400, activityRaw: "walk")
        let fastWalk = Run(duration: 2_100, activityRaw: "walk")
        let run = Run(duration: 1_200, activityRaw: "run")
        let runs = [drive, walk, fastWalk, run]

        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .drive)?.id, drive.id)
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .walk)?.id, run.id,
                       "walk and run share a ghost; a 10-minute drive must never become it")
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .run)?.id, run.id)
        XCTAssertNil(ModeFiltering.ghost(runs, mode: .track))
    }

    func testGhostSkipsPausedAndAlternateRunsOfTheMode() {
        let paused = Run(duration: 1_000, ghostEligible: false, activityRaw: "run")
        let shortcut = Run(duration: 1_100, alternateGroupId: UUID(), activityRaw: "run")
        let clean = Run(duration: 1_300, activityRaw: "run")
        XCTAssertEqual(ModeFiltering.ghost([paused, shortcut, clean], mode: .run)?.id, clean.id)
    }

    func testBestTimesAndStatsArePerMode() throws {
        let runs = [
            Run(duration: 600), Run(duration: 700), Run(duration: 900, ghostEligible: false),
            Run(duration: 2_000, activityRaw: "walk"), Run(duration: 2_600, activityRaw: "walk"),
            Run(duration: 1_500, alternateGroupId: UUID(), activityRaw: "walk"),
        ]
        let drive = try XCTUnwrap(ModeFiltering.stats(runs, mode: .drive))
        XCTAssertEqual(drive.best, 600)
        XCTAssertEqual(drive.worst, 700)
        XCTAssertEqual(drive.count, 2)
        XCTAssertEqual(drive.excludedCount, 1)

        let walk = try XCTUnwrap(ModeFiltering.stats(runs, mode: .walk))
        XCTAssertEqual(walk.best, 2_000, "the alternate walk and every drive are excluded")
        XCTAssertEqual(walk.average, 2_300)
        XCTAssertEqual(walk.count, 2)

        XCTAssertEqual(ModeFiltering.stats(runs, mode: .run)?.best, 2_000,
                       "run stats are the same on-foot set as walk")
    }

    func testPredictionRecordsArePerMode() {
        let runs = [Run(duration: 600), Run(duration: 2_000, activityRaw: "walk"), Run(duration: 2_200, activityRaw: "walk")]
        XCTAssertEqual(ModeFiltering.records(runs, mode: .walk).map(\.duration).sorted(), [2_000, 2_200])
        XCTAssertEqual(ModeFiltering.records(runs, mode: .drive).map(\.duration), [600])
        XCTAssertEqual(ModeFiltering.runs(runs, mode: .walk).count, 2)
        XCTAssertEqual(ModeFiltering.usualPath(runs, mode: .run).count, 2, "run sees the walks too")
    }

    // MARK: Segments

    func testSegmentRankingsCompareOnlyTheSameMode() {
        let origin = GeoPoint(latitude: 40, longitude: -74)
        func track(speed: Double) -> [BreadcrumbPoint] {
            stride(from: 0.0, through: 1_000, by: 10).map { north in
                let p = origin.offset(east: 0, north: north)
                return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: north / speed, speed: speed)
            }
        }
        let drive = Run(duration: 80, points: track(speed: 12.5))
        let walk = Run(duration: 700, activityRaw: "walk", points: track(speed: 1.4))
        let start = origin.offset(east: 0, north: 200)
        let end = origin.offset(east: 0, north: 800)

        func ranks(_ mode: ActivityMode) -> [SegmentRanking] {
            SegmentMatching.rankings(
                start: start, end: end,
                drives: ModeFiltering.usualPath([drive, walk], mode: mode)
                    .map { ($0.id, "Route", $0.departure, $0.points) })
        }
        let walkRanks = ranks(.walk)
        XCTAssertEqual(walkRanks.map(\.driveID), [walk.id])
        XCTAssertEqual(walkRanks.first?.duration ?? 0, 600 / 1.4, accuracy: 15)
        XCTAssertEqual(ranks(.drive).map(\.driveID), [drive.id])
    }
}
