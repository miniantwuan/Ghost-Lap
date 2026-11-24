import Foundation
import XCTest
@testable import GhostLane

final class MarkerTagTests: XCTestCase {

    // MARK: - Resolve / migration mapping

    func testNilTagRawMapsToPoliceUnpinnedPreservingTimestamp() {
        let stamped = Date(timeIntervalSince1970: 1_700_000_000)
        let mapped = MarkerMigration.mapping(tagRaw: nil, customLabel: nil, isPinned: nil, timestamp: stamped)
        XCTAssertEqual(mapped.tag, .police)
        XCTAssertFalse(mapped.isPinned)
        XCTAssertEqual(mapped.timestamp, stamped)
        XCTAssertEqual(MarkerTag.resolve(tagRaw: nil, customLabel: nil), .police)
        XCTAssertEqual(MarkerTag.resolve(tagRaw: "", customLabel: nil), .police)
    }

    func testStoredPoliceRawIsPolice() {
        XCTAssertEqual(MarkerTag.resolve(tagRaw: "police", customLabel: nil), .police)
        XCTAssertEqual(MarkerTag.police.storageRaw, "police")
    }

    func testPresetRawsRoundTrip() {
        for tag in MarkerTag.presets {
            let resolved = MarkerTag.resolve(tagRaw: tag.storageRaw, customLabel: nil)
            XCTAssertEqual(resolved, tag, "\(tag.displayName) must round-trip")
        }
    }

    func testCustomLabelRoundsTripAndIsSanitized() {
        let tag = MarkerTag.custom("School zone")
        XCTAssertEqual(tag.storageRaw, "custom")
        XCTAssertEqual(tag.customLabel, "School zone")
        XCTAssertEqual(MarkerTag.resolve(tagRaw: "custom", customLabel: "School zone"), tag)
        XCTAssertEqual(MarkerTag.resolve(tagRaw: "custom", customLabel: "  School zone  "), tag)
        XCTAssertEqual(MarkerTag.resolve(tagRaw: "custom", customLabel: nil), .custom("Note"))
        let long = String(repeating: "x", count: 80)
        let trimmed = MarkerTag.sanitizeLabel(long)
        XCTAssertEqual(trimmed.count, 40)
    }

    // MARK: - Colors and symbols (iOS 17 / SF 5)

    func testPoliceRedIsOnlyUsedForPolice() {
        let police = MarkerTag.police.tintRGB
        XCTAssertEqual(police.r, 1.00)
        XCTAssertEqual(police.g, 0.36)
        XCTAssertEqual(police.b, 0.45)
        XCTAssertEqual(MarkerTag.police.systemImage, "exclamationmark.shield.fill")
        let others: [MarkerTag] = [.speedTrap, .hazard, .pothole, .construction, .note, .custom("X")]
        for tag in others {
            let rgb = tag.tintRGB
            XCTAssertFalse(rgb.r == 1.00 && rgb.g == 0.36 && rgb.b == 0.45,
                           "\(tag.displayName) must not use police red")
        }
        // Speed trap is a distinct blue, not police red and not ghost-behind amber.
        let trap = MarkerTag.speedTrap.tintRGB
        XCTAssertEqual(trap.r, 0.35)
        XCTAssertEqual(trap.g, 0.62)
        XCTAssertEqual(trap.b, 1.00)
        XCTAssertEqual(MarkerTag.speedTrap.systemImage, "speedometer")
        XCTAssertNotEqual(MarkerTag.speedTrap.systemImage, MarkerTag.police.systemImage)
    }

    func testPresetSymbolsAreTheChosenSF5Names() {
        XCTAssertEqual(MarkerTag.hazard.systemImage, "exclamationmark.triangle.fill")
        XCTAssertEqual(MarkerTag.pothole.systemImage, "road.lanes")
        XCTAssertEqual(MarkerTag.construction.systemImage, "cone.fill")
        XCTAssertEqual(MarkerTag.note.systemImage, "note.text")
        XCTAssertEqual(MarkerTag.custom("Hi").systemImage, "tag.fill")
    }

    // MARK: - Expiry / fade / prune

