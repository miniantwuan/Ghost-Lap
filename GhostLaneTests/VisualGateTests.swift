import Foundation
import XCTest
@testable import GhostLane

/// The accessibility identifiers and DEBUG launch arguments the GhostLaneUITests visual gate relies on.
final class VisualGateTests: XCTestCase {
    func testIdentifiersAreUniqueAndNonEmpty() {
        let ids = AccessibilityID.all
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains(where: \.isEmpty))
    }

    func testRequiredIdentifiers() {
        XCTAssertEqual(AccessibilityID.tabBar, "tabBar")
        XCTAssertEqual(AccessibilityID.driveStopButton, "driveStopButton")
        XCTAssertEqual(AccessibilityID.dropMarkerButton, "dropMarkerButton")
        XCTAssertEqual(AccessibilityID.modeHoldOverlay, "modeHoldOverlay")
    }

    func testEveryTabHasItsOwnIdentifier() {
        let tabs = RootTab.allCases.map(AccessibilityID.tab)
        XCTAssertEqual(Set(tabs).count, RootTab.allCases.count)
        XCTAssertTrue(tabs.allSatisfy { $0.hasPrefix("tab.") })
        XCTAssertEqual(AccessibilityID.tab(.drive), "tab.drive")
    }

    func testEveryTabRootHasItsOwnIdentifier() {
        let roots = RootTab.allCases.map(AccessibilityID.tabRoot)
        XCTAssertEqual(Set(roots).count, RootTab.allCases.count)
        XCTAssertTrue(roots.allSatisfy { $0.hasPrefix("root.") })
        XCTAssertEqual(AccessibilityID.tabRoot(.history), "root.history")
        XCTAssertTrue(AccessibilityID.all.contains("root.history"))
    }

    func testStartButtonHasAStableIdentifier() {
        XCTAssertEqual(AccessibilityID.driveStartButton, "driveStartButton")
        XCTAssertTrue(AccessibilityID.all.contains(AccessibilityID.driveStartButton))
    }

    /// The pill highlights exactly the selected tab, whatever the mode, hold or demo state (52333be showed Drive
    /// highlighted over every other tab).
    func testPillHighlightsExactlyTheSelectedTab() {
        for selected in RootTab.allCases {
            XCTAssertEqual(TabBarHighlight.highlighted(selected: selected), [selected])
            for item in RootTab.allCases {
                XCTAssertEqual(TabBarHighlight.isHighlighted(item, selected: selected), item == selected)
            }
        }
        for selected in RootTab.allCases where selected != .drive {
            XCTAssertFalse(TabBarHighlight.isHighlighted(.drive, selected: selected),
                           "Drive is not highlighted while \(selected) is selected")
        }
        XCTAssertTrue(TabBarHighlight.isHighlighted(.drive, selected: .drive))
    }

    /// The corner buttons sit one 8 pt gap above the band, and the map keeps its full height.
    func testCornerButtonsSitEightPointsAboveTheBand() {
        XCTAssertEqual(DriveControlMetrics.stackSpacing, 8)
        XCTAssertEqual(DriveControlMetrics.bottomStackHeight,
                       DriveControlMetrics.controlSize + DriveControlMetrics.stackSpacing * 2, accuracy: 1e-9)
        XCTAssertGreaterThan(DriveScreenBudget.mapHeight, 250, "the live map still has room on a 6.1-inch phone")
        XCTAssertGreaterThan(TabRootScrollMetrics.bottomMargin, 0)
        XCTAssertEqual(ChipRowMetrics.screenMargin, 16)
    }

    /// One shared model for the content and the bar: selection, center tap after a hold, hold-and-slide with the chip
    /// frames reported by the picker, and the saved mode.
    func testAppShellStateSelectionHoldAndMode() {
        var shell = AppShellState()
        XCTAssertEqual(shell.tab, .drive)
        shell.selectTab(.history)
        XCTAssertEqual(shell.tab, .history)
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .drive, "a plain center tap opens Drive")

        shell.selectTab(.plan)
        shell.reportChipFrame(.drive, CGRect(x: 40, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.onFoot, CGRect(x: 150, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.track, CGRect(x: 260, y: 710, width: 100, height: 52))
        XCTAssertEqual(shell.chipFrames.count, 3)
        XCTAssertNil(shell.handleHold(.pressBegan))
        XCTAssertNil(shell.handleHold(.holdReached))
        XCTAssertTrue(shell.hold.pickerVisible)
        XCTAssertNil(shell.handleHold(.dragged(to: CGPoint(x: 200, y: 736))))
        XCTAssertEqual(shell.hold.highlighted, .onFoot)
        XCTAssertEqual(shell.handleHold(.released(at: CGPoint(x: 200, y: 736))), .onFoot)
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .plan, "the Button tap right after a completed hold is dropped")
        shell.centerTapped()
        XCTAssertEqual(shell.tab, .drive)

        // A short press that never reaches the hold goes back to idle.
        shell.handleHold(.pressBegan)
        shell.holdTrackingEnded()
        XCTAssertEqual(shell.hold.phase, .idle)
    }

    /// A hold whose gesture is cancelled (no release reaches the machine) must not leave the picker up, and the
    /// late cancel must not undo a release that already committed a mode.
    func testAbandonedHoldHidesThePicker() {
        var shell = AppShellState()
        shell.reportChipFrame(.drive, CGRect(x: 40, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.onFoot, CGRect(x: 150, y: 710, width: 100, height: 52))
        shell.reportChipFrame(.track, CGRect(x: 260, y: 710, width: 100, height: 52))

        shell.handleHold(.pressBegan)
        shell.handleHold(.holdReached)
        XCTAssertTrue(shell.hold.pickerVisible)
        shell.holdTrackingEnded()
        XCTAssertTrue(shell.hold.pickerVisible, "tracking end alone keeps a reached hold (the release may follow)")
        shell.holdGestureAbandoned()
        XCTAssertFalse(shell.hold.pickerVisible, "an abandoned hold hides the picker")
        XCTAssertEqual(shell.hold.phase, .idle)

        // A normal release first, then the deferred abandon: the commit stands and nothing changes.
        shell.handleHold(.pressBegan)
        shell.handleHold(.holdReached)
        XCTAssertEqual(shell.handleHold(.released(at: CGPoint(x: 200, y: 736))), .onFoot)
        shell.holdTrackingEnded()
        shell.holdGestureAbandoned()
        XCTAssertEqual(shell.hold.phase, .idle)
        XCTAssertFalse(shell.hold.pickerVisible)

        // A short tap is unaffected.
        shell.handleHold(.pressBegan)
        shell.holdTrackingEnded()
        shell.holdGestureAbandoned()
        XCTAssertEqual(shell.hold.phase, .idle)
    }

    /// The exact event stream ModeTabBar forwards for a hold and slide onto Walk/Run commits Walk/Run when the machine
    /// gets the chip frames, and commits nothing with empty frames (what a bar with stale frames produced in 58fa944).
    func testForwardedHoldAndSlideCommitsWithLiveFrames() {
        let frames: [AppMode: CGRect] = [
            .drive: CGRect(x: 40, y: 710, width: 100, height: 52),
            .onFoot: CGRect(x: 150, y: 710, width: 100, height: 52),
            .track: CGRect(x: 260, y: 710, width: 100, height: 52),
        ]
        func run(_ frames: [AppMode: CGRect]) -> TabHoldMachine.Outcome {
            var hold = TabHoldMachine()
            hold.handle(.pressBegan, frames: frames)                       // .first(true)
            hold.handle(.pressBegan, frames: frames)                       // .second(true, nil)
            hold.handle(.holdReached, frames: frames)
            hold.handle(.pressBegan, frames: frames)                       // .second(true, drag)
            hold.handle(.holdReached, frames: frames)
            hold.handle(.dragged(to: CGPoint(x: 200, y: 736)), frames: frames)
            return hold.handle(.released(at: CGPoint(x: 200, y: 736)), frames: frames)
        }
        XCTAssertEqual(run(frames), .commit(.onFoot))
        XCTAssertEqual(run([:]), .hidePicker)
    }

    func testLiveMapHasAStableIdentifier() {
        XCTAssertEqual(AccessibilityID.liveMap, "liveMap")
        XCTAssertTrue(AccessibilityID.all.contains(AccessibilityID.liveMap))
    }

    /// 7540dc0 showed the Drive root over History, Routes, Plan and Markers: for every selection exactly one root is
    /// on screen and every other root is parked far off screen.
    func testExactlyOneRootIsVisibleForEverySelection() {
        for selected in RootTab.allCases {
            XCTAssertEqual(RootTabPresentation.visibleTabs(selected: selected), [selected])
            for item in RootTab.allCases {
                let x = RootTabPresentation.xOffset(for: item, selected: selected)
                if item == selected {
                    XCTAssertEqual(x, 0)
                } else {
                    XCTAssertGreaterThanOrEqual(x, 5_000, "\(item) must be parked off screen while \(selected) is selected")
                }
            }
        }
    }

    func testDriveIsNotVisibleWhileAnotherTabIsSelected() {
        for selected in RootTab.allCases where selected != .drive {
            XCTAssertFalse(RootTabPresentation.isVisible(.drive, selected: selected))
        }
        XCTAssertTrue(RootTabPresentation.isVisible(.drive, selected: .drive))
    }

    #if DEBUG
    func testDemoDrivesAreOnTheSameDayTypeAsNowOnAnyDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Every weekday of one week, at midday and just after midnight: the Drive card's prediction needs a pool.
        for day in 0..<7 {
            for hour in [0, 12, 23] {
                let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 15 + day, hour: hour, minute: 30))!
                for index in 0..<4 {
                    let departure = UITestDemoData.departure(now: now, index: index, calendar: calendar)
                    XCTAssertLessThan(departure, now)
                    XCTAssertEqual(calendar.component(.weekday, from: departure), calendar.component(.weekday, from: now))
                    XCTAssertEqual(DayType.of(departure, calendar: calendar), DayType.of(now, calendar: calendar))
                }
            }
        }
    }

    func testDemoDrivesGivePredictionOnASaturday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 13, minute: 54))!
        let drives = (0..<4).map { i -> DriveRecord in
            let departure = UITestDemoData.departure(now: saturday, index: i, calendar: calendar)
            return DriveRecord(departure: departure, duration: 360 + Double(i) * 10)
        }
        let engine = PredictionEngine(drives: drives, calendar: calendar)
        XCTAssertNotNil(engine.predictDuration(departingAt: saturday))
    }

    func testFreeDriveNeedsTheDemoStore() {
        XCTAssertFalse(UITestLaunch.isDemo([]))
        XCTAssertTrue(UITestLaunch.isDemo(["app", "-uitest-demo"]))
        XCTAssertFalse(UITestLaunch.wantsFreeDrive(["-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsFreeDrive(["-uitest-demo", "-uitest-free-drive"]))
        XCTAssertTrue(UITestLaunch.wantsModePicker(["-uitest-show-mode-picker"]))
    }

    func testHoldLingerIsADemoOnlyArgumentWithAPositiveValue() {
        let arg = "-uitest-hold-linger-ms"
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds([]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds([arg, "1500"]), "needs -uitest-demo")
        XCTAssertEqual(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "1500"]), 1500)
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg]), "value missing")
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "abc"]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "0"]))
        XCTAssertNil(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "-5"]))
        XCTAssertEqual(UITestLaunch.holdLingerMilliseconds(["-uitest-demo", arg, "999999"]), 10_000, "capped")
    }

    func testDemoFixesMoveEastOncePerSecond() {
        let now = Date()
        let a = UITestDemoData.freeDriveFix(index: 0, now: now)
        let b = UITestDemoData.freeDriveFix(index: 1, now: now)
        XCTAssertGreaterThan(b.longitude, a.longitude)
        XCTAssertEqual(a.latitude, b.latitude, accuracy: 1e-12)
        let meters = (b.longitude - a.longitude) * UITestDemoData.metersPerDegreeLon
        XCTAssertEqual(meters, 15, accuracy: 0.01)
        XCTAssertLessThanOrEqual(a.horizontalAccuracy ?? .infinity, 10)
    }

    func testDemoBreadcrumbsEndAtTheRouteEnd() {
        let crumbs = UITestDemoData.breadcrumbs(seconds: 60, speed: 12)
        let end = UITestDemoData.end(seconds: 60, speed: 12)
        XCTAssertEqual(crumbs.count, 61)
        XCTAssertEqual(crumbs.last!.lon, end.longitude, accuracy: 1e-9)
    }

    func testAppStoreLaunchArgsNeedDemoAndPickOneScene() {
        XCTAssertNil(UITestLaunch.appStoreScene(["-uitest-appstore-drive-ghost"]),
                     "App Store scenes require -uitest-demo")
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-drive-ghost"]),
                       .driveGhost)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-track"]),
                       .trackLive)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-walk-lap"]),
                       .walkLap)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-plan"]), .plan)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-summary"]), .summary)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-markers"]), .markers)
        XCTAssertEqual(UITestLaunch.appStoreScene(["-uitest-demo", "-uitest-appstore-history"]), .history)
        XCTAssertNil(UITestLaunch.appStoreScene(["-uitest-demo"]))
        XCTAssertEqual(UITestLaunch.appStoreMode(["-uitest-demo", "-uitest-appstore-drive-ghost"]), .drive)
        XCTAssertEqual(UITestLaunch.appStoreMode(["-uitest-demo", "-uitest-appstore-track"]), .track)
        XCTAssertEqual(UITestLaunch.appStoreMode(["-uitest-demo", "-uitest-appstore-walk-lap"]), .onFoot)
        XCTAssertEqual(UITestLaunch.appStoreMode(["-uitest-demo", "-uitest-appstore-plan"]), .drive)
        XCTAssertFalse(UITestLaunch.hideAppStoreAds(["-uitest-appstore-hide-ads"]),
                       "hide-ads requires -uitest-demo")
        XCTAssertTrue(UITestLaunch.hideAppStoreAds(["-uitest-demo", "-uitest-appstore-hide-ads"]))
        XCTAssertTrue(UITestLaunch.isAppStoreCapture(["-uitest-demo", "-uitest-appstore-plan"]))
        XCTAssertFalse(UITestLaunch.isAppStoreCapture(["-uitest-demo"]))
    }

    func testAppStoreDemoPlacesAreFictionalAndNotTheVisualGateOrigin() {
        let names = [UITestAppStoreDemo.driveName, UITestAppStoreDemo.driveStartLabel,
                     UITestAppStoreDemo.driveEndLabel, UITestAppStoreDemo.trackName,
                     UITestAppStoreDemo.walkName]
        XCTAssertEqual(names, ["Shore Road", "West Overlook", "East Mesa", "Cedar Circuit", "Willow Path"])
        for name in names {
            XCTAssertFalse(name.contains(where: { $0.isNumber }), "no street numbers in \(name)")
        }
        let origin = UITestAppStoreDemo.origin
        XCTAssertNotEqual(origin.latitude, UITestDemoData.origin.latitude, accuracy: 0.1)
        XCTAssertNotEqual(origin.longitude, UITestDemoData.origin.longitude, accuracy: 0.1)
        // I-70 Ghost Rock View Area, San Rafael Swell: a public interstate Apple Maps
        // draws, far from Ohio (longitudes around 80–85°W) and from the 6.1-inch Cupertino seed.
        XCTAssertEqual(origin.latitude, 38.86206, accuracy: 0.005)
        XCTAssertEqual(origin.longitude, -110.81213, accuracy: 0.005)
        let end = UITestAppStoreDemo.driveEnd()
        XCTAssertEqual(end.latitude, 38.939333, accuracy: 0.005)
        XCTAssertEqual(end.longitude, -110.482027, accuracy: 0.005)
        XCTAssertLessThan(origin.longitude, -100, "west of the plains, not the Midwest")
        let walk = UITestAppStoreDemo.walkCenter
        XCTAssertEqual(walk.latitude, 38.6165, accuracy: 0.001)
        XCTAssertEqual(walk.longitude, -109.6198, accuracy: 0.001)
        XCTAssertLessThan(walk.longitude, -100)
    }

    func testAppStoreLiveDriveIsAheadOfTheSeededGhost() {
        let ghost = UITestAppStoreDemo.driveBreadcrumbs(seconds: UITestAppStoreDemo.driveSeconds,
                                                        speed: UITestAppStoreDemo.driveGhostSpeed)
        var gap = LiveGhostGap(config: LiveGhostGap.Config(outputInterval: 0, emaAlpha: 1, deadBand: 0.5,
                                                           trendLookback: 20, trendMinLookback: 10,
                                                           trendMeters: 250, trendHysteresis: 2,
                                                           announceInterval: 8, announceMagnitude: 5))
        gap.prepare(ghostPoints: ghost)
        XCTAssertTrue(gap.hasGhost)
        // Mid-run still: 10 minutes at the live speed is about 42 seconds ahead (green).
        let elapsed = UITestAppStoreDemo.driveElapsed
        let distance = elapsed * UITestAppStoreDemo.driveLiveSpeed
        let now = Date()
        let output = gap.update(elapsed: elapsed, distanceMeters: distance, now: now)
        XCTAssertNotNil(output.delta)
        XCTAssertEqual(output.delta ?? 0, -42, accuracy: 1.5, "the mid-run still targets a -0:42 gap")
        XCTAssertEqual(GhostDeltaStyle.state(output.delta ?? 0), .ahead)
        XCTAssertEqual(GhostDeltaStyle.caption(output.delta ?? 0), "ahead of ghost")
    }

    func testAppStoreTrackMidLapGapIsAboutZeroPointSixAhead() {
        let period = UITestAppStoreDemo.trackBestLap
        let mid = UITestAppStoreDemo.trackMidLapFraction
        let bestTime = period * mid
        let liveTime = UITestAppStoreDemo.trackLiveLap * mid
        let gap = liveTime - bestTime
        XCTAssertEqual(gap, -0.6, accuracy: 0.05)
        XCTAssertEqual(LapFormat.delta(gap), "−0.6")
        XCTAssertGreaterThan(UITestAppStoreDemo.trackLiveElapsed, UITestAppStoreDemo.firstCountedLapAt(
            radius: UITestAppStoreDemo.trackRadius, speed: UITestAppStoreDemo.trackLiveSpeed))
    }

    func testAppStoreMarkersSitOnTheDemoHighway() {
        for marker in UITestAppStoreDemo.markerPoints() {
            XCTAssertLessThan(UITestAppStoreDemo.distanceOffHighway(marker.point), 15,
                              "markers stay on the eastbound interstate, not at a residential pin")
            XCTAssertGreaterThan(marker.point.longitude, UITestAppStoreDemo.origin.longitude)
            XCTAssertLessThan(marker.point.longitude, UITestAppStoreDemo.driveEnd().longitude)
            XCTAssertLessThan(marker.point.longitude, -110.2, "west of Green River")
        }
        XCTAssertLessThan(UITestAppStoreDemo.distanceOffHighway(UITestAppStoreDemo.patternPoint()), 15)
    }

    func testAppStoreDemoPointsFollowTheI70PolylineAndAreNotAStraightLine() {
        XCTAssertGreaterThanOrEqual(UITestAppStoreDemo.highway.count, 40,
                                    "enough vertices to show the highway's curves")
        XCTAssertEqual(UITestAppStoreDemo.highwayLength, 32_000, accuracy: 2_000)

        func geo(_ crumbs: [BreadcrumbPoint]) -> [GeoPoint] {
            crumbs.map { GeoPoint(latitude: $0.lat, longitude: $0.lon) }
        }
        let length = UITestAppStoreDemo.highwayLength
        let seconds = UITestAppStoreDemo.driveSeconds
        var paths: [[GeoPoint]] = [
            UITestAppStoreDemo.highway,
            geo(UITestAppStoreDemo.driveLivePoints()),
            geo(UITestAppStoreDemo.driveBreadcrumbs(seconds: seconds,
                                                    speed: UITestAppStoreDemo.driveGhostSpeed)),
            geo(UITestAppStoreDemo.driveSummaryBreadcrumbs()),
        ]
        for extra in [0, 20, -8, 30] {
            let duration = seconds + extra
            let pace = length / Double(duration)
            paths.append(geo(UITestAppStoreDemo.driveBreadcrumbs(seconds: duration, speed: pace)))
        }
        for path in paths {
            XCTAssertGreaterThan(path.count, 10)
            for point in path {
                XCTAssertLessThan(UITestAppStoreDemo.distanceOffHighway(point), 15,
                                  "every demo point must snap to the I-70 polyline")
            }
            XCTAssertGreaterThan(UITestAppStoreDemo.straightLineDeviation(path), 500,
                                 "no seeded path may be a straight line through the swell")
        }
    }

    func testAppStoreLiveDriveStaysAheadAcrossTheCaptureWindow() {
        // The live ghost is the fastest weekly prior (driveSeconds - 8), not the
        // mid-run clock itself and not the varied summary (that run is not seeded
        // in the drive-ghost scene).
        let duration = Double(UITestAppStoreDemo.driveSeconds - 8)
        let pace = UITestAppStoreDemo.highwayLength / duration
        let ghost = UITestAppStoreDemo.driveBreadcrumbs(seconds: Int(duration.rounded()), speed: pace)
        var gap = LiveGhostGap(config: LiveGhostGap.Config(outputInterval: 0, emaAlpha: 1, deadBand: 0.5,
                                                           trendLookback: 20, trendMinLookback: 10,
                                                           trendMeters: 250, trendHysteresis: 2,
                                                           announceInterval: 8, announceMagnitude: 5))
        gap.prepare(ghostPoints: ghost)
        XCTAssertTrue(gap.hasGhost)
        let now = Date()
        for elapsed in stride(from: UITestAppStoreDemo.driveElapsed,
                              through: UITestAppStoreDemo.driveElapsed + 30, by: 1) {
            let distance = elapsed * UITestAppStoreDemo.driveLiveSpeed
            let output = gap.update(elapsed: elapsed, distanceMeters: distance, now: now)
            XCTAssertNotNil(output.delta)
            XCTAssertLessThan(output.delta ?? 0, -20,
                              "gap must stay ahead (green) for the ~20 s capture window, elapsed \(elapsed)")
            XCTAssertEqual(GhostDeltaStyle.state(output.delta ?? 0), .ahead)
            XCTAssertEqual(GhostDeltaStyle.caption(output.delta ?? 0), "ahead of ghost")
        }
    }

    func testAppStoreSummarySplitsAndSpeedsVary() {
        let comparison = GhostComparison.compare(
            drive: UITestAppStoreDemo.driveSummaryBreadcrumbs(),
            ghost: UITestAppStoreDemo.driveBreadcrumbs(seconds: UITestAppStoreDemo.driveSeconds,
                                                       speed: UITestAppStoreDemo.driveGhostSpeed))
        XCTAssertTrue(comparison.isReady)
        XCTAssertGreaterThanOrEqual(comparison.stretches.count, 4)
        let rounded = Set(comparison.stretches.map { Int(($0.delta / 5).rounded()) })
        XCTAssertGreaterThan(rounded.count, 1, "stretch chips must not all show the same delta")
        let ahead = comparison.stretches.filter { GhostDeltaStyle.state($0.delta) == .ahead }
        let behind = comparison.stretches.filter { GhostDeltaStyle.state($0.delta) == .behind }
        XCTAssertFalse(ahead.isEmpty, "mostly-ahead summary still needs some green chips")
        XCTAssertFalse(behind.isEmpty, "varied splits include at least one behind chip")
        XCTAssertGreaterThan(ahead.count, behind.count)
        let speeds = Set(UITestAppStoreDemo.summarySpeedFactors.map { ($0 * 10).rounded() / 10 })
        XCTAssertGreaterThan(speeds.count, 1)
    }

    func testAppStoreSeededMarkersIncludeAWeekdayPattern() {
        let now = Date()
        var records: [SightingRecord] = UITestAppStoreDemo.patternSightings(now: now)
        XCTAssertGreaterThanOrEqual(records.count, 2)
        for marker in UITestAppStoreDemo.markerPoints() {
            records.append(SightingRecord(location: marker.point,
                                          timestamp: now.addingTimeInterval(-marker.age),
                                          tag: marker.tag, isPinned: marker.pinned))
        }
        let patterns = SightingAnalyzer().patterns(for: records, now: now)
        XCTAssertFalse(patterns.isEmpty, "3 of the last 4 same-weekday Police reports should form a pattern")
        XCTAssertGreaterThanOrEqual(patterns[0].hits, 2)
        XCTAssertEqual(patterns[0].tag, .police)
    }

    func testAppStoreSummaryDurationMatchesTheSpeedProfile() {
        let session = UITestAppStoreDemo.seededSummarySession()
        XCTAssertEqual(session.duration, 22 * 60, accuracy: 90,
                       "the summary run should be about 22 minutes")
        let mph = (session.distanceMeters / session.duration) * 2.236936
        XCTAssertGreaterThan(mph, 50)
        XCTAssertLessThan(mph, 55.5)
        let topMph = (session.points.compactMap(\.speed).max() ?? 0) * 2.236936
        XCTAssertLessThanOrEqual(mph, topMph + 0.5)
        XCTAssertEqual(session.points.last?.t ?? 0, session.duration, accuracy: 0.5)
        XCTAssertEqual(Breadcrumbs.length(of: session.points), session.distanceMeters, accuracy: 50)
    }

    func testEverySeededDemoSessionHasConsistentDurationDistanceAndSpeed() {
        let scenes: [UITestLaunch.AppStoreScene?] = [
            .driveGhost, .trackLive, .walkLap, .plan, .summary, .markers, .history, nil
        ]
        var seen = Set<String>()
        for scene in scenes {
            for session in UITestAppStoreDemo.seededSessions(for: scene) {
                if seen.contains(session.name) { continue }
                seen.insert(session.name)
                assertSessionConsistent(session)
            }
        }
        XCTAssertGreaterThanOrEqual(seen.count, 6, "priors, summary, track and walk sessions are all checked")
    }

    private func assertSessionConsistent(_ session: UITestAppStoreDemo.SeededSession,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let points = session.points
        XCTAssertGreaterThan(points.count, 2, "\(session.name) has a path", file: file, line: line)
        let firstT = points.first?.t ?? 0
        let lastT = points.last?.t ?? 0
        XCTAssertEqual(lastT - firstT, session.duration, accuracy: 1.5,
                       "\(session.name): point timestamps must span the stored duration",
                       file: file, line: line)
        let pathLength = Breadcrumbs.length(of: points)
        XCTAssertEqual(pathLength, session.distanceMeters, accuracy: max(25, session.distanceMeters * 0.02),
                       "\(session.name): breadcrumb length must match stored distance",
                       file: file, line: line)
        XCTAssertGreaterThan(session.duration, 0, file: file, line: line)
        let average = session.distanceMeters / session.duration
        let displayed = AutoPause.averageSpeed(distanceMeters: session.distanceMeters,
                                               movingSeconds: session.duration) ?? average
        XCTAssertEqual(displayed, average, accuracy: 0.25,
                       "\(session.name): distance/duration must match the displayed average",
                       file: file, line: line)
        let top = points.compactMap(\.speed).max() ?? 0
        XCTAssertGreaterThan(top, 0, "\(session.name) records speeds", file: file, line: line)
        XCTAssertLessThanOrEqual(average, top + 0.3,
                                 "\(session.name): average \(average) m/s must not exceed top \(top) m/s",
                                 file: file, line: line)
    }
    #endif
}
