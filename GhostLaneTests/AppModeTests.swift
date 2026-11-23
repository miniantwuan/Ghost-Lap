import Foundation
import XCTest
@testable import GhostLane

/// Three app modes, walk+run merging, route ownership, History sort, and session-marker time filter.
final class AppModeTests: XCTestCase {

    // MARK: AppMode

    func testThreeModesAndTitles() {
        XCTAssertEqual(AppMode.allCases, [.drive, .onFoot, .track])
        XCTAssertEqual(AppMode.drive.title, "Drive")
        XCTAssertEqual(AppMode.onFoot.title, "Walk/Run")
        XCTAssertEqual(AppMode.track.title, "Track")
        XCTAssertEqual(AppMode.drive.systemImage, "car.fill")
        XCTAssertEqual(AppMode.onFoot.systemImage, "figure.walk")
        XCTAssertEqual(AppMode.track.systemImage, "flag.checkered")
        XCTAssertEqual(AppMode.onFoot.tabTitle, "Walk")
        XCTAssertEqual(AppMode.drive.tabTitle, "Drive")
        XCTAssertEqual(AppMode.track.tabTitle, "Track")
        XCTAssertEqual(AppMode.onFoot.switchActionName, "Switch to Walk/Run")
        XCTAssertEqual(AppMode.track.freeTitle, "Free session")
        XCTAssertEqual(AppMode.drive.freeTitle, "Free drive")
        XCTAssertEqual(AppMode.onFoot.freeTitle, "Free walk/run")
        XCTAssertEqual(AppMode.onFoot.noun(count: 1), "walk/run")
        XCTAssertEqual(AppMode.onFoot.noun(count: 3), "walks/runs")
        XCTAssertEqual(AppMode.track.noun(count: 1), "session")
    }

    func testOnFootSessionsWriteWalkAndMapBothRaws() {
        XCTAssertEqual(AppMode.onFoot.activity, .walk)
        XCTAssertEqual(AppMode.onFoot.activity.storedRaw, "walk")
        XCTAssertEqual(AppMode.drive.activity, .drive)
        XCTAssertNil(AppMode.drive.activity.storedRaw)
        XCTAssertEqual(AppMode(activity: .walk), .onFoot)
        XCTAssertEqual(AppMode(activity: .run), .onFoot)
        XCTAssertEqual(AppMode(activity: .drive), .drive)
        XCTAssertEqual(AppMode(activity: .track), .track)
        XCTAssertEqual(ActivityMode.run.appMode, .onFoot)
    }