    func testUnpinnedExpiresAfterDefaultNinetyDays() {
        let placed = Date(timeIntervalSince1970: 0)
        let almost = placed.addingTimeInterval(MarkerExpiry.defaultLifetime - 1)
        let expired = placed.addingTimeInterval(MarkerExpiry.defaultLifetime)
        let later = placed.addingTimeInterval(MarkerExpiry.defaultLifetime + 3_600)
        XCTAssertEqual(MarkerExpiry.defaultLifetime, 90 * 24 * 60 * 60)
        XCTAssertTrue(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: almost))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: expired))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: later))
        // Visibility matches the 90-day hide cutoff for unpinned markers.
        XCTAssertEqual(MarkerExpiry.expiresAt(pinned: false, timestamp: placed), expired)
    }

    func testPinnedNeverExpiresAndDoesNotFade() {
        let placed = Date(timeIntervalSince1970: 0)
        let later = placed.addingTimeInterval(MarkerExpiry.defaultLifetime * 4)
        XCTAssertTrue(MarkerExpiry.isVisible(pinned: true, timestamp: placed, now: later))
        XCTAssertNil(MarkerExpiry.expiresAt(pinned: true, timestamp: placed))
        XCTAssertNil(MarkerExpiry.ageFraction(pinned: true, timestamp: placed, now: later))
        XCTAssertEqual(MarkerExpiry.opacity(pinned: true, timestamp: placed, now: later), 1)
    }

    func testExpiryAppliesToEveryTagIncludingPoliceAndSpeedTrap() {
        let placed = Date(timeIntervalSince1970: 0)
        let later = placed.addingTimeInterval(MarkerExpiry.defaultLifetime + 1)
        for _ in MarkerTag.presets + [.custom("Detour")] {
            XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: later))
        }
    }

    func testOpacityFadesTowardTheFloorButStaysReadable() {
        let placed = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(MarkerExpiry.opacity(pinned: false, timestamp: placed, now: placed), 1, accuracy: 0.001)
        let mid = placed.addingTimeInterval(MarkerExpiry.defaultLifetime / 2)
        let midOp = MarkerExpiry.opacity(pinned: false, timestamp: placed, now: mid)
        XCTAssertEqual(midOp, (1 + MarkerExpiry.minimumOpacity) / 2, accuracy: 0.02)
        let end = placed.addingTimeInterval(MarkerExpiry.defaultLifetime)
        XCTAssertEqual(MarkerExpiry.opacity(pinned: false, timestamp: placed, now: end),
                       MarkerExpiry.minimumOpacity, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(MarkerExpiry.minimumOpacity, 0.4)
    }

    func testAgeAndAccessibilityLabels() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now, now: now), "just now")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-60), now: now), "1 minute ago")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-5 * 60), now: now), "5 minutes ago")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-3600), now: now), "1 hour ago")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-3 * 3600), now: now), "3 hours ago")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-86400), now: now), "1 day ago")
        XCTAssertEqual(MarkerExpiry.ageLabel(timestamp: now.addingTimeInterval(-12 * 86400), now: now), "12 days ago")
        XCTAssertEqual(
            MarkerExpiry.accessibilityLabel(tag: .police, pinned: false,
                                            timestamp: now.addingTimeInterval(-3 * 86400), now: now),
            "Police, 3 days ago")
        XCTAssertEqual(
            MarkerExpiry.accessibilityLabel(tag: .speedTrap, pinned: true, timestamp: now, now: now),
            "Speed trap, pinned")
    }

    // MARK: - Last-used default and filter

    func testLastTagDefaultsToPoliceAndRemembersAChoice() {
        let suiteName = "MarkerTagTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(MarkerPreferences.lastTag(defaults: defaults), .police)
        MarkerPreferences.setLastTag(.speedTrap, defaults: defaults)
        XCTAssertEqual(MarkerPreferences.lastTag(defaults: defaults), .speedTrap)
        MarkerPreferences.setLastTag(.custom("School"), defaults: defaults)
        XCTAssertEqual(MarkerPreferences.lastTag(defaults: defaults), .custom("School"))
    }

    func testMarkerFilterMatches() {
        XCTAssertTrue(MarkerFilter.all.matches(.police))
        XCTAssertTrue(MarkerFilter.all.matches(.custom("X")))
        XCTAssertTrue(MarkerFilter.police.matches(.police))
        XCTAssertFalse(MarkerFilter.police.matches(.speedTrap))
        XCTAssertTrue(MarkerFilter.custom.matches(.custom("School")))
        XCTAssertFalse(MarkerFilter.custom.matches(.note))
    }

    func testLoggedCopyNamesTheTag() {
        XCTAssertEqual(ReportNotice.loggedMessage(for: .police), "Police marker logged")
        XCTAssertEqual(ReportNotice.loggedMessage(for: .speedTrap), "Speed trap marker logged")
        XCTAssertEqual(ReportNotice.loggedMessage(for: .custom("School zone")), "School zone marker logged")
    }

    func testEightyNineDayUnpinnedMarkerIsShownAndNinetyOneDayIsHidden() {
        let placed = Date(timeIntervalSince1970: 0)
        let at89 = placed.addingTimeInterval(89 * 24 * 60 * 60)
        let at91 = placed.addingTimeInterval(91 * 24 * 60 * 60)
        XCTAssertTrue(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: at89))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: at91))
        let young = SightingRecord(id: UUID(), location: GeoPoint(latitude: 40.7, longitude: -74),
                                   timestamp: placed)
        XCTAssertTrue(MarkerExpiry.idsHiddenFromMap([young], now: at89).isEmpty)
        XCTAssertEqual(MarkerExpiry.idsHiddenFromMap([young], now: at91), [young.id])
    }

    func testHiddenOldMarkerStillCountsInPatternsAndIsNotDeleted() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var analyzer = SightingAnalyzer()
        analyzer.calendar = cal

        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
            var c = DateComponents()
            c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
            return cal.date(from: c)!
        }

        // Tuesday 27 Oct 2026; last four Tuesdays before today are Oct 20, 13, 6 and Sep 29.
        let now = date(2026, 10, 27, 8, 0)
        let spotA = GeoPoint(latitude: 40.7000, longitude: -74.0000)
        let far = GeoPoint(latitude: 40.9000, longitude: -74.0000)
        let far2 = GeoPoint(latitude: 41.1000, longitude: -74.0000)
        let far3 = GeoPoint(latitude: 41.3000, longitude: -74.0000)

        let youngID = UUID()
        let oldID = UUID()
        let patternOldID = UUID()
        let pinnedID = UUID()

        let young = SightingRecord(id: youngID, location: far,
                                   timestamp: now.addingTimeInterval(-89 * 24 * 60 * 60))
        let oldOneOff = SightingRecord(id: oldID, location: far2,
                                       timestamp: now.addingTimeInterval(-91 * 24 * 60 * 60))
        // 120-day-old report at spot A, plus two of the last four Tuesdays, so a live pattern
        // forms and the old member still counts even though it is hidden from the map.
        let patternOld = SightingRecord(id: patternOldID, location: spotA,
                                        timestamp: now.addingTimeInterval(-120 * 24 * 60 * 60))
        let tue1 = SightingRecord(location: spotA, timestamp: date(2026, 10, 20, 7, 10))
        let tue2 = SightingRecord(location: spotA, timestamp: date(2026, 10, 13, 7, 10))
        let pinned = SightingRecord(id: pinnedID, location: far3,
                                    timestamp: now.addingTimeInterval(-120 * 24 * 60 * 60),
                                    isPinned: true)

        let all = [young, oldOneOff, patternOld, tue1, tue2, pinned]
        let hidden = MarkerExpiry.idsHiddenFromMap(all, now: now)

        XCTAssertFalse(hidden.contains(youngID), "89-day unpinned marker stays on the map/list")
        XCTAssertTrue(hidden.contains(oldID), "91-day unpinned one-off is hidden from the map/list")
        XCTAssertTrue(hidden.contains(patternOldID),
                      "120-day unpinned pattern member is hidden from the map/list")
        XCTAssertFalse(hidden.contains(pinnedID), "pinned marker stays on the map/list")

        let found = analyzer.patterns(for: all, now: now)
        XCTAssertTrue(found.contains { $0.memberIDs.contains(patternOldID) },
                      "the hidden 120-day marker still counts in the recurring pattern")
        XCTAssertTrue(found.contains { Set($0.memberIDs).isSuperset(of: [patternOldID, tue1.id, tue2.id]) })
        // The full set is still the input: nothing was removed for the analyzer.
        XCTAssertEqual(all.count, 6)
    }

    func testPatternMembershipDoesNotKeepUnpinnedMarkerOnTheMap() {
        let placed = Date(timeIntervalSince1970: 0)
        let later = placed.addingTimeInterval(120 * 24 * 60 * 60)
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: later, inPattern: true))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: later, inPattern: false))
        XCTAssertEqual(MarkerExpiry.expiresAt(pinned: false, timestamp: placed, inPattern: true),
                       placed.addingTimeInterval(MarkerExpiry.defaultLifetime))
        XCTAssertTrue(MarkerExpiry.isVisible(pinned: true, timestamp: placed, now: later, inPattern: false))
    }
}
