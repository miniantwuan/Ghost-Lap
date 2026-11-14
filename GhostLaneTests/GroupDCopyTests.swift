import XCTest
@testable import GhostLane

/// Group (d): slop Highs (docs/slop-review.md) and the copy rule ("ghost" is the one name for the best run).
final class GroupDCopyTests: XCTestCase {
    private func pattern(weekday: Int = 3, hits: Int = 3, outOf: Int = 4) -> SightingPattern {
        SightingPattern(clusterID: "c", center: GeoPoint(latitude: 40, longitude: -74), weekday: weekday, hits: hits,
                        outOf: outOf, windowStartMinute: 420, windowEndMinute: 480, totalReports: 5)
    }

    func testWarningHeadlineIsShortAndRoundedDownToOneHundredMetres() {
        XCTAssertEqual(WarningCue.headline(distanceMeters: 437), "Police spot ~400 m")
        XCTAssertEqual(WarningCue.headline(distanceMeters: 1999), "Police spot ~1900 m")
        XCTAssertEqual(WarningCue.headline(distanceMeters: 40), "Police spot ~100 m")      // never "~0 m"
        XCTAssertFalse(WarningCue.headline(distanceMeters: 300).contains("?"))
    }

    func testShortSummaryIsOneGlanceableLine() {
        let analyzer = SightingAnalyzer()
        XCTAssertEqual(analyzer.shortSummary(for: pattern()), "3 of last 4 Tue")
        XCTAssertEqual(analyzer.shortSummary(for: pattern(weekday: 1, hits: 2, outOf: 3)), "2 of last 3 Sun")
        XCTAssertLessThan(analyzer.shortSummary(for: pattern()).count, analyzer.summary(for: pattern()).count)
    }

    func testNoOldNamesForTheGhostInUserFacingStrings() {
        let strings = [
            NotCountedReason.stoppedEarly.detail, NotCountedReason.paused.detail,
            DrivePolicy.saveAnywayNote, GhostDeltaStyle.caption(-5), GhostDeltaStyle.caption(5), GhostDeltaStyle.caption(0),
            GhostDeltaStyle.spoken(-5), GhostDeltaStyle.spoken(5), SearchPrivacy.note,
        ]
        for s in strings {
            for banned in ["best run", "personal best", "race the ghost", "race your"] {
                XCTAssertFalse(s.localizedCaseInsensitiveContains(banned), "\(banned) in: \(s)")
            }
            XCTAssertFalse(s.contains("PB"), s)
        }
        XCTAssertTrue(NotCountedReason.stoppedEarly.detail.contains("your ghost"))
        XCTAssertTrue(NotCountedReason.paused.detail.contains("your ghost"))
    }

    /// The privacy manifest ships in the app bundle: no tracking, no tracking domains, no location of any kind
    /// (driving data never leaves the phone), only the ad SDK's non-linked, non-tracking data types, and the one
    /// required-reason API the code uses (UserDefaults, CA92.1). See docs/privacy-policy.md.
    func testPrivacyManifestHasNoTrackingNoLocationAndOnlyAdData() throws {
        // Resolve symlinks (the Linux package links the tests folder), then walk up to the repo root.
        var dir = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent()
        var url = dir.appendingPathComponent("GhostLane/PrivacyInfo.xcprivacy")
        while !FileManager.default.fileExists(atPath: url.path), dir.path != "/" {
            dir = dir.deletingLastPathComponent()
            url = dir.appendingPathComponent("GhostLane/PrivacyInfo.xcprivacy")
        }
        // On the iOS Simulator the test process can read the host checkout through #filePath; on a physical
        // device it can't, so skip there (ci/check-ads.py checks the same manifest as a Codemagic step).
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw XCTSkip("repo checkout not readable from this device; ci/check-ads.py covers PrivacyInfo.xcprivacy")
        }
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((plist["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        let collected = try XCTUnwrap(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let types = Set(collected.compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        XCTAssertEqual(types, [
            "NSPrivacyCollectedDataTypeDeviceID",
            "NSPrivacyCollectedDataTypeAdvertisingData",
            "NSPrivacyCollectedDataTypeProductInteraction",
            "NSPrivacyCollectedDataTypeCrashData",
            "NSPrivacyCollectedDataTypePerformanceData",
            "NSPrivacyCollectedDataTypeOtherDiagnosticData",
        ])
        XCTAssertFalse(types.contains { $0.contains("Location") }, "location must never be declared as collected")
        for entry in collected {
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, false)
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
            XCTAssertFalse((entry["NSPrivacyCollectedDataTypePurposes"] as? [String] ?? []).isEmpty)
        }
        let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(apis.count, 1)
        XCTAssertEqual(apis.first?["NSPrivacyAccessedAPIType"] as? String, "NSPrivacyAccessedAPICategoryUserDefaults")
        XCTAssertEqual(apis.first?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }
}
