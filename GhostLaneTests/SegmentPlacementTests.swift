import XCTest
@testable import GhostLane

final class SegmentPlacementTests: XCTestCase {

    func testBeginEntersPlacingAndDoesNotReplaceAnActiveDraft() {
        XCTAssertEqual(SegmentPlacement.begin(.idle), .placingStart)
        let start = snapAt(meters: 100)
        let placing = SegmentDraft.placingEnd(start: start)
        XCTAssertEqual(SegmentPlacement.begin(placing), placing)
        let naming = SegmentDraft.naming(start: start, end: snapAt(meters: 400),
                                         defaultName: "Segment 1", highlight: [start.point])
        XCTAssertEqual(SegmentPlacement.begin(naming), naming)
    }

    func testCancelReturnsIdleFromAnyState() {
        XCTAssertEqual(SegmentPlacement.cancel(.placingStart), .idle)
        XCTAssertEqual(SegmentPlacement.cancel(.placingEnd(start: snapAt(meters: 10))), .idle)
    }

    func testFirstTapOnTheTrackSetsTheStartPin() {
        let track = line(count: 11, metersNorth: 100, seconds: 5)
        let now = Date(timeIntervalSince1970: 1_000)
        let result = SegmentPlacement.handleTap(at: track[2].geo, on: track, draft: .placingStart,
                                                lastTapAt: nil, now: now, existingNames: [])
        XCTAssertEqual(result.outcome, .startSet)
        XCTAssertEqual(result.lastTapAt, now)
        guard case .placingEnd(let start) = result.draft else {
            return XCTFail("expected placingEnd, got \(result.draft)")
        }
        XCTAssertEqual(start.point.distance(to: track[2].geo), 0, accuracy: 2)
    }

    func testTapOffTheTrackIsIgnoredAndDoesNotSetAPin() {
        let track = line(count: 6, metersNorth: 80, seconds: 5)
        let far = track[0].geo.offset(east: 400, north: 0)
        let result = SegmentPlacement.handleTap(at: far, on: track, draft: .placingStart,
                                                lastTapAt: nil, now: Date(), existingNames: [])
        XCTAssertEqual(result.outcome, .ignoredOffTrack)
        XCTAssertEqual(result.draft, .placingStart)
    }