    func testSelectedReadsNewKeyAndMigratesLegacyWalkOrRun() {
        XCTAssertEqual(AppMode.storageKey, "ghostlane.appMode")
        XCTAssertEqual(AppMode.legacyStorageKey, "activityMode")
        XCTAssertEqual(AppMode.selected(raw: nil), .drive)
        XCTAssertEqual(AppMode.selected(raw: ""), .drive)
        XCTAssertEqual(AppMode.selected(raw: "bogus"), .drive)
        XCTAssertEqual(AppMode.selected(raw: "onFoot"), .onFoot)
        XCTAssertEqual(AppMode.selected(raw: "track"), .track)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "walk"), .onFoot)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "run"), .onFoot)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "track"), .track)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "drive"), .drive)
        XCTAssertEqual(AppMode.selected(raw: nil, legacy: "bogus"), .drive)
        // A written new key wins over the old one.
        XCTAssertEqual(AppMode.selected(raw: "drive", legacy: "walk"), .drive)
    }

    func testWalkAndRunMatchEachOtherEverywhere() {
        XCTAssertTrue(ActivityMode.matches("walk", .run))
        XCTAssertTrue(ActivityMode.matches("run", .walk))
        XCTAssertTrue(ActivityMode.matches("walk", .walk))
        XCTAssertFalse(ActivityMode.matches("walk", .drive))
        XCTAssertFalse(ActivityMode.matches(nil, .walk))
        XCTAssertTrue(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: "run", mode: .walk))
        XCTAssertTrue(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: "walk", mode: .run))
        XCTAssertFalse(ActivityMode.countsTowardGhost(eligible: true, groupId: nil, activityRaw: "walk", mode: .drive))
    }

    func testModeFilteringTreatsWalkAndRunAsOneMode() {
        struct Run: ModeRun {
            var id = UUID()
            var duration: Double
            var ghostEligible = true
            var alternateGroupId: UUID? = nil
            var activityRaw: String? = nil
            var record: DriveRecord {
                DriveRecord(id: id, departure: Date(timeIntervalSince1970: 0), duration: duration,
                            ghostEligible: ghostEligible)
            }
        }
        let drive = Run(duration: 600)
        let walk = Run(duration: 2_400, activityRaw: "walk")
        let run = Run(duration: 1_200, activityRaw: "run")
        let paused = Run(duration: 800, ghostEligible: false, activityRaw: "run")
        let runs = [drive, walk, run, paused]

        XCTAssertEqual(ModeFiltering.runs(runs, mode: .walk).map(\.id), [walk.id, run.id, paused.id])
        XCTAssertEqual(ModeFiltering.runs(runs, mode: .run).map(\.id), [walk.id, run.id, paused.id])
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .walk)?.id, run.id, "the faster on-foot run is the ghost")
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .run)?.id, run.id)
        XCTAssertEqual(ModeFiltering.ghost(runs, mode: .drive)?.id, drive.id)
        XCTAssertEqual(Set(ModeFiltering.records(runs, mode: .walk).map(\.duration)), [2_400, 1_200])
        XCTAssertEqual(ModeFiltering.stats(runs, mode: .walk)?.best, 1_200)
        XCTAssertEqual(ModeFiltering.stats(runs, mode: .run)?.count, 2)
    }

    // MARK: Route ownership

    func testTrackIsOnlyVisibleInTrackMode() {
        XCTAssertEqual(RouteOwnership.modes(isTrack: true, activityRaws: [nil, "walk"]), [.track])
        XCTAssertTrue(RouteOwnership.isVisible(isTrack: true, activityRaws: [], in: .track))
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: true, activityRaws: [], in: .drive))
    }

    func testEmptyRouteShowsInDriveAndOnFoot() {
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: []), [.drive, .onFoot])
        XCTAssertTrue(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .drive))
        XCTAssertTrue(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .onFoot))
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .track))
    }

    func testRunsAssignTheRouteAndMixedRoutesShowInBoth() {
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: [nil, "drive"]), [.drive])
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: ["walk", "run"]), [.onFoot])
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: [nil, "walk"]), [.drive, .onFoot])
        XCTAssertTrue(RouteOwnership.isVisible(isTrack: false, activityRaws: ["run"], in: .onFoot))
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: false, activityRaws: ["run"], in: .drive))

        // A Walk/Run route with a lap line stays in Walk/Run, even before the first walk, and never in Track or Drive.
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: [], isWalkLap: true), [.onFoot])
        XCTAssertTrue(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .onFoot, isWalkLap: true))
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .drive, isWalkLap: true))
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: false, activityRaws: [], in: .track, isWalkLap: true))
        XCTAssertEqual(RouteOwnership.modes(isTrack: false, activityRaws: ["walk"], isWalkLap: true), [.onFoot])
        XCTAssertFalse(RouteOwnership.isVisible(isTrack: true, activityRaws: [], in: .onFoot, isWalkLap: true),
                       "a track is still a track, even if the flag is also set")
    }

    // MARK: History sort

    func testFiveSortOrdersIncludingTiesAndTimeOfDayAcrossDates() {
        struct Item { var name: String; var departure: Date; var duration: TimeInterval }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }
        // Same clock time on two dates; two equal durations; a later-in-the-day leave.
        let earlyOld = Item(name: "early-old", departure: at(2026, 11, 1, 7, 0), duration: 600)
        let earlyNew = Item(name: "early-new", departure: at(2026, 11, 10, 7, 0), duration: 900)
        let late = Item(name: "late", departure: at(2026, 11, 5, 17, 30), duration: 600)
        let items = [late, earlyOld, earlyNew]

        XCTAssertEqual(HistorySort.allCases.map(\.title),
                       ["Newest", "Oldest", "Fastest", "Slowest", "Departure time"])
        XCTAssertEqual(HistorySort.storageKey, "ghostlane.historySort")

        func names(_ sort: HistorySort) -> [String] {
            sort.sorted(items, departure: \.departure, duration: \.duration, calendar: cal).map(\.name)
        }
        XCTAssertEqual(names(.newest), ["early-new", "late", "early-old"])
        XCTAssertEqual(names(.oldest), ["early-old", "late", "early-new"])
        // Equal 600s: newer first, so late (Nov 5) before early-old (Nov 1).
        XCTAssertEqual(names(.fastest), ["late", "early-old", "early-new"])
        XCTAssertEqual(names(.slowest), ["early-new", "late", "early-old"])
        // 07:00 before 17:30, across dates; the two 07:00s tie-break newer first.
        XCTAssertEqual(names(.departureTime), ["early-new", "early-old", "late"])
        XCTAssertEqual(HistorySort.secondsOfDay(at(2026, 11, 10, 7, 0), calendar: cal), 7 * 3_600)
        XCTAssertEqual(HistorySort.secondsOfDay(at(2026, 1, 1, 7, 0), calendar: cal), 7 * 3_600)
    }

    // MARK: Session markers

    func testMarkerTimeFilterIsInclusiveAndDropsOutside() {
        let start = Date(timeIntervalSince1970: 1_000)
        let end = Date(timeIntervalSince1970: 2_000)
        XCTAssertTrue(SessionMarkers.isDuringSession(marker: start, start: start, end: end), "start bound is inclusive")
        XCTAssertTrue(SessionMarkers.isDuringSession(marker: end, start: start, end: end), "end bound is inclusive")
        XCTAssertTrue(SessionMarkers.isDuringSession(marker: Date(timeIntervalSince1970: 1_500), start: start, end: end))
        XCTAssertFalse(SessionMarkers.isDuringSession(marker: Date(timeIntervalSince1970: 999), start: start, end: end))
        XCTAssertFalse(SessionMarkers.isDuringSession(marker: Date(timeIntervalSince1970: 2_001), start: start, end: end))

        struct Mark { var name: String; var at: Date }
        let kept = SessionMarkers.filter([
            Mark(name: "before", at: Date(timeIntervalSince1970: 999)),
            Mark(name: "start", at: start),
            Mark(name: "mid", at: Date(timeIntervalSince1970: 1_500)),
            Mark(name: "end", at: end),
            Mark(name: "after", at: Date(timeIntervalSince1970: 2_001)),
        ], timestamp: \.at, start: start, end: end)
        XCTAssertEqual(kept.map(\.name), ["start", "mid", "end"])
    }

    func testPickerHitTestOnThreeModes() {
        let frames: [AppMode: CGRect] = [
            .drive: CGRect(x: 0, y: -70, width: 80, height: 58),
            .onFoot: CGRect(x: 86, y: -70, width: 80, height: 58),
            .track: CGRect(x: 172, y: -70, width: 80, height: 58),
        ]
        XCTAssertEqual(ModePickerHitTest.mode(at: CGPoint(x: 30, y: -40), frames: frames), .drive)
        XCTAssertEqual(ModePickerHitTest.mode(at: CGPoint(x: 100, y: -40), frames: frames), .onFoot)
        XCTAssertEqual(ModePickerHitTest.mode(at: CGPoint(x: 200, y: -15), frames: frames), .track, "within the slop")
        XCTAssertNil(ModePickerHitTest.mode(at: CGPoint(x: 100, y: 30), frames: frames), "on the tab: cancel")
        XCTAssertNil(ModePickerHitTest.mode(at: CGPoint(x: 100, y: -40), frames: [:]), "no frames yet: cancel")
    }

    // MARK: Marker drop visibility and tab label fit

    func testMarkerDropButtonOnlyDuringActiveDriveOnDriveTab() {
        XCTAssertTrue(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: true, tab: .drive))
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: false, allowsMarkers: true, tab: .drive),
                       "hidden on the idle Drive screen")
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: false, tab: .drive),
                       "hidden when the session mode does not allow markers")
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: true, tab: .history))
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: true, tab: .plan))
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: true, tab: .markers))
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: true, tab: .routes))
        XCTAssertFalse(MarkerDropVisibility.showsButton(sessionActive: false, allowsMarkers: false, tab: .history))
        XCTAssertTrue(ActivityMode.drive.allowsMarkers)
        XCTAssertFalse(ActivityMode.walk.allowsMarkers)
        XCTAssertFalse(ActivityMode.run.allowsMarkers)
        XCTAssertFalse(ActivityMode.track.allowsMarkers)
    }

    func testMarkerDropShowsOnFreeDriveAndRouteDriveButNotWalkTrackOrIdle() {
        func state(_ mode: ActivityMode, free: Bool) -> ActiveDriveState {
            ActiveDriveState(routeID: UUID(), routeName: free ? "Free drive" : "A to B", startedAt: Date(timeIntervalSince1970: 0),
                             autoStarted: false, activityRaw: mode.storedRaw, isFreeDrive: free)
        }
        XCTAssertTrue(MarkerDropVisibility.showsButton(session: state(.drive, free: true), tab: .drive), "free drive")
        XCTAssertTrue(MarkerDropVisibility.showsButton(session: state(.drive, free: false), tab: .drive), "route drive")
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.walk, free: true), tab: .drive))
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.walk, free: false), tab: .drive))
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.run, free: false), tab: .drive))
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.track, free: false), tab: .drive))
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: nil, tab: .drive), "no session")
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.drive, free: true), tab: .history), "other tab")
        XCTAssertFalse(MarkerDropVisibility.showsButton(session: state(.drive, free: false), tab: .routes))
        // An old snapshot with no activity is a drive.
        let legacy = ActiveDriveState(routeID: UUID(), routeName: "Free drive", startedAt: Date(timeIntervalSince1970: 0),
                                      autoStarted: false, activityRaw: nil, isFreeDrive: true)
        XCTAssertTrue(MarkerDropVisibility.showsButton(session: legacy, tab: .drive))
    }

    func testWalkRunTabLabelDoesNotFitCapsuleSoTabTitleIsWalk() {
        XCTAssertEqual(TabBarLabelLayout.itemSlotWidth, 66.8, accuracy: 0.001)
        XCTAssertEqual(TabBarLabelLayout.capsuleWidth(label: "Walk/Run"), 80)
        XCTAssertFalse(TabBarLabelLayout.fitsComfortably("Walk/Run"),
                       "Walk/Run at 10 pt plus 12 pt padding each side overflows the 66.8 pt slot")
        XCTAssertGreaterThan(TabBarLabelLayout.capsuleWidth(label: "Walk/Run", scale: TabBarLabelLayout.minimumScale),
                             TabBarLabelLayout.itemSlotWidth,
                             "still overflows at the 0.85 minimum scale")
        XCTAssertTrue(TabBarLabelLayout.fitsComfortably("Walk"))
        XCTAssertTrue(TabBarLabelLayout.fitsComfortably("Drive"))
        XCTAssertTrue(TabBarLabelLayout.fitsComfortably("Track"))
        // Even padding: all three center-tab labels sit in a capsule of the same 12 pt inset.
        let widths = ["Drive", "Walk", "Track"].map { TabBarLabelLayout.capsuleWidth(label: $0) }
        XCTAssertEqual(widths, [59, 52, 59])
        XCTAssertTrue(widths.allSatisfy { $0 <= TabBarLabelLayout.itemSlotWidth })
    }
}
