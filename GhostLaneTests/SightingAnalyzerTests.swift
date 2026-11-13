import XCTest
@testable import GhostLane

final class SightingAnalyzerTests: XCTestCase {
    private let cal = testCalendar()
    private var analyzer: SightingAnalyzer {
        var a = SightingAnalyzer()
        a.calendar = cal
        return a
    }

    // Spot A, and spot B roughly 5 km north.
    private let spotA = GeoPoint(latitude: 40.7000, longitude: -74.0000)
    private let spotB = GeoPoint(latitude: 40.7450, longitude: -74.0000)

    /// Move a point by roughly `meters` north.
    private func north(_ p: GeoPoint, _ meters: Double) -> GeoPoint {
        GeoPoint(latitude: p.latitude + meters / 111_190, longitude: p.longitude)
    }

    func testClusteringGroupsWithin300mAndSeparatesFarSpots() {
        let t = makeDate(2026, 10, 6, 7, 0)
        let sightings = [
            SightingRecord(location: spotA, timestamp: t),
            SightingRecord(location: north(spotA, 120), timestamp: t.addingTimeInterval(60)),
            SightingRecord(location: north(spotA, -150), timestamp: t.addingTimeInterval(120)),
            SightingRecord(location: spotB, timestamp: t.addingTimeInterval(180))
        ]
        let clusters = analyzer.cluster(sightings)
        XCTAssertEqual(clusters.count, 2)
        XCTAssertEqual(clusters[0].count, 3)
        XCTAssertEqual(clusters[1].count, 1)
        XCTAssertLessThan(clusters[0].center.distance(to: spotA), 150)
    }

    func testClusteringEmpty() {
        XCTAssertTrue(analyzer.cluster([]).isEmpty)
        XCTAssertTrue(analyzer.patterns(for: [], now: makeDate(2026, 10, 28, 7)).isEmpty)
    }

    func testPastOccurrencesAreStrictlyBeforeToday() {
        // Today is Tuesday Oct 27, 2026: last four Tuesdays are Oct 20, 13, 6 and Sep 29.
        let days = analyzer.pastOccurrences(of: 3, count: 4, before: makeDate(2026, 10, 27, 7, 30))
        XCTAssertEqual(days, [makeDate(2026, 10, 20), makeDate(2026, 10, 13), makeDate(2026, 10, 6), makeDate(2026, 9, 29)])
    }