    func testSecondTapSetsTheEndPinAndAsksForAName() {
        let track = line(count: 11, metersNorth: 100, seconds: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let afterStart = SegmentPlacement.handleTap(at: track[2].geo, on: track, draft: .placingStart,
                                                    lastTapAt: nil, now: t0, existingNames: ["Segment 1"])
        let t1 = t0.addingTimeInterval(1)
        let result = SegmentPlacement.handleTap(at: track[8].geo, on: track, draft: afterStart.draft,
                                                lastTapAt: afterStart.lastTapAt, now: t1, existingNames: ["Segment 1"])
        XCTAssertEqual(result.outcome, .endSet)
        guard case .naming(let start, let end, let name, let highlight) = result.draft else {
            return XCTFail("expected naming, got \(result.draft)")
        }
        XCTAssertEqual(name, "Segment 2")
        XCTAssertEqual(start.point.distance(to: track[2].geo), 0, accuracy: 2)
        XCTAssertEqual(end.point.distance(to: track[8].geo), 0, accuracy: 2)
        XCTAssertGreaterThanOrEqual(highlight.count, 2)
        XCTAssertEqual(highlight.first?.distance(to: start.point) ?? 99, 0, accuracy: 2)
        XCTAssertEqual(highlight.last?.distance(to: end.point) ?? 99, 0, accuracy: 2)
    }

    func testASecondTapTooSoonIsDebouncedAndDoesNotSetASecondPin() {
        let track = line(count: 11, metersNorth: 100, seconds: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let afterStart = SegmentPlacement.handleTap(at: track[1].geo, on: track, draft: .placingStart,
                                                    lastTapAt: nil, now: t0, existingNames: [])
        let bounce = SegmentPlacement.handleTap(at: track[8].geo, on: track, draft: afterStart.draft,
                                                lastTapAt: afterStart.lastTapAt,
                                                now: t0.addingTimeInterval(0.1), existingNames: [])
        XCTAssertEqual(bounce.outcome, .ignoredDebounced)
        guard case .placingEnd = bounce.draft else {
            return XCTFail("debounce must not advance the draft, got \(bounce.draft)")
        }
        // After the window, the same end tap is accepted.
        let later = SegmentPlacement.handleTap(at: track[8].geo, on: track, draft: bounce.draft,
                                               lastTapAt: bounce.lastTapAt,
                                               now: t0.addingTimeInterval(0.5), existingNames: [])
        XCTAssertEqual(later.outcome, .endSet)
    }

    func testSecondTapTooCloseToTheStartIsRejected() {
        let track = line(count: 21, metersNorth: 20, seconds: 2) // 20 m steps
        let t0 = Date(timeIntervalSince1970: 1_000)
        let afterStart = SegmentPlacement.handleTap(at: track[5].geo, on: track, draft: .placingStart,
                                                    lastTapAt: nil, now: t0, existingNames: [])
        let close = SegmentPlacement.handleTap(at: track[5].geo.offset(east: 0, north: 2), on: track,
                                               draft: afterStart.draft, lastTapAt: afterStart.lastTapAt,
                                               now: t0.addingTimeInterval(1), existingNames: [])
        XCTAssertEqual(close.outcome, .ignoredTooClose)
        guard case .placingEnd = close.draft else {
            return XCTFail("expected to stay placingEnd, got \(close.draft)")
        }
    }

    func testTapsWhileIdleOrNamingAreIgnored() {
        let track = line(count: 6, metersNorth: 80, seconds: 5)
        let idle = SegmentPlacement.handleTap(at: track[1].geo, on: track, draft: .idle,
                                              lastTapAt: nil, now: Date(), existingNames: [])
        XCTAssertEqual(idle.outcome, .ignoredBusy)
        XCTAssertEqual(idle.draft, .idle)

        let start = snapAt(meters: 100)
        let naming = SegmentDraft.naming(start: start, end: snapAt(meters: 400),
                                         defaultName: "Segment 1", highlight: [])
        let busy = SegmentPlacement.handleTap(at: track[2].geo, on: track, draft: naming,
                                              lastTapAt: nil, now: Date(), existingNames: [])
        XCTAssertEqual(busy.outcome, .ignoredBusy)
        XCTAssertEqual(busy.draft, naming)
    }

    func testSnappedPinsOnTheSourceDriveAlwaysGetATime() throws {
        let track = line(count: 21, metersNorth: 50, seconds: 4)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let afterStart = SegmentPlacement.handleTap(at: track[3].geo.offset(east: 8, north: 0), on: track,
                                                    draft: .placingStart, lastTapAt: nil, now: t0,
                                                    existingNames: [])
        let done = SegmentPlacement.handleTap(at: track[15].geo.offset(east: -5, north: 0), on: track,
                                              draft: afterStart.draft, lastTapAt: afterStart.lastTapAt,
                                              now: t0.addingTimeInterval(1), existingNames: [])
        guard case .naming(let start, let end, _, _) = done.draft else {
            return XCTFail("expected naming, got \(done.draft)")
        }
        let pass = try XCTUnwrap(SegmentMatching.matchOnTrack(points: track, start: start.point, end: end.point))
        XCTAssertGreaterThan(pass.duration, 0)
        XCTAssertGreaterThan(pass.distanceMeters, 100)
    }

    func testDedupingRemovesALaterExactDuplicateAndIsIdempotent() {
        let start = GeoPoint(latitude: 41, longitude: -81.7)
        let end = start.offset(east: 0, north: 400)
        let a = SegmentDeduping.Record(id: UUID(), start: start, end: end,
                                       createdAt: Date(timeIntervalSince1970: 10))
        let b = SegmentDeduping.Record(id: UUID(),
                                       start: start.offset(east: 10, north: 5),
                                       end: end.offset(east: -8, north: 4),
                                       createdAt: Date(timeIntervalSince1970: 20))
        // A different stretch (end is 80 m away) is kept.
        let c = SegmentDeduping.Record(id: UUID(), start: start, end: end.offset(east: 0, north: 80),
                                       createdAt: Date(timeIntervalSince1970: 30))
        let removed = SegmentDeduping.idsToRemove([b, c, a])
        XCTAssertEqual(removed, [b.id])
        let remaining = [a, c]
        XCTAssertEqual(SegmentDeduping.idsToRemove(remaining), [])
    }

    func testDedupingDoesNotRemoveASegmentThatOnlySharesAStart() {
        let start = GeoPoint(latitude: 41, longitude: -81.7)
        let a = SegmentDeduping.Record(id: UUID(), start: start, end: start.offset(east: 0, north: 200),
                                       createdAt: Date(timeIntervalSince1970: 1))
        let b = SegmentDeduping.Record(id: UUID(), start: start, end: start.offset(east: 0, north: 500),
                                       createdAt: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(SegmentDeduping.idsToRemove([a, b]), [])
    }

    private func snapAt(meters: Double) -> SegmentMatching.Snap {
        let origin = GeoPoint(latitude: 41, longitude: -81.7)
        let point = origin.offset(east: 0, north: meters)
        return SegmentMatching.Snap(point: point, distanceAlong: meters, elapsed: meters / 10, distanceToTrack: 0)
    }

    private func line(count: Int, metersNorth: Double, seconds: Double) -> [BreadcrumbPoint] {
        let origin = GeoPoint(latitude: 41.0, longitude: -81.7)
        return (0..<count).map { i in
            let p = origin.offset(east: 0, north: Double(i) * metersNorth)
            return BreadcrumbPoint(lat: p.latitude, lon: p.longitude, t: Double(i) * seconds, speed: 15)
        }
    }

    func testSecondTapEarlierAlongTheTrackIsSavedInForwardOrder() {
        let track = line(count: 11, metersNorth: 100, seconds: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let afterStart = SegmentPlacement.handleTap(at: track[8].geo, on: track, draft: .placingStart,
                                                    lastTapAt: nil, now: t0, existingNames: [])
        let result = SegmentPlacement.handleTap(at: track[2].geo, on: track, draft: afterStart.draft,
                                                lastTapAt: afterStart.lastTapAt,
                                                now: t0.addingTimeInterval(1), existingNames: [])
        XCTAssertEqual(result.outcome, .endSet)
        guard case .naming(let start, let end, _, _) = result.draft else {
            return XCTFail("expected naming, got \(result.draft)")
        }
        XCTAssertLessThan(start.distanceAlong, end.distanceAlong)
        XCTAssertEqual(start.point.distance(to: track[2].geo), 0, accuracy: 2)
        XCTAssertEqual(end.point.distance(to: track[8].geo), 0, accuracy: 2)
        let pass = SegmentMatching.matchOnTrack(points: track, start: start.point, end: end.point)
        XCTAssertNotNil(pass)
    }

    func testDedupingUsesAThirtyMeterInclusiveRadius() {
        let origin = GeoPoint(latitude: 41, longitude: -81.7)
        let end = origin.offset(east: 0, north: 400)
        let earlier = SegmentDeduping.Record(id: UUID(), start: origin, end: end,
                                             createdAt: Date(timeIntervalSince1970: 1))
        let atRadius = SegmentDeduping.Record(id: UUID(),
                                              start: origin.offset(east: 30, north: 0),
                                              end: end.offset(east: 30, north: 0),
                                              createdAt: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(SegmentDeduping.idsToRemove([earlier, atRadius]), [atRadius.id])
        let justOutside = SegmentDeduping.Record(id: UUID(),
                                                 start: origin.offset(east: 31, north: 0),
                                                 end: end.offset(east: 31, north: 0),
                                                 createdAt: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(SegmentDeduping.idsToRemove([earlier, justOutside]), [])
    }

    func testCleanupNeverRemovesASegmentTheUserNamed() {
        let start = GeoPoint(latitude: 40.0, longitude: -75.0)
        let end = start.offset(east: 0, north: 400)
        let first = SegmentDeduping.Record(id: UUID(), start: start, end: end, createdAt: Date(timeIntervalSince1970: 1))
        let named = SegmentDeduping.Record(id: UUID(), start: start, end: end, createdAt: Date(timeIntervalSince1970: 2),
                                           hasCustomName: true)
        let automatic = SegmentDeduping.Record(id: UUID(), start: start, end: end, createdAt: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(SegmentDeduping.idsToRemove([first, named, automatic]), [automatic.id])
    }

    func testAutomaticSegmentNamesAreRecognised() {
        XCTAssertTrue(SegmentDeduping.isAutomaticName("Segment 1"))
        XCTAssertTrue(SegmentDeduping.isAutomaticName("Segment 12"))
        XCTAssertFalse(SegmentDeduping.isAutomaticName("Hill climb"))
        XCTAssertFalse(SegmentDeduping.isAutomaticName("Segment by the school"))
        XCTAssertFalse(SegmentDeduping.isAutomaticName("Segment "))
    }
}

