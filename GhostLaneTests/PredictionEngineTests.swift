import XCTest
@testable import GhostLane

final class PredictionEngineTests: XCTestCase {
    // Calendar facts used below (2026): Mon Oct 5, Tue Oct 6, Wed Oct 7 ... Tue Oct 27, Wed Oct 28.
    // Sat Oct 10, Sun Oct 11.
    private let cal = testCalendar()

    private func weekdayDrives(hour: Int, minute: Int = 0, duration: TimeInterval,
                               days: [Int] = [5, 6, 7, 8, 9, 12, 13, 14, 15, 16]) -> [DriveRecord] {
        days.map { DriveRecord(departure: makeDate(2026, 10, $0, hour, minute), duration: duration) }
    }

    func testNoHistoryReturnsNil() {
        let engine = PredictionEngine(drives: [], calendar: cal)
        XCTAssertNil(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 7, 0)))
        XCTAssertNil(engine.leaveLaterAdvice(from: makeDate(2026, 10, 28, 7, 0)))
    }

    func testConstantDurationPredictsThatDuration() throws {
        let engine = PredictionEngine(drives: weekdayDrives(hour: 7, duration: 6600), calendar: cal)
        let p = try XCTUnwrap(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 7, 5)))
        XCTAssertEqual(p.duration, 6600, accuracy: 0.001)
        XCTAssertEqual(p.spread, 0, accuracy: 0.001)
        XCTAssertFalse(p.isLowConfidence)
        // Constant durations: waiting can never get you there earlier.
        XCTAssertNil(engine.leaveLaterAdvice(from: makeDate(2026, 10, 28, 7, 5)))
    }

    func testWeekendDrivesAreIgnoredForWeekdayQueries() {
        // Only Saturday/Sunday history.
        let drives = [10, 11, 17, 18].map {
            DriveRecord(departure: makeDate(2026, 10, $0, 7, 0), duration: 5000)
        }
        let engine = PredictionEngine(drives: drives, calendar: cal)
        XCTAssertNil(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 7, 0))) // Wednesday
        XCTAssertNotNil(engine.predictDuration(departingAt: makeDate(2026, 10, 24, 7, 0))) // Saturday
    }

    func testKernelFavorsNearbyTimeOfDay() throws {
        let drives = weekdayDrives(hour: 7, duration: 6000) + weekdayDrives(hour: 11, duration: 9000)
        let engine = PredictionEngine(drives: drives, calendar: cal)
        let early = try XCTUnwrap(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 7, 10)))
        let late = try XCTUnwrap(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 10, 50)))
        XCTAssertEqual(early.duration, 6000, accuracy: 60)
        XCTAssertEqual(late.duration, 9000, accuracy: 60)
    }

    func testSameWeekdayIsWeightedHigher() throws {
        // Tuesdays are fast (5000 s), the other weekdays slower (6000 s), same departure time.
        let tuesdays = weekdayDrives(hour: 7, duration: 5000, days: [6, 13, 20])
        let others = weekdayDrives(hour: 7, duration: 6000, days: [7, 8, 9])
        let engine = PredictionEngine(drives: tuesdays + others, calendar: cal)
        let tuesday = try XCTUnwrap(engine.predictDuration(departingAt: makeDate(2026, 10, 27, 7, 0)))
        // Plain mean would be 5500; weighting Tuesdays 2.5x gives (3*2.5*5000 + 3*6000)/(7.5+3).
        XCTAssertEqual(tuesday.duration, (3 * 2.5 * 5000 + 3 * 6000) / 10.5, accuracy: 0.01)
        XCTAssertLessThan(tuesday.duration, 5500)
    }

    func testFarFromAnyDriveFallsBackWithLowConfidence() throws {
        let engine = PredictionEngine(drives: weekdayDrives(hour: 7, duration: 6000), calendar: cal)
        let p = try XCTUnwrap(engine.predictDuration(departingAt: makeDate(2026, 10, 28, 19, 0)))
        XCTAssertTrue(p.isLowConfidence)
        XCTAssertEqual(p.duration, 6000, accuracy: 0.01)
    }

    func testTimelineCoversHorizonAndMatchesPointPredictions() throws {
        let drives = weekdayDrives(hour: 7, duration: 7200) + weekdayDrives(hour: 8, duration: 5400)
        let engine = PredictionEngine(drives: drives, calendar: cal)
        let now = makeDate(2026, 10, 28, 7, 0)
        let line = engine.timeline(from: now)
        XCTAssertEqual(line.count, 61)
        XCTAssertEqual(line.first?.minutesFromNow, 0)
        XCTAssertEqual(line.last?.minutesFromNow, 60)
        for p in line {
            let single = try XCTUnwrap(engine.predictDuration(departingAt: p.departure))
            XCTAssertEqual(p.duration, single.duration, accuracy: 0.001)
            XCTAssertEqual(p.arrival, p.departure.addingTimeInterval(p.duration))
        }
    }

    func testLeaveLaterAdviceFindsLatestDepartureWithNoLaterArrival() throws {
        // Heavy traffic at 7:00 (3h), free-flowing from 7:30 on (1h): leaving a bit later arrives sooner.
        let drives = weekdayDrives(hour: 7, duration: 10800)
            + weekdayDrives(hour: 7, minute: 30, duration: 3600)
            + weekdayDrives(hour: 8, duration: 3600)
        let engine = PredictionEngine(drives: drives, calendar: cal)
        let now = makeDate(2026, 10, 28, 7, 0)
        let advice = try XCTUnwrap(engine.leaveLaterAdvice(from: now))
        let line = engine.timeline(from: now)
        let arrivalNow = try XCTUnwrap(line.first).arrival

        XCTAssertGreaterThan(advice.minutesFromNow, 0)
        XCTAssertLessThanOrEqual(advice.arrival, arrivalNow)
        XCTAssertEqual(advice.arrivalIfLeaveNow, arrivalNow)
        // Brute force: no later departure within the horizon also arrives in time.
        for p in line where p.minutesFromNow > advice.minutesFromNow {
            XCTAssertGreaterThan(p.arrival, arrivalNow)
        }
    }

    func testToleranceAllowsSlightlyLaterArrival() {
        // Duration shrinks by 30 s per minute of waiting: arrival creeps later by 30 s/min.
        var drives: [DriveRecord] = []
        for h in 0..<10 {
            drives.append(DriveRecord(departure: makeDate(2026, 10, 5 + (h % 5), 7, h * 6), duration: 6000 - Double(h) * 180))
        }
        var strict = PredictionConfig()
        strict.arrivalToleranceSeconds = 0
        var loose = PredictionConfig()
        loose.arrivalToleranceSeconds = 600
        let now = makeDate(2026, 10, 28, 7, 0)
        let a = PredictionEngine(drives: drives, calendar: cal, config: strict).leaveLaterAdvice(from: now)
        let b = PredictionEngine(drives: drives, calendar: cal, config: loose).leaveLaterAdvice(from: now)
        XCTAssertGreaterThanOrEqual(b?.minutesFromNow ?? 0, a?.minutesFromNow ?? 0)
    }

    func testRouteStats() throws {
        let drives = [
            DriveRecord(departure: makeDate(2026, 10, 5, 7), duration: 6000),
            DriveRecord(departure: makeDate(2026, 10, 6, 7), duration: 7000),
            DriveRecord(departure: makeDate(2026, 10, 7, 7), duration: 8000)
        ]
        let stats = try XCTUnwrap(RouteStats(drives: drives))
        XCTAssertEqual(stats.count, 3)
        XCTAssertEqual(stats.best, 6000)
        XCTAssertEqual(stats.worst, 8000)
        XCTAssertEqual(stats.average, 7000, accuracy: 0.001)
        XCTAssertEqual(stats.bestID, drives[0].id)
        XCTAssertNil(RouteStats(drives: []))
    }

    func testFormatting() {
        XCTAssertEqual(TimeUtils.durationString(6720), "1h 52m")
        XCTAssertEqual(TimeUtils.clockString(minuteOfDay: 7 * 60 + 5), "7:05 AM")
        XCTAssertEqual(TimeUtils.clockString(minuteOfDay: 12 * 60), "12:00 PM")
        XCTAssertEqual(TimeUtils.clockString(minuteOfDay: 24 * 60 + 30), "12:30 AM")
        XCTAssertEqual(TimeUtils.signedDeltaString(-72), "-1:12")
        XCTAssertEqual(TimeUtils.signedDeltaString(45), "+0:45")
    }

    func testDriveSummaryTitleIsLocaleSafe() {
        let calendar = testCalendar()
        let departure = makeDate(2026, 11, 11, 6, 50)
        let arrival = makeDate(2026, 11, 11, 7, 35)
        let us = TimeUtils.driveSummaryTitle(departure: departure, arrival: arrival,
                                             locale: Locale(identifier: "en_US"), calendar: calendar)
        XCTAssertTrue(us.contains("·"), us)
        XCTAssertTrue(us.contains("11"), us)
        XCTAssertTrue(us.contains("6:50") || us.contains("06:50"), us)
        XCTAssertTrue(us.contains("7:35") || us.contains("07:35"), us)
        XCTAssertTrue(us.localizedCaseInsensitiveContains("wed"), us)
        XCTAssertTrue(us.localizedCaseInsensitiveContains("nov"), us)

        let de = TimeUtils.driveSummaryTitle(departure: departure, arrival: arrival,
                                             locale: Locale(identifier: "de_DE"), calendar: calendar)
        XCTAssertTrue(de.contains("11"), de)
        XCTAssertNotEqual(us, de, "German and US titles should differ if formatters honor locale")
    }
}
