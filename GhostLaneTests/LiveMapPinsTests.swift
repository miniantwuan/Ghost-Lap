import Foundation
import XCTest
@testable import GhostLane

final class LiveMapPinsTests: XCTestCase {

    private let origin = GeoPoint(latitude: 40.0, longitude: -74.0)

    private func point(north: Double, east: Double) -> GeoPoint {
        let mLat = 111_320.0
        let mLon = mLat * cos(40.0 * .pi / 180)
        return GeoPoint(latitude: 40.0 + north / mLat, longitude: -74.0 + east / mLon)
    }

    // MARK: - Required route pins

    func testStartAndDestinationAreAlwaysPresent() {
        let start = point(north: 0, east: 0)
        let end = point(north: 2000, east: 0)
        let pins = LiveMapPins.build(start: start, end: end)
        XCTAssertEqual(pins.map(\.kind), [.start, .destination])
        XCTAssertEqual(pins[0].systemImage, "flag.fill")
        XCTAssertEqual(pins[1].systemImage, "flag.checkered")
        XCTAssertEqual(pins[0].title, "Start")
        XCTAssertEqual(pins[1].title, "End")
        XCTAssertEqual(pins[0].latitude, start.latitude)
        XCTAssertEqual(pins[1].latitude, end.latitude)
    }

    func testMissingEndsAreOmitted() {
        XCTAssertTrue(LiveMapPins.build(start: nil, end: nil).isEmpty)
        let onlyStart = LiveMapPins.build(start: origin, end: nil)
        XCTAssertEqual(onlyStart.map(\.kind), [.start])
    }

    func testStartAndDestinationAreNotDedupedEvenWhenClose() {
        let start = point(north: 0, east: 0)
        let end = point(north: 10, east: 0) // well under the 20 m dedupe window
        let pins = LiveMapPins.build(start: start, end: end)
        XCTAssertEqual(pins.count, 2)
        XCTAssertEqual(Set(pins.map(\.kind)), [.start, .destination])
    }

    // MARK: - Checkpoints and segments

