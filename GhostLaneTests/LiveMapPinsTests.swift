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

    func testAgedVisibleMarkerFades() {
        let placed = Date(timeIntervalSince1970: 0)
        let now = placed.addingTimeInterval(MarkerExpiry.defaultLifetime / 2)
        let report = LiveMapPins.Report(id: UUID(), point: point(north: 500, east: 0),
                                        timestamp: placed, tag: .hazard)
        let pins = LiveMapPins.build(start: point(north: 0, east: 0),
                                     end: point(north: 2000, east: 0),
                                     reports: [report],
                                     now: now)
        let marker = pins.first { $0.kind.isMarker }!
        XCTAssertEqual(marker.opacity, (1 + MarkerExpiry.minimumOpacity) / 2, accuracy: 0.02)
        XCTAssertLessThan(marker.opacity, 1)
        XCTAssertGreaterThan(marker.opacity, MarkerExpiry.minimumOpacity)
    }
}
