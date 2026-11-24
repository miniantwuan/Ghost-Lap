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

    func testActiveAnalyzerPatternGivesOneBadgedPinOnLiveMap() {
        // Thursdays Oct 29 and Nov 5 2026 around 08:00 UTC; now is Thursday Nov 12, 08:10.
        let cal = testCalendar()
        let now = makeDate(2026, 11, 12, 8, 10)
        let a = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                   timestamp: makeDate(2026, 10, 29, 8, 0))
        let b = LiveMapPins.Report(id: UUID(), point: point(north: 560, east: 0),
                                   timestamp: makeDate(2026, 11, 5, 8, 5))
        var analyzer = SightingAnalyzer()
        analyzer.calendar = cal
        let records = [a, b].map { SightingRecord(id: $0.id, location: $0.point, timestamp: $0.timestamp,
                                                  tag: $0.tag, isPinned: $0.isPinned) }
        let patterns = analyzer.patterns(for: records, now: now)
        XCTAssertEqual(patterns.count, 1)
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [a, b], patterns: patterns,
                                     now: now, calendar: cal)
        let markers = pins.filter(\.kind.isMarker)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers[0].id, "marker-\(b.id.uuidString)")
        XCTAssertEqual(markers[0].opacity, 1)
        XCTAssertEqual(markers[0].caption, "2\u{00D7}")
        XCTAssertEqual(markers[0].accessibilityText, "Police marker, pattern, 2 sightings")
        // Friday: the pattern doesn't apply, both markers are 7+ days old, so nothing shows.
        let friday = LiveMapPins.build(start: point(north: 0, east: 0),
                                       end: point(north: 2000, east: 0),
                                       reports: [a, b], patterns: patterns,
                                       now: makeDate(2026, 11, 13, 8, 10), calendar: cal)
        XCTAssertFalse(friday.contains { $0.kind.isMarker })
    }
}