    func testCheckpointsAreIncluded() {
        let cp = LiveMapPins.Checkpoint(id: UUID(), name: "Bridge", point: point(north: 800, east: 0))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     checkpoints: [cp])
        XCTAssertEqual(pins.map(\.kind), [.start, .destination, .checkpoint])
        XCTAssertEqual(pins[2].title, "Bridge")
        XCTAssertEqual(pins[2].systemImage, "mappin")
        XCTAssertEqual(pins[2].id, "cp-\(cp.id.uuidString)")
    }

    func testCheckpointOnStartIsDeduped() {
        let start = point(north: 0, east: 0)
        let cp = LiveMapPins.Checkpoint(id: UUID(), name: "A", point: point(north: 5, east: 0))
        let pins = LiveMapPins.build(start: start, end: point(north: 2000, east: 0),
                                     checkpoints: [cp])
        XCTAssertEqual(pins.map(\.kind), [.start, .destination],
                       "a checkpoint sitting on the start pin must not stack")
    }

    func testSegmentEndsAreIncludedAndDedupedAgainstCheckpoints() {
        let cpID = UUID()
        let segID = UUID()
        let mid = point(north: 800, east: 0)
        let later = point(north: 1200, east: 0)
        let pins = LiveMapPins.build(
            start: point(north: 0, east: 0),
            end: point(north: 2000, east: 0),
            checkpoints: [LiveMapPins.Checkpoint(id: cpID, name: "Mid", point: mid)],
            segments: [LiveMapPins.Segment(id: segID, name: "Mid to later", start: mid, end: later)])
        let kinds = pins.map(\.kind)
        XCTAssertEqual(kinds, [.start, .destination, .checkpoint, .segmentEnd])
        XCTAssertEqual(pins.last?.systemImage, "mappin.circle.fill")
        XCTAssertFalse(kinds.contains(.segmentStart), "segment start on the checkpoint is deduped")
    }

    // MARK: - Reports

    func testReportAlongTheRouteIsShown() {
        let report = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 30),
                                        timestamp: Date(timeIntervalSince1970: 100))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [report],
                                     now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(pins.last?.kind, .marker(.police))
        XCTAssertEqual(pins.last?.systemImage, "exclamationmark.shield.fill")
        XCTAssertEqual(pins.last?.title, "Police")
        XCTAssertEqual(pins.last?.id, "marker-\(report.id.uuidString)")
    }

    func testDistantReportIsExcludedUnlessPlacedThisDrive() {
        let far = point(north: 500, east: 5_000) // ~5 km off the route
        let old = LiveMapPins.Report(id: UUID(), point: far,
                                     timestamp: Date(timeIntervalSince1970: 50))
        let freshID = UUID()
        let fresh = LiveMapPins.Report(id: freshID, point: far,
                                       timestamp: Date(timeIntervalSince1970: 200))
        let started = Date(timeIntervalSince1970: 100)
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [old, fresh],
                                     driveStartedAt: started,
                                     now: Date(timeIntervalSince1970: 200))
        let police = pins.filter { $0.kind.isMarker }
        XCTAssertEqual(police.count, 1)
        XCTAssertEqual(police.first?.id, "marker-\(freshID.uuidString)",
                       "a report placed during the drive is shown immediately, even off the usual path")
    }

    func testFarReportOnUsualPathIsAlongTheRoute() {
        // A winding usual path goes 800 m east, well off the start–end chord at east=0.
        let path = stride(from: 0.0, through: 800, by: 40).map { point(north: 500, east: $0) }
        let onSpur = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 800),
                                        timestamp: Date(timeIntervalSince1970: 1))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [onSpur],
                                     usualPath: path,
                                     now: Date(timeIntervalSince1970: 1))
        XCTAssertTrue(pins.contains { $0.kind.isMarker })
        // Without the usual path, the same report is more than 400 m from the A–B chord.
        let without = LiveMapPins.build(start: point(north: 0, east: 0),
                                        end: point(north: 2000, east: 0),
                                        reports: [onSpur],
                                        usualPath: [],
                                        now: Date(timeIntervalSince1970: 1))
        XCTAssertFalse(without.contains { $0.kind.isMarker })
    }

    func testNearbyReportsAreDedupedKeepingTheNewest() {
        let a = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                   timestamp: Date(timeIntervalSince1970: 10))
        let b = LiveMapPins.Report(id: UUID(), point: point(north: 508, east: 0),
                                   timestamp: Date(timeIntervalSince1970: 20))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [a, b],
                                     now: Date(timeIntervalSince1970: 20))
        let police = pins.filter { $0.kind.isMarker }
        XCTAssertEqual(police.count, 1)
        XCTAssertEqual(police.first?.id, "marker-\(b.id.uuidString)")
    }

    func testReportsAreCapped() {
        var reports: [LiveMapPins.Report] = []
        for i in 0..<80 {
            reports.append(LiveMapPins.Report(id: UUID(),
                                              point: point(north: Double(i) * 25, east: 0),
                                              timestamp: Date(timeIntervalSince1970: Double(i))))
        }
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 3000, east: 0),
                                     reports: reports,
                                     now: Date(timeIntervalSince1970: 80))
        XCTAssertEqual(pins.filter { $0.kind.isMarker }.count, LiveMapPins.maxReports)
        // Most recent first: the oldest of the kept set is report 30 (80-50), not 0.
        let ids = Set(pins.filter { $0.kind.isMarker }.map(\.id))
        XCTAssertTrue(ids.contains("marker-\(reports[79].id.uuidString)"))
        XCTAssertFalse(ids.contains("marker-\(reports[0].id.uuidString)"))
    }

    func testPolicePinIsNotDroppedWhenItSitsOnTheStart() {
        let start = point(north: 0, east: 0)
        let report = LiveMapPins.Report(id: UUID(), point: start,
                                        timestamp: Date(timeIntervalSince1970: 200))
        let pins = LiveMapPins.build(start: start, end: point(north: 2000, east: 0),
                                     reports: [report],
                                     driveStartedAt: Date(timeIntervalSince1970: 100),
                                     now: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(pins.map(\.kind), [.start, .destination, .marker(.police)])
    }

    // MARK: - Colors and IDs

    func testPoliceRedIsOnlyUsedForPolicePins() {
        let police = LiveMapPin.Kind.marker(.police).tintRGB
        XCTAssertEqual(police.r, 1.00)
        XCTAssertEqual(police.g, 0.36)
        XCTAssertEqual(police.b, 0.45)
        for kind: LiveMapPin.Kind in [.start, .destination, .checkpoint, .segmentStart, .segmentEnd,
                                   .marker(.speedTrap), .marker(.hazard), .marker(.note)] {
            let rgb = kind.tintRGB
            XCTAssertFalse(rgb.r == 1.00 && rgb.g == 0.36 && rgb.b == 0.45,
                           "\(kind) must not use police red")
        }
        // Start matches the summary's mint flag (Theme.accent / DriveDetailView start).
        let start = LiveMapPin.Kind.start.tintRGB
        XCTAssertEqual(start.r, 0.49)
        XCTAssertEqual(start.g, 0.96)
        XCTAssertEqual(start.b, 0.88)
        let dest = LiveMapPin.Kind.destination.tintRGB
        XCTAssertEqual(dest.r, 0.45)
        XCTAssertEqual(dest.g, 0.95)
        XCTAssertEqual(dest.b, 0.60)
    }

    func testPinIDsAreUnique() {
        let cp = LiveMapPins.Checkpoint(id: UUID(), name: "C", point: point(north: 400, east: 0))
        let seg = LiveMapPins.Segment(id: UUID(), name: "S",
                                      start: point(north: 700, east: 0),
                                      end: point(north: 1100, east: 0))
        let report = LiveMapPins.Report(id: UUID(), point: point(north: 1500, east: 0),
                                        timestamp: Date())
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     checkpoints: [cp],
                                     segments: [seg],
                                     reports: [report])
        let ids = pins.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testIsAlongRouteCorridor() {
        let start = point(north: 0, east: 0)
        let end = point(north: 2000, east: 0)
        XCTAssertTrue(LiveMapPins.isAlongRoute(point(north: 1000, east: 300), start: start, end: end))
        XCTAssertFalse(LiveMapPins.isAlongRoute(point(north: 1000, east: 800), start: start, end: end))
    }

    func testExpiredUnpinnedMarkerIsHiddenButPinnedStays() {
        let start = point(north: 0, east: 0)
        let end = point(north: 2000, east: 0)
        let placed = Date(timeIntervalSince1970: 0)
        let now = placed.addingTimeInterval(MarkerExpiry.defaultLifetime + 60)
        let expired = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                         timestamp: placed, tag: .police, isPinned: false)
        let pinned = LiveMapPins.Report(id: UUID(), point: point(north: 800, east: 0),
                                        timestamp: placed, tag: .speedTrap, isPinned: true)
        let pins = LiveMapPins.build(start: start, end: end, reports: [expired, pinned], now: now)
        let markers = pins.filter(\.kind.isMarker)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers.first?.kind, .marker(.speedTrap))
        XCTAssertEqual(markers.first?.systemImage, "speedometer")
        XCTAssertEqual(markers.first?.opacity, 1)
    }

    func testSpeedTrapAndCustomMarkersUseTheirIconAndColor() {
        let now = Date(timeIntervalSince1970: 100)
        let trap = LiveMapPins.Report(id: UUID(), point: point(north: 400, east: 0),
                                      timestamp: now, tag: .speedTrap)
        let custom = LiveMapPins.Report(id: UUID(), point: point(north: 900, east: 0),
                                        timestamp: now, tag: .custom("School"))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [trap, custom],
                                     now: now)
        let markers = pins.filter(\.kind.isMarker)
        XCTAssertEqual(Set(markers.map(\.title)), ["Speed trap", "School"])
        let trapPin = markers.first { $0.title == "Speed trap" }!
        XCTAssertEqual(trapPin.systemImage, "speedometer")
        XCTAssertEqual(trapPin.tintRGB.b, 1.00)
        XCTAssertFalse(trapPin.tintRGB.r == 1.00 && trapPin.tintRGB.g == 0.36)
        XCTAssertEqual(markers.first { $0.title == "School" }?.systemImage, "tag.fill")
    }

    func testRecentOneOffIsFadedWithCaptionAndOldOneOffIsHidden() {
        let cal = testCalendar()
        let now = makeDate(2026, 11, 13, 18)
        let yesterday = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                           timestamp: makeDate(2026, 11, 12, 9), tag: .hazard)
        let old = LiveMapPins.Report(id: UUID(), point: point(north: 1200, east: 0),
                                     timestamp: makeDate(2026, 11, 9, 9), tag: .hazard)
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [yesterday, old],
                                     now: now, calendar: cal)
        let markers = pins.filter(\.kind.isMarker)
        XCTAssertEqual(markers.map(\.id), ["marker-\(yesterday.id.uuidString)"])
        XCTAssertEqual(markers[0].opacity, LiveMapPins.recentOpacity)
        XCTAssertEqual(markers[0].opacity, 0.45, accuracy: 0.01)
        XCTAssertEqual(markers[0].caption, "1d ago")
        XCTAssertEqual(markers[0].accessibilityText, "Hazard marker, 1 day ago, faded")
    }

    func testRoutePinsHaveNoCaption() {
        let pins = LiveMapPins.build(start: point(north: 0, east: 0), end: point(north: 2000, east: 0))
        XCTAssertTrue(pins.allSatisfy { $0.caption == nil && $0.accessibilityText == nil && $0.opacity == 1 })
    }

    func testPatternPinOnLiveMapHasBadgeAndFullOpacity() {
        let cal = testCalendar()
        let now = makeDate(2026, 11, 13, 18)
        let a = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                   timestamp: makeDate(2026, 11, 1, 8))
        let b = LiveMapPins.Report(id: UUID(), point: point(north: 600, east: 0),
                                   timestamp: makeDate(2026, 11, 5, 8))
        let c = LiveMapPins.Report(id: UUID(), point: point(north: 700, east: 0),
                                   timestamp: makeDate(2026, 11, 8, 8))
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [a, b, c],
                                     now: now, calendar: cal)
        let markers = pins.filter(\.kind.isMarker)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers[0].id, "marker-\(c.id.uuidString)")
        XCTAssertEqual(markers[0].latitude, c.point.latitude)
        XCTAssertEqual(markers[0].opacity, 1)
        XCTAssertEqual(markers[0].caption, "3\u{00D7}")
        XCTAssertEqual(markers[0].accessibilityText, "Police marker, pattern, 3 sightings")
    }
}

