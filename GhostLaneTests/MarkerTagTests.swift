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

    // MARK: - Expiry / fade (no deletion)

    func testUnpinnedExpiresAfterDefaultThirtyDays() {
        let placed = Date(timeIntervalSince1970: 0)
        let almost = placed.addingTimeInterval(MarkerExpiry.defaultLifetime - 1)
        let expired = placed.addingTimeInterval(MarkerExpiry.defaultLifetime)
        let later = placed.addingTimeInterval(MarkerExpiry.defaultLifetime + 3_600)
        XCTAssertEqual(MarkerExpiry.defaultLifetime, 30 * 24 * 60 * 60)
        XCTAssertTrue(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: almost))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: expired))
        XCTAssertFalse(MarkerExpiry.isVisible(pinned: false, timestamp: placed, now: later))
        // Data is not deleted: expiry is only a visibility predicate.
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
}