/// `LiveMapPins.markerVisibility` — the live Drive map's marker classification, driven by
/// `SightingAnalyzer` patterns and the warnings' window test.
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

    /// Thursday (weekday 5), usual window 08:00–08:10 (minutes 480–490).
    private func thursdayPattern(_ members: [LiveMapPins.Report], tag: MarkerTag = .police) -> SightingPattern {
        SightingPattern(clusterID: "c", center: members[0].point, tag: tag, weekday: 5,
                        hits: members.count, outOf: 4,
                        windowStartMinute: 480, windowEndMinute: 490,
                        totalReports: members.count, memberIDs: members.map(\.id))
    }

    private func classify(_ markers: [LiveMapPins.Report], patterns: [SightingPattern] = [], now: Date,
                          calendar: Calendar = testCalendar()) -> [LiveMapPins.ClassifiedMarker] {
        LiveMapPins.markerVisibility(markers: markers, patterns: patterns, now: now, calendar: calendar)
    }

    private func visibility(of r: LiveMapPins.Report,
                            in result: [LiveMapPins.ClassifiedMarker]) -> LiveMapPins.MarkerVisibility? {
        result.first { $0.id == r.id }?.visibility
    }

    // Thursday Nov 12 2026 (UTC test calendar). Members: Thu Nov 5 and Wed Nov 11 (1 day before).
    private lazy var older = report(0, makeDate(2026, 11, 5, 8, 0))
    private lazy var recent = report(60, makeDate(2026, 11, 11, 8, 5))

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

    func testPatternActiveNowGivesOnePatternPinAtNewestMarker() {
        let pattern = thursdayPattern([older, recent])
        let result = classify([older, recent], patterns: [pattern], now: makeDate(2026, 11, 12, 8, 5))
        XCTAssertEqual(result.count, 1, "one pin per cluster")
        XCTAssertEqual(result[0].visibility, .pattern(count: 2))
        XCTAssertEqual(result[0].id, recent.id)
        XCTAssertEqual(result[0].point, recent.point)
        XCTAssertEqual(Set(result[0].memberIDs), [older.id, recent.id])
        XCTAssertEqual(result[0].visibility.opacity, 1)
        XCTAssertEqual(result[0].visibility.caption, "2\u{00D7}")
        XCTAssertEqual(result[0].accessibilityText, "Police marker, pattern, 2 sightings")
    }

    func testSamePatternOnDifferentWeekdayFallsBackToAge() {
        let pattern = thursdayPattern([older, recent])
        // Friday Nov 13, same time of day.
        let result = classify([older, recent], patterns: [pattern], now: makeDate(2026, 11, 13, 8, 5))
        XCTAssertEqual(visibility(of: recent, in: result), .recent(daysAgo: 2))
        XCTAssertEqual(visibility(of: older, in: result), .hidden)
    }

    func testSamePatternOutsideTheWindowFallsBackToAge() {
        let pattern = thursdayPattern([older, recent])
        let result = classify([older, recent], patterns: [pattern], now: makeDate(2026, 11, 12, 17, 0))
        XCTAssertEqual(visibility(of: recent, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: older, in: result), .hidden)
    }

    func testWindowLeadAndTrailEdgesMatchTheWarnings() {
        XCTAssertEqual(SightingAnalyzer.warningLeadMinutes, 20)
        XCTAssertEqual(SightingAnalyzer.warningTrailMinutes, 15)
        let pattern = thursdayPattern([older, recent])
        func isPattern(_ h: Int, _ m: Int) -> Bool {
            let r = classify([older, recent], patterns: [pattern], now: makeDate(2026, 11, 12, h, m))
            return r.first?.visibility == .pattern(count: 2)
        }
        // Window 08:00–08:10, lead 20 → 07:40, trail 15 → 08:25.
        XCTAssertFalse(isPattern(7, 39))
        XCTAssertTrue(isPattern(7, 40))
        XCTAssertTrue(isPattern(8, 25))
        XCTAssertFalse(isPattern(8, 26))
        // The warnings use the same test at the same edges.
        var analyzer = SightingAnalyzer()
        analyzer.calendar = testCalendar()
        let here = pattern.center
        XCTAssertTrue(analyzer.warnings(for: [pattern], near: here, at: makeDate(2026, 11, 12, 7, 39)).isEmpty)
        XCTAssertEqual(analyzer.warnings(for: [pattern], near: here, at: makeDate(2026, 11, 12, 7, 40)).count, 1)
        XCTAssertEqual(analyzer.warnings(for: [pattern], near: here, at: makeDate(2026, 11, 12, 8, 25)).count, 1)
        XCTAssertTrue(analyzer.warnings(for: [pattern], near: here, at: makeDate(2026, 11, 12, 8, 26)).isEmpty)
    }

    func testPatternTagMustMatchMarkerTag() {
        let pattern = thursdayPattern([older, recent], tag: .speedTrap)
        let result = classify([older, recent], patterns: [pattern], now: makeDate(2026, 11, 12, 8, 5))
        XCTAssertEqual(visibility(of: recent, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: older, in: result), .hidden)
    }

    func testNoPatternsMeansNoPatternPinsEvenForCloseRepeats() {
        // Close markers on 2 days are not a pattern unless the analyzer says so.
        let a = report(0, makeDate(2026, 11, 11, 8))
        let b = report(20, makeDate(2026, 11, 12, 8))
        let result = classify([a, b], now: makeDate(2026, 11, 12, 9))
        XCTAssertEqual(visibility(of: a, in: result), .recent(daysAgo: 1))
        XCTAssertEqual(visibility(of: b, in: result), .recent(daysAgo: 0))
    }

    func testPinnedMarkerInsideActivePatternIsCoveredByThePatternPin() {
        let pinned = report(0, makeDate(2026, 10, 29, 8), pinned: true)
        let pattern = thursdayPattern([pinned, recent])
        let active = classify([pinned, recent], patterns: [pattern], now: makeDate(2026, 11, 12, 8, 5))
        XCTAssertEqual(active.count, 1, "no duplicate pin for the pinned member")
        XCTAssertEqual(active[0].visibility, .pattern(count: 2))
        // Inactive: the pinned marker is back as pinned, the other by its age.
        let inactive = classify([pinned, recent], patterns: [pattern], now: makeDate(2026, 11, 12, 18))
        XCTAssertEqual(visibility(of: pinned, in: inactive), .pinned)
        XCTAssertEqual(visibility(of: recent, in: inactive), .recent(daysAgo: 1))
    }

    func testAnalyzerPatternsDriveTheLiveMap() {
        // Real analyzer output: Thursdays Oct 29 and Nov 5 at about 08:00, about 60 m apart.
        let cal = testCalendar()
        var analyzer = SightingAnalyzer()
        analyzer.calendar = cal
        let a = report(0, makeDate(2026, 10, 29, 8, 0))
        let b = report(60, makeDate(2026, 11, 5, 8, 4))
        let lone = report(5000, makeDate(2026, 11, 5, 8, 0))
        let markers = [a, b, lone]
        let now = makeDate(2026, 11, 12, 8, 2)
        let records = markers.map { SightingRecord(id: $0.id, location: $0.point, timestamp: $0.timestamp,
                                                   tag: $0.tag, isPinned: $0.isPinned) }
        let patterns = analyzer.patterns(for: records, now: now)
        let result = classify(markers, patterns: patterns, now: now, calendar: cal)
        XCTAssertEqual(result.first?.visibility, .pattern(count: 2))
        XCTAssertEqual(result.first?.id, b.id)
        XCTAssertEqual(visibility(of: lone, in: result), .hidden)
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
        XCTAssertEqual(result.first { $0.id == two.id }?.accessibilityText, "Police marker, 2 days ago, faded")
        XCTAssertEqual(result.first { $0.id == today.id }?.accessibilityText, "Police marker, today, faded")
    }

    func testNearMidnightUsesCalendarDaysInTheCalendarsTimeZone() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        func nyDate(_ d: Int, _ h: Int, _ m: Int) -> Date {
            ny.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
        }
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
        let utc = classify([lateYesterday], now: now, calendar: testCalendar())
        XCTAssertEqual(utc.first?.visibility, .recent(daysAgo: 0))
    }

    func testFutureTimestampCountsAsToday() {
        let now = makeDate(2026, 11, 13, 12)
        let future = report(0, makeDate(2026, 11, 14, 9))
        XCTAssertEqual(classify([future], now: now).first?.visibility, .recent(daysAgo: 0))
    }

    func testExpiredOneOffsAreHiddenButPatternMembersStayOnThePin() {
        // Thursday Nov 12 08:05. Pattern members past 90 days still count on the pattern pin;
        // a one-off past 90 days is hidden as its own pin.
        let now = makeDate(2026, 11, 12, 8, 5)
        let expiredA = report(0, now.addingTimeInterval(-(MarkerExpiry.defaultLifetime + 86_400)))
        let expiredB = report(30, now.addingTimeInterval(-(MarkerExpiry.defaultLifetime + 2 * 86_400)))
        let fresh = report(60, makeDate(2026, 11, 11, 8))
        let expiredOneOff = report(5000, now.addingTimeInterval(-(MarkerExpiry.defaultLifetime + 86_400)), east: 400)
        let pattern = thursdayPattern([expiredA, expiredB, fresh])
        let result = classify([expiredA, expiredB, fresh, expiredOneOff], patterns: [pattern], now: now)
        XCTAssertEqual(visibility(of: fresh, in: result), .pattern(count: 3))
        XCTAssertEqual(Set(result.first { $0.id == fresh.id }?.memberIDs ?? []),
                       [expiredA.id, expiredB.id, fresh.id])
        XCTAssertEqual(visibility(of: expiredOneOff, in: result), .hidden)
        let pins = LiveMapPins.build(start: point(north: 0, east: 0), end: point(north: 2000, east: 0),
                                     reports: [expiredOneOff], patterns: [pattern],
                                     now: now, calendar: testCalendar())
        XCTAssertFalse(pins.contains { $0.kind.isMarker })
    }

    func testEveryMarkerIsAccountedForExactlyOnce() {
        let now = makeDate(2026, 11, 12, 8, 5)
        let markers = [older, recent, report(5000, makeDate(2026, 11, 12, 7)),
                       report(9000, makeDate(2026, 10, 1, 8), pinned: true),
                       report(9050, makeDate(2026, 11, 1, 8), tag: .hazard)]
        let result = classify(markers, patterns: [thursdayPattern([older, recent])], now: now)
        let all = result.flatMap(\.memberIDs)
        XCTAssertEqual(all.count, markers.count)
        XCTAssertEqual(Set(all), Set(markers.map(\.id)))
    }

    func testLivePointToPointDriveShowsDestination() {
        let start = point(north: 0, east: 0)
        let end = point(north: 0, east: 15_000)
        XCTAssertEqual(LiveMapPins.liveDestination(start: start, end: end), end)
        XCTAssertTrue(LiveMapPins.showsLiveDestination(start: start, end: end))
        let pins = LiveMapPins.build(start: start, end: LiveMapPins.liveDestination(start: start, end: end))
        XCTAssertEqual(pins.map(\.kind), [.start, .destination])
        XCTAssertEqual(pins[1].title, "End")
    }

    func testLiveWalkLapOmitsDestination() {
        // Walk/Run lap routes store start = end = the loop center, and a start/finish
        // line at the edge. The live End pin would sit mid-loop (03-walk-lap on df0cc04).
        let center = point(north: 0, east: 0)
        let line = TrackLine.across(center: point(north: 45, east: 0), headingDegrees: 90, width: 40)
        let layout = TrackLayout(startFinish: line, sectors: [], isTrackCircuit: false)
        XCTAssertNil(LiveMapPins.liveDestination(start: center, end: center, layout: layout))
        let pins = LiveMapPins.build(start: center,
                                     end: LiveMapPins.liveDestination(start: center, end: center, layout: layout))
        XCTAssertEqual(pins.map(\.kind), [.start])
        XCTAssertFalse(pins.contains(where: { $0.kind == .destination || $0.title == "End" }))
    }

    func testLiveTrackCircuitOmitsDestination() {
        let center = point(north: 0, east: 0)
        let line = TrackLine.across(center: center, headingDegrees: 0, width: 20)
        let layout = TrackLayout(startFinish: line, sectors: [], isTrackCircuit: true)
        XCTAssertNil(LiveMapPins.liveDestination(start: center, end: center, layout: layout))
        let pins = LiveMapPins.build(start: center,
                                     end: LiveMapPins.liveDestination(start: center, end: center, layout: layout))
        XCTAssertEqual(pins.map(\.kind), [.start])
        XCTAssertFalse(pins.contains(where: { $0.kind == .destination || $0.title == "End" }))
    }

    func testLiveLoopRouteOmitsDestination() {
        let start = point(north: 0, east: 0)
        let end = point(north: 40, east: 0) // well inside a 250 m geofence: a loop, not a destination
        XCTAssertNil(LiveMapPins.liveDestination(start: start, end: end))
        XCTAssertFalse(LiveMapPins.showsLiveDestination(start: start, end: end))
    }

    func testEndOnTheStartFinishLineIsNotADestination() {
        let line = TrackLine.across(center: point(north: 0, east: 0), headingDegrees: 90, width: 40)
        XCTAssertTrue(LiveMapPins.isWithinStartFinishArea(line.center, line: line))
        XCTAssertTrue(LiveMapPins.isWithinStartFinishArea(line.a, line: line))
        XCTAssertFalse(LiveMapPins.isWithinStartFinishArea(point(north: 200, east: 0), line: line))
    }

    func testSavedSummaryStillShowsEndOnALoopOrLap() {
        // Summaries call `build` with the stored end and do not go through `liveDestination`.
        let center = point(north: 0, east: 0)
        let midLoop = point(north: 45, east: 0)
        let savedLoop = LiveMapPins.build(start: center, end: midLoop)
        XCTAssertEqual(savedLoop.map(\.kind), [.start, .destination])
        XCTAssertEqual(savedLoop[1].title, "End")
        let savedSame = LiveMapPins.build(start: center, end: center)
        XCTAssertEqual(savedSame.map(\.kind), [.start, .destination])
    }

}