    func testRecurringTuesdayPatternThreeOfFour() throws {
        // Reports near spot A on Tuesdays Oct 20, 13, 6 (not Sep 29), between 7:05 and 7:40.
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10)),
            SightingRecord(location: north(spotA, 80), timestamp: makeDate(2026, 10, 13, 7, 40)),
            SightingRecord(location: north(spotA, -60), timestamp: makeDate(2026, 10, 6, 7, 5)),
            // Noise: a Wednesday report and a far-away one-off.
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 14, 17, 0)),
            SightingRecord(location: spotB, timestamp: makeDate(2026, 10, 20, 9, 0))
        ]
        let now = makeDate(2026, 10, 27, 7, 0)
        let patterns = analyzer.patterns(for: s, now: now)
        let tuesday = try XCTUnwrap(patterns.first { $0.weekday == 3 && $0.center.distance(to: spotA) < 300 })
        XCTAssertEqual(tuesday.hits, 3)
        XCTAssertEqual(tuesday.outOf, 4)
        XCTAssertEqual(tuesday.windowStartMinute, 7 * 60 + 5, accuracy: 0.01)
        XCTAssertEqual(tuesday.windowEndMinute, 7 * 60 + 40, accuracy: 0.01)
        // Single-day reports must not form patterns (minimumHits = 2).
        XCTAssertNil(patterns.first { $0.weekday == 4 })
        XCTAssertNil(patterns.first { $0.center.distance(to: spotB) < 300 })

        let text = analyzer.summary(for: tuesday)
        XCTAssertTrue(text.contains("3 of the last 4 Tuesdays"), text)
        XCTAssertTrue(text.contains("7:00 AM"), text)
        XCTAssertTrue(text.contains("8:00 AM") || text.contains("7:45 AM"), text)
    }

    func testTwoReportsSameDayCountOnce() {
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10)),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 20))
        ]
        XCTAssertTrue(analyzer.patterns(for: s, now: makeDate(2026, 10, 27, 7)).isEmpty)
    }

    func testReportsOutsideSameWindowDoNotCombine() {
        // Same Tuesday spot, but one report in the morning and one in the evening: no 1-hour window has 2 days.
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10)),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 13, 17, 30))
        ]
        XCTAssertTrue(analyzer.patterns(for: s, now: makeDate(2026, 10, 27, 7)).isEmpty)
    }

    func testReportsOlderThanFourOccurrencesAreIgnored() {
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 6, 7, 10)),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 9, 22, 7, 10)) // 5th Tuesday back
        ]
        XCTAssertTrue(analyzer.patterns(for: s, now: makeDate(2026, 10, 27, 7)).isEmpty)
    }

    func testWarningsMatchWeekdayTimeAndDistance() throws {
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10)),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 13, 7, 40))
        ]
        let a = analyzer
        let patterns = a.patterns(for: s, now: makeDate(2026, 10, 27, 6, 0))
        XCTAssertEqual(patterns.count, 1)

        let nearby = north(spotA, -1500)
        // Tuesday 7:15, 1.5 km away: warn.
        XCTAssertEqual(a.warnings(for: patterns, near: nearby, at: makeDate(2026, 10, 27, 7, 15)).count, 1)
        // 20 minutes before the window: still warn (lead time).
        XCTAssertEqual(a.warnings(for: patterns, near: nearby, at: makeDate(2026, 10, 27, 6, 55)).count, 1)
        // Way too early.
        XCTAssertTrue(a.warnings(for: patterns, near: nearby, at: makeDate(2026, 10, 27, 5, 0)).isEmpty)
        // Wrong weekday (Wednesday).
        XCTAssertTrue(a.warnings(for: patterns, near: nearby, at: makeDate(2026, 10, 28, 7, 15)).isEmpty)
        // Too far away (5 km).
        XCTAssertTrue(a.warnings(for: patterns, near: spotB, at: makeDate(2026, 10, 27, 7, 15)).isEmpty)
        let w = try XCTUnwrap(a.warnings(for: patterns, near: nearby, at: makeDate(2026, 10, 27, 7, 15)).first)
        XCTAssertEqual(w.distanceMeters, 1500, accuracy: 30)
    }

    func testMixedTagsAtTheSameSpotAreSeparatePatterns() {
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10), tag: .police),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 13, 7, 10), tag: .police),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 15), tag: .hazard),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 13, 7, 15), tag: .hazard),
        ]
        let patterns = analyzer.patterns(for: s, now: makeDate(2026, 10, 27, 7, 0))
        XCTAssertEqual(patterns.count, 2)
        let tags = Set(patterns.map { $0.tag })
        XCTAssertEqual(tags, [.police, .hazard])
        XCTAssertEqual(Set(patterns.map(\.id)).count, 2)
    }

    func testExpiredRecordsAreNotFilteredInsidePatterns() {
        // Filtering expiry is the caller's job (the view / refreshPatterns). A Sept record
        // older than 30 days is still considered when the caller passes it.
        let s = [
            SightingRecord(location: spotA, timestamp: makeDate(2026, 10, 20, 7, 10)),
            SightingRecord(location: spotA, timestamp: makeDate(2026, 9, 15, 7, 10)),
        ]
        let now = makeDate(2026, 10, 27, 7, 0)
        XCTAssertEqual(analyzer.cluster(s).first?.count, 2)
        // Not enough lookback hits for a pattern (only one of the last 4 Tuesdays is Oct 20;
        // Sept 15 is a Tuesday five-plus weeks back). Just assert the function accepts them.
        _ = analyzer.patterns(for: s, now: now)
    }
}