/// `LiveMapPins.markerVisibility` — the live Drive map's marker classification.
final class LiveMapMarkerVisibilityTests: XCTestCase {

    private func point(north: Double, east: Double) -> GeoPoint {
        let mLat = 111_320.0
        let mLon = mLat * cos(40.0 * .pi / 180)
        return GeoPoint(latitude: 40.0 + north / mLat, longitude: -74.0 + east / mLon)
    }

    private func report(_ north: Double, _ date: Date, tag: MarkerTag = .police,
                        pinned: Bool = false, east: Double = 0) -> LiveMapPins.Report {
        LiveMapPins.Report(id: UUID(), point: point(north: north, east: east),
                           timestamp: date, tag: tag, isPinned: pinned)
    }

    private func classify(_ markers: [LiveMapPins.Report], now: Date,
                          calendar: Calendar = testCalendar()) -> [LiveMapPins.ClassifiedMarker] {
        LiveMapPins.markerVisibility(markers: markers, now: now, calendar: calendar)
    }

    private func visibility(of r: LiveMapPins.Report,
                            in result: [LiveMapPins.ClassifiedMarker]) -> LiveMapPins.MarkerVisibility? {
        result.first { $0.id == r.id }?.visibility
    }

    func testPinnedOldMarkerShowsAtFullOpacity() {
        let now = makeDate(2026, 11, 13, 12)
        let pinned = report(0, makeDate(2026, 10, 1, 12), pinned: true)
        let result = classify([pinned], now: now)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].visibility, .pinned)
        XCTAssertEqual(result[0].visibility.opacity, 1)
        XCTAssertNil(result[0].visibility.caption)
        XCTAssertEqual(result[0].accessibilityText, "Police marker, pinned")
    }

    func testPatternClusterAcrossTwoDays() {
        let now = makeDate(2026, 11, 13, 12)
        let older = report(0, makeDate(2026, 11, 2, 8))
        let newer = report(100, makeDate(2026, 11, 6, 8))
        let result = classify([older, newer], now: now)
        XCTAssertEqual(result.count, 1, "one pin per cluster")
        XCTAssertEqual(result[0].visibility, .pattern(count: 2))
        XCTAssertEqual(result[0].id, newer.id, "pattern pin uses the newest marker")
        XCTAssertEqual(result[0].point, newer.point)
        XCTAssertEqual(Set(result[0].memberIDs), [older.id, newer.id])
        XCTAssertEqual(result[0].visibility.opacity, 1)
        XCTAssertEqual(result[0].visibility.caption, "2\u{00D7}")
        XCTAssertEqual(result[0].accessibilityText, "Police marker, pattern, 2 sightings")
    }

    func testSingleLinkageChainsBeyondRadius() {
        let now = makeDate(2026, 11, 13, 12)
        // 0 → 140 → 280: the ends are 280 m apart but linked through the middle.
        let a = report(0, makeDate(2026, 11, 1, 8))
        let b = report(140, makeDate(2026, 11, 2, 8))
        let c = report(280, makeDate(2026, 11, 3, 8))
        let result = classify([a, b, c], now: now)
        XCTAssertEqual(result.map(\.visibility), [.pattern(count: 3)])
        XCTAssertEqual(result[0].id, c.id)
    }

    func testMarkersFartherThanRadiusAreNotAPattern() {
        let now = makeDate(2026, 11, 13, 12)
        let a = report(0, makeDate(2026, 11, 12, 8))
        let b = report(200, makeDate(2026, 11, 13, 8))
        let result = classify([a, b], now: now)
        XCTAssertEqual(visibility(of: a, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: b, in: result), .recent(daysAgo: 0))
    }

    func testTwoMarkersSameDayAreNotAPattern() {
        let now = makeDate(2026, 11, 13, 20)
        let a = report(0, makeDate(2026, 11, 13, 7))
        let b = report(50, makeDate(2026, 11, 13, 18))
        let result = classify([a, b], now: now)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(visibility(of: a, in: result), .recent(daysAgo: 0))
        XCTAssertEqual(visibility(of: b, in: result), .recent(daysAgo: 0))
        // Same day long ago: both hidden, still not a pattern.
        let oldA = report(0, makeDate(2026, 11, 1, 7))
        let oldB = report(50, makeDate(2026, 11, 1, 18))
        let old = classify([oldA, oldB], now: now)
        XCTAssertEqual(old.map(\.visibility), [.hidden, .hidden])
    }

    func testDifferentTagsAreNotAPattern() {
        let now = makeDate(2026, 11, 13, 12)
        let police = report(0, makeDate(2026, 11, 1, 8), tag: .police)
        let trap = report(30, makeDate(2026, 11, 5, 8), tag: .speedTrap)
        let result = classify([police, trap], now: now)
        XCTAssertEqual(visibility(of: police, in: result), .hidden)
        XCTAssertEqual(visibility(of: trap, in: result), .hidden)
    }

    func testCustomLabelsCompareSensibly() {
        let now = makeDate(2026, 11, 13, 12)
        let a = report(0, makeDate(2026, 11, 1, 8), tag: .custom("School"))
        let b = report(40, makeDate(2026, 11, 4, 8), tag: .custom(" school "))
        let other = report(20, makeDate(2026, 11, 7, 8), tag: .custom("Deer"))
        let result = classify([a, b, other], now: now)
        XCTAssertEqual(result.first?.visibility, .pattern(count: 2))
        XCTAssertEqual(result.first?.id, b.id)
        XCTAssertEqual(visibility(of: other, in: result), .hidden)
        XCTAssertNotEqual(LiveMapPins.patternKey(.custom("Police")), LiveMapPins.patternKey(.police))
    }

    func testPinnedMarkerInsideClusterIsCoveredByThePatternPin() {
        let now = makeDate(2026, 11, 13, 12)
        let pinned = report(0, makeDate(2026, 11, 1, 8), pinned: true)
        let other = report(60, makeDate(2026, 11, 3, 8))
        let result = classify([pinned, other], now: now)
        XCTAssertEqual(result.count, 1, "no duplicate pin for the pinned member")
        XCTAssertEqual(result[0].visibility, .pattern(count: 2))
        XCTAssertEqual(result[0].id, other.id)
    }

    func testDayBoundaries() {
        let now = makeDate(2026, 11, 13, 15)
        let today = report(0, makeDate(2026, 11, 13, 0, 1))
        let one = report(1000, makeDate(2026, 11, 12, 23, 59))
        let two = report(2000, makeDate(2026, 11, 11, 0, 0))
        let three = report(3000, makeDate(2026, 11, 10, 23, 59))
        let result = classify([today, one, two, three], now: now)
        XCTAssertEqual(visibility(of: today, in: result), .recent(daysAgo: 0))
        XCTAssertEqual(visibility(of: one, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: two, in: result), .recent(daysAgo: 2))
        XCTAssertEqual(visibility(of: three, in: result), .hidden)
        XCTAssertEqual(LiveMapPins.MarkerVisibility.recent(daysAgo: 0).caption, "Today")
        XCTAssertEqual(LiveMapPins.MarkerVisibility.recent(daysAgo: 1).caption, "1d ago")
        XCTAssertEqual(LiveMapPins.MarkerVisibility.recent(daysAgo: 2).caption, "2d ago")
        XCTAssertEqual(LiveMapPins.MarkerVisibility.recent(daysAgo: 2).opacity, 0.45, accuracy: 0.01)
        let twoText = result.first { $0.id == two.id }?.accessibilityText
        XCTAssertEqual(twoText, "Police marker, 2 days ago, faded")
        XCTAssertEqual(result.first { $0.id == today.id }?.accessibilityText, "Police marker, today, faded")
    }

    func testNearMidnightUsesCalendarDaysInTheCalendarsTimeZone() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        func nyDate(_ d: Int, _ h: Int, _ m: Int) -> Date {
            ny.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
        }
        // 00:05 local on the 13th: a marker at 23:55 on the 12th is "1d ago" though 10 minutes old.
        let now = nyDate(13, 0, 5)
        let lateYesterday = report(0, nyDate(12, 23, 55))
        let earlyToday = report(1000, nyDate(13, 0, 1))
        let threeDays = report(2000, nyDate(10, 23, 59))
        let twoDays = report(3000, nyDate(11, 0, 0))
        let result = classify([lateYesterday, earlyToday, threeDays, twoDays], now: now, calendar: ny)
        XCTAssertEqual(visibility(of: lateYesterday, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: earlyToday, in: result), .recent(daysAgo: 0))
        XCTAssertEqual(visibility(of: twoDays, in: result), .recent(daysAgo: 2))
        XCTAssertEqual(visibility(of: threeDays, in: result), .hidden)
        // The same instants in UTC (05:05 on the 13th) give different days: the calendar decides.
        let utc = classify([lateYesterday], now: now, calendar: testCalendar())
        XCTAssertEqual(utc.first?.visibility, .recent(daysAgo: 0))
    }

    func testFutureTimestampCountsAsToday() {
        let now = makeDate(2026, 11, 13, 12)
        let future = report(0, makeDate(2026, 11, 14, 9))
        XCTAssertEqual(classify([future], now: now).first?.visibility, .recent(daysAgo: 0))
    }

    func testExpiredMarkersAreHiddenAndDoNotFormPatterns() {
        let placed = makeDate(2026, 9, 1, 8)
        let now = placed.addingTimeInterval(MarkerExpiry.defaultLifetime + 86_400 * 2)
        let expiredA = report(0, placed)
        let expiredB = report(50, placed.addingTimeInterval(86_400))
        let fresh = report(80, now.addingTimeInterval(-3600))
        let result = classify([expiredA, expiredB, fresh], now: now)
        XCTAssertEqual(visibility(of: expiredA, in: result), .hidden)
        XCTAssertEqual(visibility(of: expiredB, in: result), .hidden)
        XCTAssertEqual(visibility(of: fresh, in: result), .recent(daysAgo: 0),
                       "expired markers are filtered before clustering")
        // build() drops them entirely.
        let pins = LiveMapPins.build(start: point(north: 0, east: 0), end: point(north: 2000, east: 0),
                                     reports: [expiredA, expiredB], now: now, calendar: testCalendar())
        XCTAssertFalse(pins.contains { $0.kind.isMarker })
    }

    func testEveryMarkerIsAccountedForExactlyOnce() {
        let now = makeDate(2026, 11, 13, 12)
        let markers = [report(0, makeDate(2026, 11, 1, 8)), report(60, makeDate(2026, 11, 2, 8)),
                       report(5000, makeDate(2026, 11, 12, 8)), report(9000, makeDate(2026, 10, 1, 8), pinned: true),
                       report(9050, makeDate(2026, 11, 1, 8), tag: .hazard)]
        let result = classify(markers, now: now)
        let all = result.flatMap(\.memberIDs)
        XCTAssertEqual(all.count, markers.count)
        XCTAssertEqual(Set(all), Set(markers.map(\.id)))
    }
}
