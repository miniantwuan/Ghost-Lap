import Foundation
import CoreLocation
import SwiftData
import Observation
import AVFoundation
import UIKit

/// What a tap on "Police ahead" did.
enum ReportOutcome {
    /// Logged right away (see `lastReportAt`).
    case logged
    /// Waiting up to a few seconds for a fresh GPS fix; it is logged (or refused with a message) when the fix arrives.
    case pending
    case refused
}

/// What the "drive finished" card shows.
struct DriveResult: Identifiable {
    let id = UUID()
    let routeName: String
    let duration: TimeInterval
    let wasBest: Bool
    let previousBest: TimeInterval?
    let average: TimeInterval?
    let autoStarted: Bool
    /// Set when the run was saved but cannot count (saved with "Save anyway").
    var note: String? = nil
    /// The saved drive, so the after-drive summary can open it. Nil if the run was not kept.
    var driveID: UUID? = nil
    /// Track mode: the session's best lap (`wasBest` / `previousBest` are then about laps too).
    var bestLap: TimeInterval? = nil
    /// The finished session's mode, for "Walk saved" / "Drive saved" on the summary fallback.
    var activity: ActivityMode = .drive
}

/// A manual Stop away from the destination: waiting for the driver to choose "Save anyway", "Discard" or "Keep driving".
struct StopOffer: Equatable {
    /// The moment Stop was tapped (the drive's end time if saved).
    let arrival: Date
    let reason: DriveRejectReason
    /// Did not reach this route's destination, but started and ended at another route's start and destination
    /// (`RouteFiling.endMismatch`): offer to save it there.
    var moveTo: RouteFiling.Candidate? = nil
    /// Did not reach the destination and no other route matches: offer "Save as new route".
    var offersNewRoute = false
}

/// "Save as a new route" for a saved run (a free drive that matched no route, or a run saved from the stop offer).
/// Shown as a bottom sheet on the Drive tab (`NewRouteSheet`).
struct NewRouteOffer: Identifiable, Equatable {
    let driveID: UUID
    let suggestedName: String
    /// The route the run is on now; nil for a free drive (then the other choice is Discard, not Keep).
    let currentRouteName: String?
    /// "drive", "walk" or "run", for the sheet's copy.
    var noun: String = "drive"
    var id: UUID { driveID }
}

/// Owns location updates, geofences, the drive in progress and police-pattern warnings.
///
/// Created once at launch (see `GhostLaneApp`). Ghost Lap uses "When In Use" location only (never Always). Idle, it
/// tracks and reacts to geofences only while the app is open. During a session the user started (drive, walk, run or
/// track; `active != nil`) location updates keep running in the background with the blue indicator
/// (`allowsBackgroundLocationUpdates`, `UIBackgroundModes` `location`), so switching apps does not punch a hole in the
/// run; both flags go back to false the moment the session ends (`endActiveDriveState`, every end path). No
/// significant-change, visit or background geofence work exists.
@MainActor
@Observable
final class DriveCoordinator: NSObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = DriveCoordinator()

    // MARK: Observable state

    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var lastLocation: CLLocation?
    /// The route picked on the Drive screen (nil for Free or another tab's pick). Leaving its start circle
    /// starts it at the first fix past the line (`StartDetector.observe(quickStart:)`).
    @ObservationIgnored private var quickStartRouteID: UUID?
    private(set) var active: ActiveDriveState?
    /// Seconds behind (+) or ahead (-) of the ghost on this route.
    /// Smoothed and throttled to about 1 Hz by `LiveGhostGap` so the overlay does not jitter.
    private(set) var ghostDelta: TimeInterval?
    /// Whether the current stretch is gaining or losing time versus the ghost.
    private(set) var ghostTrend: LiveGhostGap.Trend = .steady
    /// Set only when VoiceOver should speak a new gap (identity changes each time).
    private(set) var ghostVoiceOver: GhostVoiceOverCue?
    private(set) var ghostTotalDuration: TimeInterval?
    private(set) var warnings: [PatternWarning] = []
    private(set) var lastResult: DriveResult?
    private(set) var lastReportAt: Date?
    /// What the snackbar above the report button shows (working, logged with Undo, or refused).
    private(set) var reportNotice: ReportNotice?
    /// Set after a manual Stop that did not reach the destination.
    private(set) var stopOffer: StopOffer?
    /// Stop was tapped while moving: the Drive tab asks "End drive?" (End / Keep driving).
    var stopConfirmPending = false
    /// A saved run waiting for "Save as new route" (or Discard / Keep). Re-offered on launch for a free drive that
    /// was never filed (a run with no route).
    private(set) var pendingNewRoute: NewRouteOffer?
    /// True when the saved data could not be opened and this session uses a temporary store. New drives are blocked.
    private(set) var storeIsTemporary = false
    var statusMessage: String?

    func clearStatusMessage() {
        statusMessage = nil
    }
    /// Auto start/stop could not be set up (region limit, monitoring refused). Shown on the Drive tab.
    private(set) var geofenceIssue: String?
    /// Optional Walk/Run lap line for a free session, set before Start. Copied onto the session at Start
    /// and onto a new route if the user saves one after stopping.
    private(set) var pendingWalkLapLayout: TrackLayout?

    /// Track or Walk/Run laps: lap count, last / best, live delta. Nil when the session has no lap line.
    private(set) var trackStatus: TrackLiveStatus?
    /// A location error worth telling the user about (not the harmless "no fix yet" kind).
    private(set) var locationIssue: String?

    // MARK: Internals

    private let manager = CLLocationManager()
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var liveGap = LiveGhostGap()
    @ObservationIgnored private var ghostAnnounceSequence = 0
    /// Patterns from `refreshPatterns`, computed from every stored marker (hidden ones included).
    /// Read-only outside: the live Drive map uses the same list as the spoken warnings.
    @ObservationIgnored private(set) var cachedPatterns: [SightingPattern] = []
    @ObservationIgnored private var lastWarned: [String: Date] = [:]
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var pointsSincePersist = 0
    /// A finish that was asked for while the phone was locked; run as soon as protected data is available (R4-M1).
    @ObservationIgnored private var pendingFinish: PendingFinish?
    /// The last GPS fix at the moment the finish was first asked for (a later fix may be somewhere else).
    @ObservationIgnored private var pendingFinishFix: CLLocation?
    /// Something that needed the store (geofence rebuild, pattern refresh) was skipped because the phone was locked (R4-L3).
    @ObservationIgnored private var needsRefreshAfterUnlock = false
    @ObservationIgnored private var lastProtectionReapply: Date?
    @ObservationIgnored private var analyzer = SightingAnalyzer()
    /// Fix-quality gate for the track and every crossing time (`FixFilter`, see docs/gps-accuracy.md).
    @ObservationIgnored private var fixFilter = FixFilter()
    /// Smooths the drawn path and the distance readout. Restarted at the official start (A).
    @ObservationIgnored private var kalman = KalmanTrack()
    /// The last fix `fixFilter` accepted: the "before" side of the next crossing.
    @ObservationIgnored private var lastTrackFix: CLLocation?
    /// The crossing into the destination's arrival area, so an auto-stop is timed at the line (`ArrivalCrossingTracker`).
    @ObservationIgnored private var arrivalCrossing = ArrivalCrossingTracker()
    /// A finished session the store refused to save, kept on disk (with its arrival) when the session ends so the
    /// next launch can try again (`recoverUnsavedSession`).
    @ObservationIgnored private var unsavedSnapshot: ActiveDriveState?
    @ObservationIgnored private var policy = DrivePolicy()
    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var lastFixDate: Date?
    @ObservationIgnored private var guardTask: Task<Void, Never>?
    @ObservationIgnored private var startDetector = StartDetector()
    /// Recent accurate fixes while the app is open and idle, used to backfill an auto-start path.
    @ObservationIgnored private var startFixBuffer = AutoStartBackfill.Buffer()
    /// A manual Start waiting to leave the start circle: the latest fix seen inside it (`StartGate.evaluateExit`).
    @ObservationIgnored private var startGateLastInside: (point: GeoPoint, time: Date)?
    @ObservationIgnored private var armedRoutes: [(id: UUID, geometry: RouteGeometry)] = []
    @ObservationIgnored private var reportPolicy = ReportPolicy()
    @ObservationIgnored private var lastReportPoint: GeoPoint?
    @ObservationIgnored private var lastReportID: UUID?
    /// Tag chosen for a report that is waiting on a fresh GPS fix. Not observed (hot path).
    @ObservationIgnored private var pendingMarkerTag: MarkerTag?
    /// Protected, backup-excluded folder with the drive snapshot (nil if it could not be prepared: then nothing is persisted).
    @ObservationIgnored private var storage: ProtectedStorage?
    /// A report tap is waiting for a one-shot fresh fix (`requestLocation`).
    @ObservationIgnored private var pendingReport = false
    @ObservationIgnored private var pendingReportTask: Task<Void, Never>?
    @ObservationIgnored private var screenPolicy = ScreenAwakePolicy()
    /// Last time the phone moved (or the app was opened). Drives the screen-awake timeout.
    @ObservationIgnored private var lastMovementAt = Date()
    @ObservationIgnored private var idleWatch: Task<Void, Never>?
    @ObservationIgnored private var lastGeofenceSync: Date?
    private let speech = AVSpeechSynthesizer()
    /// Where fixes come from (`LocationSource`). The phone's GPS is the only source today; set up in `init`.
    @ObservationIgnored private var locationSource: LocationSource?
    /// Track mode: laps and sectors of the session in progress, fed with every recorded point.
    @ObservationIgnored private var lapTimer: LapTimer?
    /// Track mode: the best lap on this track so far (earlier sessions and this one), as a distance profile.
    @ObservationIgnored private var trackBestProfile: LapProfile?
    @ObservationIgnored private var trackBestLap: Double?

    private static let startPrefix = "gl-start-"
    private static let endPrefix = "gl-end-"
    /// How often the running guard re-checks a drive in progress even if no GPS fix arrives (seconds).
    private static let guardInterval: UInt64 = 30_000_000_000

    var isAuthorized: Bool {
        authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    /// Authorization in the terms of `Logic/LocationAccessPolicy`.
    var authState: LocationAuthState {
        switch authorization {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorizedWhenInUse: return .whenInUse
        case .authorizedAlways: return .always
        @unknown default: return .denied
        }
    }

    /// Set when re-applying file protection or the backup exclusion failed for some saved-data files (R4-L2).
    private(set) var protectionIssue: String?

    /// Messages for the Drive tab's warning card.
    var issues: [String] { [geofenceIssue, locationIssue, protectionIssue].compactMap { $0 } }

    // MARK: Setup

    override init() {
        super.init()
        manager.delegate = self
        speech.delegate = self
        locationSource = PhoneLocationSource(manager: manager)
        authorization = manager.authorizationStatus
        // Just before the phone locks (protected data is still readable), save the drive snapshot once more.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.persistActiveDrive() }
        }
        // SQLite creates its -wal, -shm and external-data files lazily, so protection is re-applied after saves (throttled, R4-L2).
        _ = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reapplyProtectionIfDue() }
        }
        // After an unlock: finish a drive that arrived while the phone was locked FIRST, then catch up on what was skipped.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.protectedDataBecameAvailable() }
        }
    }

    /// True when the store and the drive snapshot can be written. Both use `completeUntilFirstUserAuthentication`
    /// protection (`ProtectedStorage`, since 8becd4a), so once the store is open, which needs the first unlock since the
    /// phone started, they stay readable and writable while the phone is locked.
    ///
    /// This used to be `UIApplication.isProtectedDataAvailable`. That flag follows Complete-class files and turns false
    /// a few seconds after every lock, so a run that reached the destination with the phone locked was only parked in
    /// memory (GPS still on) until the unlock, the snapshot stopped updating, and a run was lost if iOS closed the app
    /// before the unlock. `PendingFinish` stays as the backstop for a store that is not open yet.
    private var protectedDataAvailable: Bool { container != nil }

    /// Runs a finish that had to wait for the unlock (R4-M1). Always called BEFORE `applyReturn`, so the time the app spent
    /// locked or away after the arrival can never pause or cancel a run that really arrived.
    private func runPendingFinish() {
        guard PendingFinish.shouldRun(pending: pendingFinish, protectedDataAvailable: protectedDataAvailable,
                                      driveActive: active != nil), let pending = pendingFinish else {
            if active == nil { pendingFinish = nil; pendingFinishFix = nil }
            return
        }
        finishDrive(arrival: pending.arrival, reason: pending.reason, forceSave: pending.forceSave)
    }

    private func protectedDataBecameAvailable() {
        runPendingFinish()
        persistActiveDrive()
        if needsRefreshAfterUnlock, active == nil {
            needsRefreshAfterUnlock = false
            rebuildGeofences(resetDetector: false)
        }
        refreshPatterns()
    }

    /// Call once, as early as possible after the model container exists.
    func configure(container: ModelContainer, storeIsTemporary: Bool = false, storage: ProtectedStorage? = nil) {
        self.container = container
        self.storeIsTemporary = storeIsTemporary
        self.storage = storage
        // (The old UserDefaults GPS copy is deleted once at launch by `AppStore.init`, whichever store opens.)
        restoreActiveDrive()
        offerUnfiledFreeDrive()
        syncGeofences()
        refreshPatterns()
        if active != nil {
            startTracking()
            startGuardLoop()
        }
    }

    /// Re-reads the live system status (it can change while the app is away, for example in the Settings app).
    func refreshAuthorization() {
        authorization = manager.authorizationStatus
    }

    /// Asks for "When In Use" location when the system has not asked yet (the only level the app uses). Reads the
    /// live status first, so it also works on an app that was updated over an older build. Main actor, like every
    /// CLLocationManager call here.
    func requestPermissions() {
        authorization = manager.authorizationStatus
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        // No notification permission is requested: nothing is delivered as a notification.
    }

    /// The "Allow location" button: asks the first time, opens the Settings app after a denial
    /// (iOS will not show the prompt a second time).
    func allowLocationTapped() {
        switch LocationAccessPolicy.buttonAction(authState) {
        case .requestWhenInUse:
            manager.requestWhenInUseAuthorization()
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        case .nothing:
            break
        }
    }

    /// Scene presence changed. `.inactive` (Control Center, Notification Center, banners, auto-lock dim, Siri, an
    /// incoming-call UI) is never away. True `.background` during a session starts an `AwayFixTracker`: GPS keeps
    /// running in the background, so the run is judged by its fixes, not by the time away. Fixes kept flowing (or a
    /// silence up to 60 s with a plausible jump): it still counts. A longer silence: paused (no distance across it,
    /// never the ghost). More than 5 min with no fixes: the drive ends and nothing is saved.
    func setPresence(_ presence: AppPresence, now: Date = Date()) {
        let foreground = presence != .background
        let wasForeground = isForeground
        isForeground = foreground
        if foreground, !wasForeground {
            // Opening the app (cold launch or back from the background) never starts a drive by
            // itself: cached fixes, the last inside state and any region exit from before are dropped.
            startDetector.noteLaunch(at: now)
            // The backfill ring may hold up to its window of fixes from before the app went away;
            // they must not become the start of the next auto-started path.
            startFixBuffer.removeAll()
        }
        if foreground {
            authorization = manager.authorizationStatus
            // First: a drive that already arrived while the phone was locked is finished, not paused or cancelled.
            runPendingFinish()
            if active != nil, pendingFinish == nil, let away = backgroundedAt,
               StartGate.shouldApplyAwayRules(waitingForStart: active?.waitingForStart ?? false) {
                applyReturn(from: away, now: now)
            }
            backgroundedAt = nil
            if var state = active {
                state.backgroundedAt = nil
                active = state
            }
            lastMovementAt = now   // opening the app restarts the screen-awake timeout
            if isAuthorized { startTracking() }
            refreshPatterns()
            syncGeofencesIfStale()
            runGuard()
        } else {
            if active != nil {
                // Waiting for A is not away: do not start a pause clock.
                if StartGate.shouldApplyAwayRules(waitingForStart: active?.waitingForStart ?? false) {
                    backgroundedAt = backgroundedAt ?? now
                    if var state = active {
                        state.backgroundedAt = backgroundedAt
                        if state.away == nil || state.away?.returnedAt != nil {
                            // A short silence still open from the last return carries over (same last fix).
                            state.away = AwayFixTracker(start: max(0, (backgroundedAt ?? now).timeIntervalSince(state.startedAt)),
                                                        lastFix: state.away?.lastFix ?? newestFixPoint(state))
                        }
                        active = state
                    }
                }
                persistActiveDrive()
            }
            // During a session, leave location updates running: `allowsBackgroundLocationUpdates` is on for exactly
            // the session, so the track continues while another app is in front. With no session, stop.
            if active == nil {
                if let locationSource {
                    locationSource.stop()
                } else {
                    manager.stopUpdatingLocation()
                }
            }
        }
        updateIdleTimer()
    }

    /// The app is back after a true background stretch that began at `away` (returned to the screen, or relaunched).
    /// Judged by the fixes that arrived meanwhile (`AwayFixTracker`), not by the time away.
    private func applyReturn(from away: Date, now: Date = Date()) {
        guard var state = active, pendingFinish == nil else { return }
        guard StartGate.shouldApplyAwayRules(waitingForStart: state.waitingForStart) else { return }
        let nowOffset = now.timeIntervalSince(state.startedAt)
        // An older snapshot (relaunch) has no tracker: rebuild one from the last stored point.
        var tracker = state.away ?? AwayFixTracker(start: max(0, away.timeIntervalSince(state.startedAt)),
                                                   lastFix: state.points.last)
        switch tracker.verdict(at: nowOffset, maxImpliedSpeed: state.mode.fixProfile.maxImpliedSpeed) {
        case .end:
            endForTrackingGap(state)
            return
        case .pause(let hole):
            if !state.pauses.contains(hole) { state.pauses.append(hole) }
            state.away = nil
            statusMessage = Self.awayHoleMessage(hole)
        case .pending:
            tracker.returnedAt = nowOffset
            state.away = tracker
        case .counts:
            state.away = nil
        }
        state.backgroundedAt = nil
        active = state
        persistActiveDrive()
    }

    static func awayHoleMessage(_ hole: DrivePause) -> String {
        "Ghost Lap got no GPS for \(TimeUtils.durationString(hole.end - hole.start)) while it was in the background. Timing carried on, but this run can no longer become your ghost."
    }

    /// The newest accepted fix of this run as a breadcrumb-time point (stationary fixes add no breadcrumb).
    private func newestFixPoint(_ state: ActiveDriveState) -> BreadcrumbPoint? {
        if let loc = lastTrackFix, loc.timestamp > state.startedAt {
            let t = loc.timestamp.timeIntervalSince(state.startedAt)
            if t >= (state.points.last?.t ?? -1) {
                return BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, t: t)
            }
        }
        return state.points.last
    }

    /// Feeds one accepted fix to the background tracker (before it is appended, so a hole found here is already a
    /// pause when the fix's distance is credited). After a return with a short silence open, this fix settles it.
    private func noteAwayFix(_ loc: CLLocation, in state: inout ActiveDriveState) {
        guard var tracker = state.away else { return }
        let point = BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                    t: loc.timestamp.timeIntervalSince(state.startedAt))
        let limit = state.mode.fixProfile.maxImpliedSpeed
        if tracker.returnedAt != nil {
            if let last = tracker.lastFix,
               let hole = GhostEligibility.backgroundGapBreak(from: last, to: point, maxImpliedSpeed: limit),
               !state.pauses.contains(hole) {
                state.pauses.append(hole)
                statusMessage = Self.awayHoleMessage(hole)
            }
            state.away = nil
            return
        }
        let hadHole = tracker.broken != nil
        tracker.noteFix(point, maxImpliedSpeed: limit)
        if !hadHole, let hole = tracker.broken, !state.pauses.contains(hole) {
            state.pauses.append(hole)
        }
        state.away = tracker
    }

    /// The pauses of a run that finished `duration` seconds in: scene holes so far plus a background stretch still
    /// open at the finish (settled by the final point), only those that began before the arrival.
    private func sessionPauses(_ state: ActiveDriveState, duration: TimeInterval,
                               points: [BreadcrumbPoint]) -> [DrivePause] {
        var all = state.pauses
        if let tracker = state.away,
           let hole = tracker.closingPause(arrival: duration, lastPoint: points.last,
                                           maxImpliedSpeed: state.mode.fixProfile.maxImpliedSpeed),
           !all.contains(hole) {
            all.append(hole)
        }
        return DrivePolicy.pausesBefore(arrivalOffset: duration, all)
    }

    /// Keep the screen awake while a drive is running, and while the app is open and waiting to auto-start
    /// (a route start is within 3 km), but only until nothing has moved for 12 minutes (`ScreenAwakePolicy`).
    /// After that the normal Auto-Lock applies again; moving or reopening the app restarts the clock.
    private func updateIdleTimer() {
        idleWatch?.cancel()
        idleWatch = nil
        let here = lastLocation.map { GeoPoint($0.coordinate) }
        let armed = isAuthorized && startDetector.isArmed(routes: armedRoutes.map { $0.geometry }, position: here)
        let since = Date().timeIntervalSince(lastMovementAt)
        let keep = isForeground && screenPolicy.shouldKeepAwake(driveActive: active != nil, armed: armed, secondsSinceMovement: since)
        UIApplication.shared.isIdleTimerDisabled = keep
        if keep, active == nil {
            // No fixes arrive while parked, so re-check when the timeout is due.
            let wait = screenPolicy.secondsUntilSleep(secondsSinceMovement: since) + 1
            idleWatch = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if Task.isCancelled { return }
                self?.updateIdleTimer()
            }
        }
    }

    // MARK: Tracking

    private func startTracking() {
        guard isAuthorized else { return }
        applyLocationSettings()
        // Idle: foreground only. During a session `applyLocationSettings` turned background updates on.
        if let locationSource {
            locationSource.start()
        } else {
            manager.startUpdatingLocation()
        }
    }

    /// Fixes from a non-phone `LocationSource` (none ship yet): converted and run through the same pipeline as the
    /// phone's, so filters, lap timing and persistence do not care where a fix came from.
    func ingest(_ fixes: [LocationFix]) {
        guard !fixes.isEmpty else { return }
        handle(locations: fixes.map(\.clLocation))
    }

    /// Name and nominal rate of the current position source, for diagnostics.
    var locationSourceDescription: String {
        guard let locationSource else { return "iPhone GPS" }
        return "\(locationSource.name), about \(Int(locationSource.nominalRateHz.rounded())) Hz"
    }

    /// During a drive (including waiting for A): best-for-navigation accuracy and every fix
    /// (no distance filter), so crossings can be interpolated between 1 Hz fixes. Idle on the
    /// Drive tab: the previous lighter settings. Only these two values change between the modes.
    /// Activity type follows the mode: `.fitness` on foot, `.automotiveNavigation` for a drive (as before) and for a
    /// track session (with best-for-navigation accuracy and no distance filter while it runs, like a drive).
    /// - Parameter locationLost: permission was revoked or a denied error arrived (`LocationAccessPolicy.lossAction`):
    ///   background updates off even if a session is still open.
    private func applyLocationSettings(locationLost: Bool = false) {
        let driving = active != nil
        let accuracy = driving ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        let filter = driving ? kCLDistanceFilterNone : 10
        let activity: CLActivityType = sessionMode.isOnFoot ? .fitness : .automotiveNavigation
        if manager.desiredAccuracy != accuracy { manager.desiredAccuracy = accuracy }
        if manager.distanceFilter != filter { manager.distanceFilter = filter }
        if manager.activityType != activity { manager.activityType = activity }
        if manager.pausesLocationUpdatesAutomatically { manager.pausesLocationUpdatesAutomatically = false }
        // Background location only for exactly the session the user started (When In Use; the blue indicator shows).
        // Called again from `endActiveDriveState`, so stop, discard, auto-end, false start and errors all turn it off.
        // A revoked permission or a denied error turns them off too, even mid-session (pre-submit security check).
        let background = LocationAccessPolicy.backgroundUpdates(sessionActive: driving,
                                                                authorized: isAuthorized && !locationLost)
        if manager.allowsBackgroundLocationUpdates != background { manager.allowsBackgroundLocationUpdates = background }
        if manager.showsBackgroundLocationIndicator != background { manager.showsBackgroundLocationIndicator = background }
        applyModeTuning()
    }

    /// The mode the center-tab picker starts (`@AppStorage(AppMode.storageKey)`, falling back to the pre-merge key).
    private var selectedMode: ActivityMode { AppMode.stored().activity }

    /// The run in progress decides; with none, the selected mode.
    var sessionMode: ActivityMode {
        active?.mode ?? selectedMode
    }

    /// Walk/run tuning (docs/modes.md): fix-filter limits, Kalman noise and the drive rules follow `sessionMode`.
    /// A drive gets exactly the previous values (`.drive` profiles, `DrivePolicy()`).
    private func applyModeTuning() {
        let mode = sessionMode
        if fixFilter.profile != mode.fixProfile { fixFilter.setProfile(mode.fixProfile) }
        if kalman.profile != mode.kalmanProfile { kalman.reset(profile: mode.kalmanProfile) }
        policy = mode.policy
    }

    /// The picker changed the selected mode while idle: re-apply the activity type and the warning rules.
    func selectedModeChanged() {
        guard active == nil else { return }
        applyLocationSettings()
        updateWarnings()
    }

    private func stopTrackingIfIdle() {
        guard active == nil, !isForeground else { return }
        if let locationSource {
            locationSource.stop()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    // MARK: Geofences

    /// Rebuild the start/end geofences for every route with auto-detect on.
    /// Call after saving, editing or deleting routes (this always rebuilds).
    func syncGeofences() {
        rebuildGeofences(resetDetector: true)
    }

    /// Coming back to the screen: rebuild only if the last rebuild is over a minute old and no drive is running.
    /// Does not reset the start detector.
    private func syncGeofencesIfStale() {
        guard active == nil else { return }
        if let last = lastGeofenceSync, Date().timeIntervalSince(last) < 60 { return }
        rebuildGeofences(resetDetector: false)
    }

    private func rebuildGeofences(resetDetector: Bool) {
        // Locked phone: the store cannot be read, and a failed read must not look like "no routes" (it would stop all
        // monitoring). Do it after the unlock (R4-L3).
        guard protectedDataAvailable else { needsRefreshAfterUnlock = true; return }
        lastGeofenceSync = Date()
        for region in manager.monitoredRegions {
            if region.identifier.hasPrefix(Self.startPrefix) || region.identifier.hasPrefix(Self.endPrefix) {
                manager.stopMonitoring(for: region)
            }
        }
        geofenceIssue = nil
        armedRoutes = []
        if resetDetector { startDetector.reset() }
        defer { updateIdleTimer() }
        guard let container, isAuthorized else { return }
        let all = (try? container.mainContext.fetch(FetchDescriptor<SavedRoute>())) ?? []
        let routes = all.filter { $0.autoDetect }.sorted { $0.createdAt < $1.createdAt }
        // Backup start detection from GPS while the app is open. Not limited by the 20-region budget.
        armedRoutes = routes.map { (id: $0.id, geometry: $0.geometry) }
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else {
            geofenceIssue = LocationAccessPolicy.monitoringUnavailableMessage
            return
        }
        // iOS allows 20 regions per app; each route needs 2. Watch the oldest routes and say so if some are left out.
        let plan = GeofenceBudget.plan(autoDetectRoutes: routes.count)
        geofenceIssue = GeofenceBudget.message(for: plan)

        for route in routes.prefix(plan.monitored) {
            let radius = min(max(route.geofenceRadius, 100), manager.maximumRegionMonitoringDistance)

            let start = CLCircularRegion(center: route.start.coordinate, radius: radius,
                                         identifier: Self.startPrefix + route.id.uuidString)
            // F7: keep notifyOnEntry off. A start-region entry would only re-arm,
            // but arriving home at a reverse-route start would re-arm and, after the
            // cooldown, a good-accuracy GPS jump could start a new drive (F4).
            // Garage recovery is region-exit-after-cooldown (and a deferred confirming
            // fix). Destination entry (`end.notifyOnEntry`) is unchanged.
            start.notifyOnEntry = false
            start.notifyOnExit = true
            manager.startMonitoring(for: start)

            let end = CLCircularRegion(center: route.end.coordinate, radius: radius,
                                       identifier: Self.endPrefix + route.id.uuidString)
            end.notifyOnEntry = true
            end.notifyOnExit = false
            manager.startMonitoring(for: end)
        }
    }

    // MARK: Drive lifecycle

    /// The Drive screen's picked route, or nil when Free is picked. Only that route gets the instant auto start.
    func setQuickStartRoute(_ id: UUID?) {
        quickStartRouteID = id
    }

    func fetchRoute(id: UUID) -> SavedRoute? {
        guard let container else { return nil }
        let descriptor = FetchDescriptor<SavedRoute>(predicate: #Predicate<SavedRoute> { $0.id == id })
        return (try? container.mainContext.fetch(descriptor))?.first
    }

    /// - Parameter startPoint: where an auto-start left the start circle (interpolated between two fixes, with
    ///   `date` its time). The run's clock and path begin there; buffered fixes after it are kept on the path.
    /// - Parameter mode: walk, run or drive; nil uses the selected mode (auto-start included).
    func startDrive(route: SavedRoute, auto: Bool, at date: Date = Date(), startPoint: GeoPoint? = nil,
                    mode: ActivityMode? = nil, fromRegionExit: Bool = false) {
        guard active == nil else { return }
        // Auto-start: GPS backup needs cooldown + re-arm (F4). A region exit after the
        // cooldown may start without a GPS re-arm so a garage start is not stuck (F6).
        if auto {
            let allowed = fromRegionExit
                ? startDetector.allowsRegionExitStart(routeID: route.id, at: date)
                : startDetector.allowsAutoStart(routeID: route.id, at: date)
            if !allowed { return }
        }
        var runMode = mode.map { $0.isSelectable ? $0 : .drive } ?? selectedMode
        // A track is always timed in track mode; track mode needs a track (an auto-start on a commute is a drive).
        if route.isTrack {
            runMode = .track
        } else if runMode == .track {
            guard auto else {
                statusMessage = Self.trackNeedsTrackMessage
                return
            }
            runMode = .drive
        }
        guard StoreRecoveryPolicy.canStartDrive(storeIsTemporary: storeIsTemporary) else {
            statusMessage = StoreRecoveryPolicy.cannotStartMessage(for: runMode)
            return
        }
        statusMessage = nil
        let recent = lastLocation.flatMap { loc -> GeoPoint? in
            abs(loc.timestamp.timeIntervalSince(date)) < 30 ? GeoPoint(loc.coordinate) : nil
        }
        // Auto-start already begins on leaving the circle. A manual Start of a route run waits until the car
        // leaves the start circle (Dec 18 2026), so the clock never includes time spent sitting in it.
        // A track session has no start gate: the clock runs from Start, laps begin at the first line crossing.
        // A Walk/Run on a lap line starts on reaching the circle (a building loop never leaves it).
        let opensOnExit = StartGate.opensOnExit(isTrack: runMode == .track,
                                                onFootLapLine: runMode.isOnFoot && route.walkLapLayout != nil)
        let alreadyAtStart = auto || runMode == .track
            || (!opensOnExit && (recent.map { StartGate.isInside($0, route: route.geometry) } ?? false))
        startGateLastInside = nil
        if !alreadyAtStart, opensOnExit, let loc = lastLocation, recent != nil,
           StartGate.isInside(GeoPoint(loc.coordinate), route: route.geometry) {
            startGateLastInside = (point: GeoPoint(loc.coordinate), time: loc.timestamp)
        }
        var state = ActiveDriveState(routeID: route.id, routeName: route.name, startedAt: date,
                                     autoStarted: auto, points: [], distanceMeters: 0,
                                     waitingForStart: !alreadyAtStart,
                                     activityRaw: runMode.storedRaw)
        if auto, let startPoint {
            // The clock and path begin at the start-circle exit; buffered good fixes after it stay on the path.
            // Nothing from inside the circle is kept, however long the app was open there.
            applyBackfill(AutoStartBackfill.path(from: startFixBuffer.snapshot, exitPoint: startPoint, exitTime: date,
                                                 exitSpeed: lastLocation.flatMap { BreadcrumbPoint.validSpeed($0.speed) }),
                          to: &state)
        } else if let startPoint {
            state.resetTrack(to: BreadcrumbPoint(lat: startPoint.latitude, lon: startPoint.longitude, t: 0,
                                                 speed: lastLocation.flatMap { BreadcrumbPoint.validSpeed($0.speed) }))
        } else if alreadyAtStart, let loc = lastLocation, recent != nil,
                  StartPathGate.accepts(Self.fixSample(loc), sessionStart: date, now: date) {
            // Do not seed the path with a stale or still-settling cached fix (it cuts across yards).
            state.resetTrack(to: BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                                 t: 0, speed: BreadcrumbPoint.validSpeed(loc.speed),
                                                 acc: loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil))
        }
        startFixBuffer.removeAll()
        if runMode.isOnFoot, let layout = route.walkLapLayout {
            state.walkLapLayout = layout
        }
        kalman.reset(profile: runMode.kalmanProfile)
        active = state
        applyModeTuning()
        // However this drive started (button, geofence exit, GPS), the start circle counts as already left,
        // so the first fix at the destination later cannot look like a new start.
        startDetector.markStarted(routeID: route.id)
        lastResult = nil
        ghostDelta = nil
        ghostTrend = .steady
        ghostVoiceOver = nil
        lastWarned = [:]
        prepareGhost(for: route)
        setUpLapTiming(route: route)
        refreshPatterns()
        persistActiveDrive()
        startTracking()
        startGuardLoop()
        updateIdleTimer()
    }

    /// "Free drive": timing with no route (drive, walk or run; never a track). It starts at the tap, has no
    /// destination, ghost or runaway guard, and runs until Stop, which saves it under the route whose start and
    /// destination it matches or offers to save it as a new route (`saveFreeDrive`).
    func startFreeDrive(at date: Date = Date(), mode: ActivityMode? = nil) {
        guard active == nil else { return }
        var runMode = mode.map { $0.isSelectable ? $0 : .drive } ?? selectedMode
        if runMode == .track { runMode = .drive }
        guard StoreRecoveryPolicy.canStartDrive(storeIsTemporary: storeIsTemporary) else {
            statusMessage = StoreRecoveryPolicy.cannotStartMessage(for: runMode)
            return
        }
        statusMessage = nil
        var state = ActiveDriveState(routeID: UUID(), routeName: "Free \(runMode.noun(count: 1))", startedAt: date,
                                     autoStarted: false, points: [], distanceMeters: 0, waitingForStart: false,
                                     activityRaw: runMode.storedRaw, isFreeDrive: true)
        if let loc = lastLocation, StartPathGate.accepts(Self.fixSample(loc), sessionStart: date, now: date) {
            state.resetTrack(to: BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                                 t: 0, speed: BreadcrumbPoint.validSpeed(loc.speed),
                                                 acc: loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil))
        }
        startFixBuffer.removeAll()
        if runMode.isOnFoot, let layout = pendingWalkLapLayout {
            state.walkLapLayout = layout
        }
        kalman.reset(profile: runMode.kalmanProfile)
        arrivalCrossing.reset()
        active = state
        applyModeTuning()
        lastResult = nil
        liveGap.reset()
        ghostDelta = nil
        ghostTrend = .steady
        ghostVoiceOver = nil
        ghostTotalDuration = nil
        lastWarned = [:]
        setUpLapTiming()
        refreshPatterns()
        persistActiveDrive()
        startTracking()
        startGuardLoop()
        updateIdleTimer()
    }

    /// Saves a free drive: under the matching route as a normal run (recomputed there like any run), or, when no
    /// route matches, as a run with no route while the new-route sheet asks for a name (Save) or Discard.
    private func saveFreeDrive(state: ActiveDriveState, arrival: Date, duration: TimeInterval,
                               points: [BreadcrumbPoint], arrivalFix: CLLocation?, container: ModelContainer) {
        let mode = state.mode
        if let why = RouteFiling.freeDriveReject(duration: duration, points: points, onFoot: mode.isOnFoot, policy: policy) {
            statusMessage = why.message
            return
        }
        let pauses = sessionPauses(state, duration: duration, points: points)
        let smoothedPoints = state.smoothed.count == state.points.count
            ? trackWithLastFix(state, duration: duration, fix: arrivalFix, base: state.smoothed)
            : points
        let distance = Breadcrumbs.length(of: smoothedPoints, excluding: pauses)
        let eligible = GhostEligibility.isEligible(scenePauses: pauses, points: points, arrivalOffset: duration)
        let routes = allRoutes()
        let outcome = RouteFiling.freeDriveOutcome(points: points, routes: DriveFiling.candidates(routes), policy: policy)
        let drive = Drive(departure: state.startedAt, arrival: arrival, breadcrumbs: points,
                          distanceMeters: distance, wasAutoStarted: false, route: nil,
                          ghostEligible: eligible, savedAnyway: false, activityRaw: state.activityRaw)
        attachWalkLaps(to: drive, state: state, points: points, pauses: pauses)
        container.mainContext.insert(drive)
        if case .fileUnder(let match)? = outcome, let route = routes.first(where: { $0.id == match.id }) {
            let prior = route.stats(for: mode)
            DriveFiling.file(drive, under: route, context: container.mainContext, sessionHadDestination: false)
            guard commitFinishedSession(container, state: state, arrival: arrival) else { return }
            let wasBest = drive.countsTowardGhost(in: mode) && (prior == nil || duration < (prior?.best ?? .infinity))
            lastResult = DriveResult(routeName: route.name, duration: duration, wasBest: wasBest,
                                     previousBest: prior?.best, average: prior?.average, autoStarted: false,
                                     note: drive.savedAnyway ? DrivePolicy.saveAnywayNote : nil, driveID: drive.id, activity: mode)
            statusMessage = "Saved under \u{201C}\(route.name)\u{201D}: it started and ended at that route's start and destination."
        } else {
            guard commitFinishedSession(container, state: state, arrival: arrival) else { return }
            pendingNewRoute = NewRouteOffer(driveID: drive.id,
                                            suggestedName: RouteFiling.suggestedName(mode: mode, date: state.startedAt),
                                            currentRouteName: nil, noun: mode.noun(count: 1))
        }
    }

    /// Stop timing. The drive is saved only if `DrivePolicy.completion` says it really reached the
    /// destination and looks like a real run; anything else is thrown away with a message.
    /// - Parameter forceSave: the driver chose "Save anyway" after stopping away from the destination. Such a run is saved
    ///   but is never ghost-eligible (so it counts in no average, ghost, worst or prediction).
    /// - Parameter arrivalFix: the interpolated finish crossing, when the GPS path entered the end circle
    ///   between two fixes. Nil uses the last fix, as before.
    func finishDrive(arrival: Date = Date(), reason: String? = nil, forceSave: Bool = false,
                     arrivalFix finishFix: CLLocation? = nil) {
        guard let state = active else { return }
        if state.waitingForStart {
            _ = cancelDrive(byUser: false)
            return
        }
        // Protected data may be unavailable while the phone is locked. Remember the arrival time and the
        // last fix and leave the drive open; it is finished from this record when protected data is available again
        // (before any "away" handling), see `runPendingFinish` (R4-M1).
        guard protectedDataAvailable else {
            let new = PendingFinish(arrival: arrival, forceSave: forceSave, reason: reason)
            if pendingFinish == nil { pendingFinishFix = finishFix ?? lastLocation }
            pendingFinish = PendingFinish.merged(existing: pendingFinish, new: new)
            return
        }
        // A finish that waited for the unlock and a new request merge: earliest arrival, Save anyway if either asked (R5-L2).
        var arrival = arrival, reason = reason, forceSave = forceSave
        if let waiting = pendingFinish {
            let merged = PendingFinish.merged(existing: waiting, new: PendingFinish(arrival: arrival, forceSave: forceSave, reason: reason))
            arrival = merged.arrival; reason = merged.reason; forceSave = merged.forceSave
        }
        let arrivalFix = pendingFinish != nil ? pendingFinishFix : (finishFix ?? lastLocation)
        pendingFinish = nil
        pendingFinishFix = nil
        defer {
            endActiveDriveState()
            stopTrackingIfIdle()
        }

        if state.isFreeDrive, let container {
            let duration = arrival.timeIntervalSince(state.startedAt)
            saveFreeDrive(state: state, arrival: arrival, duration: duration,
                          points: trackWithLastFix(state, duration: duration, fix: arrivalFix),
                          arrivalFix: arrivalFix, container: container)
            if let reason, unsavedSnapshot == nil { statusMessage = reason }
            return
        }

        guard let container, let route = fetchRoute(id: state.routeID) else {
            statusMessage = SessionNoun.routeDeletedNotSaved(state.mode)
            return
        }

        let duration = arrival.timeIntervalSince(state.startedAt)
        let points = trackWithLastFix(state, duration: duration, fix: arrivalFix)

        if state.mode.isTrack {
            saveTrackSession(state: state, route: route, arrival: arrival, duration: duration, points: points,
                             container: container)
            if let reason, unsavedSnapshot == nil { statusMessage = reason }
            return
        }

        // A Walk/Run with a lap line is timed by crossings, not by reaching a destination. Manual stop
        // always counts (same rule as a free walk); completed laps are stored on the drive.
        if isWalkLapSession(state) {
            saveWalkLapSession(state: state, route: route, arrival: arrival, duration: duration,
                               points: points, arrivalFix: arrivalFix, container: container)
            if let reason, unsavedSnapshot == nil { statusMessage = reason }
            return
        }

        let mode = state.mode
        let priorStats = route.stats(for: mode)
        let verdict = policy.completion(duration: duration, points: points, route: route.geometry,
                                        typicalDuration: typicalDuration(of: route))
        var savedAnyway = false
        if case .rejected(let why) = verdict {
            guard forceSave, DrivePolicy.canSaveAnyway(why) else {
                statusMessage = why.message(for: mode)
                // Also shown in the snackbar by the report button, so it is seen without scrolling.
                return
            }
            savedAnyway = true
        }

        // No distance is credited across a pause, and a paused run can never become the ghost. Pauses that began after the
        // arrival (the app was away while the finish waited for the unlock) are not part of the drive (R4-M1).
        // Eligibility is `GhostEligibility`: only a hole in the track (no fixes in the background that the track cannot
        // bridge, or a path-breaking GPS gap) excludes the run; background time with fixes flowing does not.
        let pauses = sessionPauses(state, duration: duration, points: points)
        // Saved distance = the smoothed track (same as the live readout); timing and policy use the raw `points`.
        let smoothedPoints = state.smoothed.count == state.points.count
            ? trackWithLastFix(state, duration: duration, fix: arrivalFix, base: state.smoothed)
            : points
        let distance = Breadcrumbs.length(of: smoothedPoints, excluding: pauses)
        let eligible = GhostEligibility.isEligible(scenePauses: pauses, points: points,
                                                   arrivalOffset: duration, savedAnyway: savedAnyway)
        let drive = Drive(departure: state.startedAt, arrival: arrival, breadcrumbs: points,
                          distanceMeters: distance, wasAutoStarted: state.autoStarted, route: route,
                          ghostEligible: eligible,
                          savedAnyway: savedAnyway,
                          activityRaw: state.activityRaw)
        // Detect a branch against the usual path (the prior ghost) before insert, so a faster
        // shortcut cannot become the ghost. Existing drives stay nil until a later run is detected.
        // Only runs of the same mode: a walk's shortcut is not a branch off the driving path.
        let usualPoints = route.ghostDrive(for: mode)?.breadcrumbs ?? []
        var prototypes: [UUID: [BreadcrumbPoint]] = [:]
        var prototypeDuration: [UUID: Double] = [:]
        for prior in route.drives(for: mode) {
            guard let g = prior.alternateGroupId else { continue }
            let better = prototypeDuration[g].map { prior.duration < $0 } ?? true
            if better {
                prototypes[g] = prior.breadcrumbs
                prototypeDuration[g] = prior.duration
            }
        }
        let existing = prototypes.map { AlternateRoutes.ExistingBranch(groupId: $0.key, points: $0.value) }
        if let assignment = AlternateRoutes.assignment(drive: points, usual: usualPoints, existing: existing) {
            drive.alternateGroupId = assignment.groupId
            drive.splitMeters = assignment.detection.splitMeters
            drive.rejoinMeters = assignment.detection.rejoinMeters
        }
        container.mainContext.insert(drive)
        guard commitFinishedSession(container, state: state, arrival: arrival) else { return }

        let wasBest = drive.countsTowardGhost(in: mode)
            && (priorStats == nil || duration < (priorStats?.best ?? .infinity))
        lastResult = DriveResult(routeName: route.name, duration: duration, wasBest: wasBest,
                                 previousBest: priorStats?.best, average: priorStats?.average,
                                 autoStarted: state.autoStarted,
                                 note: savedAnyway ? DrivePolicy.saveAnywayNote : nil,
                                 driveID: drive.id, activity: mode)
        if let reason, unsavedSnapshot == nil { statusMessage = reason }
    }

    /// The breadcrumb track plus the latest fix (a parked car sends no further fixes, so the last one may not be in the track yet).
    private func trackWithLastFix(_ state: ActiveDriveState, duration: TimeInterval, fix: CLLocation?,
                                  base: [BreadcrumbPoint]? = nil) -> [BreadcrumbPoint] {
        // Points recorded after the arrival (fixes that kept coming while the finish waited) are not part of the run.
        var points = PendingFinish.points(base ?? state.points, upTo: duration)
        // A fix after the arrival is parked jitter (or a late circle-entry interpolation). Do not
        // append it: the end of the run is the last real stop, not a later wander.
        if let loc = fix, loc.timestamp > state.startedAt {
            let t = loc.timestamp.timeIntervalSince(state.startedAt)
            if t <= duration + 1e-9 {
                let geo = GeoPoint(loc.coordinate)
                let duplicate = points.last.map { $0.geo.distance(to: geo) < 1 && abs($0.t - t) < 0.25 } ?? false
                if !duplicate {
                    points.append(BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                                  t: max(points.last?.t ?? 0, t),
                                                  speed: BreadcrumbPoint.validSpeed(loc.speed),
                                                  acc: loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil))
                }
            }
        }
        return points
    }

    /// Median duration of the route's clean runs of the session's mode (paused runs are excluded, like everywhere else).
    private func typicalDuration(of route: SavedRoute) -> TimeInterval? {
        DrivePolicy.typicalDuration(of: route.records(for: sessionMode).map { $0.duration })
    }

    /// The Stop button. A drive that looks real is saved; one stopped away from the destination asks first
    /// (`stopOffer`: Save anyway / Discard / Keep driving); one that cannot be saved is discarded with the reason.
    func requestStop(confirmed: Bool = false) {
        // Stop works at any speed. Moving: ask "End drive?" first (the Drive tab shows it).
        if active != nil, DriveSafety.stopNeedsConfirm(moving: isMovingNow, confirmed: confirmed) {
            stopConfirmPending = true
            return
        }
        stopConfirmPending = false
        if active?.waitingForStart == true {
            // Not a timed run yet: Stop discards it (after the "End drive?" confirm above if moving).
            _ = cancelDrive(byUser: false)
            return
        }
        // A free drive has no destination: Stop saves it and files it (`saveFreeDrive`).
        if active?.isFreeDrive == true {
            finishDrive(arrival: Date())
            return
        }
        guard let state = active, let route = fetchRoute(id: state.routeID) else {
            finishDrive()
            return
        }
        // Track, or a Walk/Run with a lap line: Stop ends the session (no destination rule); laps so far are kept.
        if state.mode.isTrack || isWalkLapSession(state) {
            finishDrive(arrival: Date())
            return
        }
        let now = Date()
        let duration = now.timeIntervalSince(state.startedAt)
        let completion = policy.completion(duration: duration, points: trackWithLastFix(state, duration: duration, fix: lastLocation),
                                           route: route.geometry, typicalDuration: typicalDuration(of: route))
        let decision = policy.stopDecision(completion)
        switch DriveSafety.stopAction(decision, moving: isMovingNow) {
        case .finishNow:
            finishDrive(arrival: now)
        case .showOffer:
            if case .offerSaveAnyway(let why) = decision {
                var offer = StopOffer(arrival: now, reason: why)
                if why == .didNotReachDestination {
                    let track = trackWithLastFix(state, duration: duration, fix: lastLocation)
                    if let first = track.first?.geo, let last = track.last?.geo {
                        switch RouteFiling.endMismatch(start: first, end: last, currentRouteID: route.id,
                                                       routes: DriveFiling.candidates(allRoutes()),
                                                       policy: policy) {
                        case .offerMove(let other): offer.moveTo = other
                        case .offerNewRouteOrKeep: offer.offersNewRoute = true
                        }
                    }
                }
                stopOffer = offer
            }
        case .saveAnywayNow:
            // Confirmed while moving: keep the run (History, not a ghost) instead of a dialog with Discard.
            finishDrive(arrival: now, forceSave: true)
        }
    }

    /// "Save anyway (not a ghost)".
    func saveStopOfferAnyway(_ offer: StopOffer) {
        guard active != nil else { return }
        stopOffer = nil
        finishDrive(arrival: offer.arrival, forceSave: true)
    }

    /// "Keep driving": drop the offer, the drive carries on.
    func dismissStopOffer() { stopOffer = nil }

    /// "Save under <other route>": saved like "Save anyway", then filed under the route whose start and destination
    /// it matched (eligibility, alternate group and bests recomputed there).
    func saveStopOfferMoving(_ offer: StopOffer) {
        guard active != nil, let target = offer.moveTo else { return }
        stopOffer = nil
        finishDrive(arrival: offer.arrival, forceSave: true)
        guard let container, let id = lastResult?.driveID, let drive = fetchDrive(id: id),
              let route = fetchRoute(id: target.id) else { return }
        DriveFiling.file(drive, under: route, context: container.mainContext)
        lastResult = DriveResult(routeName: route.name, duration: drive.duration, wasBest: route.stats(for: drive.activity)?.bestID == drive.id,
                                 previousBest: nil, average: nil, autoStarted: drive.wasAutoStarted,
                                 note: drive.savedAnyway ? DrivePolicy.saveAnywayNote : nil, driveID: drive.id, activity: drive.activity)
    }

    /// "Save as new route": saved like "Save anyway", then the new-route sheet opens for it (Keep leaves it here).
    func saveStopOfferAsNewRoute(_ offer: StopOffer) {
        guard let state = active else { return }
        stopOffer = nil
        finishDrive(arrival: offer.arrival, forceSave: true)
        guard let id = lastResult?.driveID else { return }
        lastResult = nil   // the new-route sheet comes first (two sheets cannot show at once)
        pendingNewRoute = NewRouteOffer(driveID: id,
                                        suggestedName: RouteFiling.suggestedName(mode: state.mode, date: state.startedAt),
                                        currentRouteName: state.routeName, noun: state.mode.noun(count: 1))
    }

    /// The new-route sheet's Save: makes the route from the run and files the run as its first run.
    /// - Returns: the new route's id (the Drive tab selects it).
    @discardableResult
    func saveNewRoute(_ offer: NewRouteOffer, name: String) -> UUID? {
        pendingNewRoute = nil
        guard let container, let drive = fetchDrive(id: offer.driveID) else { return nil }
        let clean = RouteFiling.cleanName(name, fallback: offer.suggestedName)
        guard let route = DriveFiling.makeRoute(from: drive, name: clean, context: container.mainContext) else { return nil }
        if drive.activity.isOnFoot, let layout = pendingWalkLapLayout {
            route.walkLapLayout = layout
            try? container.mainContext.save()
        }
        pendingWalkLapLayout = nil
        syncGeofences()
        statusMessage = "Saved \u{201C}\(route.name)\u{201D} with this \(drive.activity.noun(count: 1)) as its first run."
        return route.id
    }

    /// The new-route sheet's other choice: Keep (a run already on a route stays there) or Discard (a free drive).
    func declineNewRoute(_ offer: NewRouteOffer) {
        pendingNewRoute = nil
        guard offer.currentRouteName == nil, let container, let drive = fetchDrive(id: offer.driveID),
              drive.route == nil else { return }
        container.mainContext.delete(drive)
        try? container.mainContext.save()
        statusMessage = "Discarded. Nothing was saved."
    }

    /// Every saved route (for filing). Empty while the store is locked.
    private func allRoutes() -> [SavedRoute] {
        guard let container else { return [] }
        return (try? container.mainContext.fetch(FetchDescriptor<SavedRoute>())) ?? []
    }

    private func fetchDrive(id: UUID) -> Drive? {
        guard let container else { return nil }
        let descriptor = FetchDescriptor<Drive>(predicate: #Predicate<Drive> { $0.id == id })
        return (try? container.mainContext.fetch(descriptor))?.first
    }

    /// A free drive saved but never filed (the app closed with the new-route sheet open): offer it again.
    private func offerUnfiledFreeDrive() {
        guard pendingNewRoute == nil, protectedDataAvailable, let container,
              let drives = try? container.mainContext.fetch(FetchDescriptor<Drive>(sortBy: [SortDescriptor(\.departure, order: .reverse)])),
              let unfiled = drives.first(where: { $0.route == nil }) else { return }
        pendingNewRoute = NewRouteOffer(driveID: unfiled.id,
                                        suggestedName: RouteFiling.suggestedName(mode: unfiled.activity, date: unfiled.departure),
                                        currentRouteName: nil, noun: unfiled.activity.noun(count: 1))
    }

    /// True when a fresh fix shows the car moving. Discarding a drive is blocked then (`DriveSafety`).
    var isMovingNow: Bool {
        guard let loc = lastLocation else { return false }
        return DriveSafety.isMoving(speed: BreadcrumbPoint.validSpeed(loc.speed),
                                    fixAge: Date().timeIntervalSince(loc.timestamp))
    }

    /// Throw the drive away without saving. Frees auto start for the next commute.
    /// - Parameter byUser: the driver chose Discard. That is refused while a fresh fix shows the car moving (the same
    ///   `DriveSafety` rule as the Drive tab), so the lock holds even if a dialog was already open or the screen is a
    ///   moment out of date (R4-M2). The app's own cancels (false start, tracking gap, ...) are never refused.
    /// - Returns: false when the discard was refused.
    @discardableResult
    func cancelDrive(reason: DriveCancelReason? = nil, byUser: Bool = false) -> Bool {
        guard active != nil else { return true }
        if byUser, isMovingNow {
            stopOffer = nil
            reportNotice = ReportNotice(kind: .refused, message: DriveSafety.pullOverToDiscardMessage(for: sessionMode))
            return false
        }
        let mode = sessionMode
        endActiveDriveState()
        if let reason { statusMessage = reason.message(for: mode) }
        stopTrackingIfIdle()
        return true
    }

    /// Clears everything about the drive in progress (shared by save and cancel).
    private func endActiveDriveState() {
        // Any session end (auto or manual) starts the auto-start cooldown and re-arm, so a
        // noisy fix at a reverse-route start cannot immediately begin a new drive (F4).
        startDetector.noteAutoStop(at: Date())
        guardTask?.cancel()
        guardTask = nil
        backgroundedAt = nil
        stopOffer = nil
        stopConfirmPending = false
        pendingFinish = nil
        pendingFinishFix = nil
        active = nil
        kalman.reset()
        arrivalCrossing.reset()
        applyLocationSettings()
        liveGap.reset()
        ghostDelta = nil
        ghostTrend = .steady
        ghostVoiceOver = nil
        ghostTotalDuration = nil
        lapTimer = nil
        trackStatus = nil
        trackBestProfile = nil
        trackBestLap = nil
        // A session the store refused stays on disk, marked with its arrival, for the next launch to save.
        if let kept = unsavedSnapshot, let storage, let data = try? JSONEncoder().encode(kept),
           (try? storage.writeActiveDrive(data)) != nil {
            // kept
        } else {
            storage?.deleteActiveDrive()
        }
        unsavedSnapshot = nil
        updateIdleTimer()
    }

    /// Writes a finished session to the store. A refused write is reported (not swallowed), and the session's
    /// snapshot is kept with its arrival so the next launch tries again instead of losing the run.
    private func commitFinishedSession(_ container: ModelContainer, state: ActiveDriveState, arrival: Date) -> Bool {
        do {
            try container.mainContext.save()
            return true
        } catch {
            // Drop the refused insert, so it cannot make every later save fail too. The backup below keeps the run.
            container.mainContext.rollback()
            var kept = state
            kept.unsavedArrival = arrival
            unsavedSnapshot = kept
            statusMessage = SessionNoun.saveFailed(state.mode)
            return false
        }
    }

    /// A session with no destination keeps what it recorded up to a long GPS gap; a route drive that never
    /// arrived is still dropped (`SessionIdleTimeout.savesUpToGap`).
    private func endForTrackingGap(_ state: ActiveDriveState) {
        if SessionIdleTimeout.savesUpToGap(isFreeDrive: state.isFreeDrive, isTrack: state.mode.isTrack,
                                           isWalkLap: isWalkLapSession(state)) {
            let lastOffset = state.points.last?.t ?? 0
            finishDrive(arrival: state.startedAt.addingTimeInterval(lastOffset),
                        reason: SessionNoun.endedTrackingGapSaved(state.mode))
        } else {
            cancelDrive(reason: .trackingGap)
        }
    }

    /// Ends a session with no destination that has not moved for `SessionIdleTimeout.stillSeconds`, saved up to
    /// when it stopped. Waiting for the start is simply ended. Route drives have their own overdue rule.
    /// Returns true when it ended the session.
    private func endIfIdle(_ state: ActiveDriveState, now: Date) -> Bool {
        if state.waitingForStart {
            guard now.timeIntervalSince(lastMovementAt) >= SessionIdleTimeout.stillSeconds,
                  now.timeIntervalSince(state.startedAt) >= SessionIdleTimeout.stillSeconds else { return false }
            _ = cancelDrive(byUser: false)
            statusMessage = SessionNoun.endedIdleWaiting(state.mode)
            return true
        }
        guard SessionIdleTimeout.savesUpToGap(isFreeDrive: state.isFreeDrive, isTrack: state.mode.isTrack,
                                              isWalkLap: isWalkLapSession(state)) else { return false }
        let nowOffset = now.timeIntervalSince(state.startedAt)
        guard SessionIdleTimeout.shouldEnd(points: state.points, nowOffset: nowOffset) else { return false }
        let stoppedAt = SessionIdleTimeout.stillSinceOffset(points: state.points) ?? nowOffset
        finishDrive(arrival: state.startedAt.addingTimeInterval(stoppedAt), reason: SessionNoun.endedIdle(state.mode))
        return true
    }

    // MARK: Running guard (cancels false starts and runaway drives while the app is open)

    private func startGuardLoop() {
        guardTask?.cancel()
        guardTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.guardInterval)
                if Task.isCancelled { return }
                self?.runGuard()
            }
        }
    }

    /// Asks `DrivePolicy` whether the drive in progress is finished, should be cancelled, or should carry on.
    private func runGuard() {
        // A finish is waiting for the unlock: the drive already arrived, so no other verdict applies (R4-M1).
        if pendingFinish != nil { runPendingFinish(); return }
        guard let state = active else { return }
        if endIfIdle(state, now: Date()) { return }
        guard !state.waitingForStart, let route = fetchRoute(id: state.routeID) else { return }
        // A track session, or a Walk/Run with a lap line, has no destination and no overdue rule: it runs until Stop.
        if state.mode.isTrack || isWalkLapSession(state) { return }
        let now = Date()
        let typical = typicalDuration(of: route)
        let here = lastLocation.map { GeoPoint($0.coordinate) }
        // A parked car sends no new fixes, so arrival may only settle on this timer: finish here too.
        if finishIfSettled(state: state, route: route, typical: typical, now: now) {
            return
        }
        let verdict = policy.runningVerdict(
            elapsed: now.timeIntervalSince(state.startedAt),
            autoStarted: state.autoStarted,
            route: route.geometry,
            points: state.points,
            current: here,
            typicalDuration: typical)
        switch verdict {
        case .keep: break
        case .cancel(let why): cancelDrive(reason: why)
        case .finishAtDestination:
            // Overdue but at the destination: save now, even if the stop has not fully settled.
            // Arrival is when the car went still / the last moving fix, not the latest parked
            // lastFixDate, so the saved duration does not include the parked tail (F2).
            let nowOffset = max(0, now.timeIntervalSince(state.startedAt))
            let arrivalOffset = ArrivalTail.arrivalOffset(points: state.points, nowOffset: nowOffset,
                                                          live: state.tail, stillSince: state.stillSince)
            if case .finish(_, let endIndex) = ArrivalTail.decision(
                points: state.points, nowOffset: nowOffset, live: state.tail, stillSince: state.stillSince
            ) {
                trimActiveTrack(to: endIndex)
            }
            finishDrive(arrival: state.startedAt.addingTimeInterval(arrivalOffset))
        }
    }

    func dismissResult() { lastResult = nil }

    /// Loads this route's ghost path so the live screen can compare by distance, same as the summary.
    private func prepareGhost(for route: SavedRoute) {
        liveGap.reset()
        ghostTotalDuration = nil
        ghostDelta = nil
        ghostTrend = .steady
        // Track mode compares laps (`setUpTrackSession`), not whole sessions.
        guard !sessionMode.isTrack, let best = route.ghostDrive(for: sessionMode) else { return }
        liveGap.prepare(ghostPoints: best.breadcrumbs)
        guard liveGap.hasGhost else { return }
        ghostTotalDuration = best.duration
        // Seed immediately so a route that has a ghost never flashes the first-run empty state.
        if let state = active {
            let elapsed: TimeInterval
            if let loc = lastLocation {
                elapsed = max(0, loc.timestamp.timeIntervalSince(state.startedAt))
            } else {
                elapsed = 0
            }
            applyLiveGap(liveGap.update(elapsed: elapsed, distanceMeters: state.distanceMeters,
                                        position: lastLocation.flatMap(Self.ghostMatchPosition), now: Date()))
        }
    }

    /// A fix good enough (≤50 m) to place you on the ghost's path, else nil (the gap then goes by distance driven).
    private static func ghostMatchPosition(_ loc: CLLocation) -> GeoPoint? {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 50 else { return nil }
        return GeoPoint(loc.coordinate)
    }

    /// Publishes the smoothed gap on the main actor (callers are already on it).
    private func applyLiveGap(_ output: LiveGhostGap.Output) {
        ghostDelta = output.delta
        ghostTrend = output.trend
        if let text = output.announcement {
            ghostAnnounceSequence += 1
            ghostVoiceOver = GhostVoiceOverCue(sequence: ghostAnnounceSequence, text: text)
        }
    }

    // MARK: Persistence of the drive in progress

    /// Saves the snapshot of the drive in progress to the protected file. Skipped while protected data is
    /// unavailable; the previous snapshot stays.
    private func persistActiveDrive() {
        guard var state = active else { return }
        state.lastFixAt = lastFixDate
        state.backgroundedAt = backgroundedAt
        // Only a write that really happened resets the counter: a skipped one (locked phone) is retried on the next fix
        // and on the unlock (R4-L3).
        guard protectedDataAvailable, let storage,
              let data = try? JSONEncoder().encode(state) else { return }
        do {
            try storage.writeActiveDrive(data)
            pointsSincePersist = 0
        } catch {
            // Keep the counter: the next fix tries again.
        }
    }

    /// Re-applies file protection and the backup exclusion to everything in the store folder (the SQLite and external-data
    /// files appear lazily), at most once a minute (R4-L2). A failure is shown on the Drive tab, not hidden.
    private func reapplyProtectionIfDue(now: Date = Date()) {
        guard let storage, Throttle.isDue(last: lastProtectionReapply, now: now, interval: 60) else { return }
        lastProtectionReapply = now
        let result = storage.reapply()
        protectionIssue = result.failed > 0
            ? "Ghost Lap could not protect \(result.failed) of its saved-data files. They may be less private than intended."
            : nil
    }

    /// A finished session whose save the store refused (`commitFinishedSession`): finish it again, unless the
    /// store did keep it after all (a run with the same start time exists), then forget the snapshot either way.
    private func recoverUnsavedSession(_ state: ActiveDriveState, arrival: Date) {
        guard let container else { return }
        let start = state.startedAt
        let descriptor = FetchDescriptor<Drive>(predicate: #Predicate<Drive> { $0.departure == start })
        if let count = try? container.mainContext.fetchCount(descriptor), count > 0 {
            storage?.deleteActiveDrive()
            return
        }
        var resumed = state
        resumed.unsavedArrival = nil
        active = resumed
        applyLocationSettings()
        setUpLapTiming(route: fetchRoute(id: state.routeID))
        finishDrive(arrival: arrival)
    }

    private func restoreActiveDrive() {
        guard active == nil,
              let data = storage?.readActiveDrive(),
              let state = try? JSONDecoder().decode(ActiveDriveState.self, from: data) else { return }
        // A session that already finished but that the store refused: save it now.
        if let arrival = state.unsavedArrival {
            recoverUnsavedSession(state, arrival: arrival)
            return
        }
        // A session tracks in the background, so a snapshot whose last GPS fix is old means the app was closed (or
        // iOS ended it) and the run has a hole in it. More than 5 minutes: do not resume it.
        let silence = Date().timeIntervalSince(state.lastFixAt ?? state.startedAt)
        if !state.isFreeDrive, fetchRoute(id: state.routeID) == nil {
            storage?.deleteActiveDrive()
            return
        }
        // Waiting for A is not a tracking gap and not away, even if the last fix is old.
        let endedByGap = !state.waitingForStart && policy.trackingGapExceeded(silence)
        let keepsUpToGap = SessionIdleTimeout.savesUpToGap(isFreeDrive: state.isFreeDrive, isTrack: state.mode.isTrack,
                                                           isWalkLap: isWalkLapSession(state))
        if endedByGap, !keepsUpToGap {
            storage?.deleteActiveDrive()
            statusMessage = DriveCancelReason.trackingGap.message(for: state.mode)
            return
        }
        // A shorter true-background absence is handled by `applyReturn` below, only if the snapshot
        // stored `backgroundedAt` (not the last GPS timestamp). Skipped while waiting for A.
        active = state
        // A resumed walk gets its on-foot filter, Kalman, rules and activity type back.
        applyLocationSettings()
        // A route run whose stored track already reached the destination is finished there, before the gap and
        // away rules, so closing the app at the destination never throws away or pauses a run that arrived (R5-L1).
        if finishRestoredArrival(state) { return }
        if let route = fetchRoute(id: state.routeID) {
            prepareGhost(for: route)
        }
        // Replays saved points so laps and the best lap come back (track or Walk/Run lap line).
        setUpLapTiming(route: fetchRoute(id: state.routeID))
        // A free, track or lap-line session that lost GPS for too long: save it up to the last fix.
        if endedByGap {
            endForTrackingGap(state)
            updateIdleTimer()
            return
        }
        if StartGate.shouldApplyAwayRules(waitingForStart: state.waitingForStart),
           let away = GhostEligibility.restoreAwayStart(backgroundedAt: state.backgroundedAt,
                                                        lastFixAt: state.lastFixAt) {
            applyReturn(from: away)
        }
        if state.waitingForStart, let route = fetchRoute(id: state.routeID) {
            tryOpenStartGate(route: route, previous: nil,
                             current: lastLocation.map { GeoPoint($0.coordinate) },
                             currentTime: lastLocation?.timestamp ?? Date(),
                             currentSpeed: lastLocation.flatMap { BreadcrumbPoint.validSpeed($0.speed) })
        }
        updateIdleTimer()
    }

    /// Finishes a restored route run at the destination when its stored track already arrived there
    /// (`ArrivalTail.restoredFinish`). Free drives, track sessions, Walk/Run lap lines and a run still waiting for
    /// its start have no arrival to find. Call with `state` already set as `active`. Returns true when it finished.
    private func finishRestoredArrival(_ state: ActiveDriveState) -> Bool {
        guard !state.waitingForStart, !state.isFreeDrive, !state.mode.isTrack, !isWalkLapSession(state),
              let route = fetchRoute(id: state.routeID),
              let finish = ArrivalTail.restoredFinish(points: state.points, route: route.geometry, policy: policy,
                                                      typicalDuration: typicalDuration(of: route)) else { return false }
        prepareGhost(for: route)
        let arrival = state.startedAt.addingTimeInterval(finish.arrivalOffset)
        let arrivalFix = CLLocation(coordinate: CLLocationCoordinate2D(latitude: finish.point.latitude,
                                                                       longitude: finish.point.longitude),
                                    altitude: 0, horizontalAccuracy: state.points[finish.endIndex].acc ?? 10,
                                    verticalAccuracy: -1, timestamp: arrival)
        trimActiveTrack(to: finish.endIndex)
        finishDrive(arrival: arrival, reason: SessionNoun.savedAfterClosedAtDestination(state.mode),
                    arrivalFix: arrivalFix)
        return true
    }

    /// Official clock and track begin at A. Call on the main actor only.
    private func openStartGate(_ event: StartGate.Event, route: SavedRoute) {
        guard var state = active, state.waitingForStart else { return }
        startGateLastInside = nil
        state.waitingForStart = false
        state.startedAt = event.time
        state.resetTrack(to: BreadcrumbPoint(lat: event.point.latitude, lon: event.point.longitude,
                                             t: 0, speed: event.speed))
        kalman.reset()
        state.pauses = []
        state.backgroundedAt = nil
        state.away = nil
        active = state
        backgroundedAt = nil
        prepareGhost(for: route)
        persistActiveDrive()
    }

    private func tryOpenStartGate(route: SavedRoute,
                                  previous: (point: GeoPoint, time: Date)?,
                                  current: GeoPoint?,
                                  currentTime: Date,
                                  currentSpeed: Double?) {
        guard let current, let state = active, state.waitingForStart else { return }
        let opensOnExit = StartGate.opensOnExit(isTrack: state.mode.isTrack,
                                                onFootLapLine: state.mode.isOnFoot && state.walkLapLayout != nil)
        guard opensOnExit else {
            if let event = StartGate.evaluate(previous: previous, current: current, currentTime: currentTime,
                                              currentSpeed: currentSpeed, route: route.geometry) {
                openStartGate(event, route: route)
            }
            return
        }
        if StartGate.isInside(current, route: route.geometry) {
            startGateLastInside = (point: current, time: currentTime)
            return
        }
        // The fix just before this one is the latest inside fix when it was inside (several fixes in one batch).
        if let previous, StartGate.isInside(previous.point, route: route.geometry),
           previous.time >= (startGateLastInside?.time ?? .distantPast) {
            startGateLastInside = previous
        }
        if let event = StartGate.evaluateExit(lastInside: startGateLastInside, previous: previous, current: current,
                                              currentTime: currentTime, currentSpeed: currentSpeed,
                                              route: route.geometry) {
            openStartGate(event, route: route)
        }
    }

    // MARK: Markers

    /// Drop a marker at the current GPS fix (or at `point` when the user long-presses a map).
    /// Default tag is the last used tag, or Police. Siri "report police" calls `reportPolice`,
    /// which always uses the Police tag. A marker stays on this phone.
    @discardableResult
    func dropMarker(tag: MarkerTag? = nil, at point: GeoPoint? = nil, allowFreshFix: Bool = true) -> ReportOutcome {
        let resolved = tag ?? MarkerPreferences.lastTag()
        guard ReportIntentSpeech.canWrite(protectedDataAvailable: protectedDataAvailable) else {
            reportNotice = ReportNotice(kind: .refused, message: ReportNotice.refusedMessage(ReportIntentSpeech.lockedMessage))
            return .refused
        }
        guard let container else {
            reportNotice = ReportNotice(kind: .refused, message: ReportNotice.refusedMessage(ReportIntentSpeech.notReadyMessage))
            return .refused
        }
        let now = Date()
        if let point {
            return commitMarker(tag: resolved, point: point, now: now, container: container)
        }
        // Live drops (button, Siri) are drive-only: a walk or run in progress refuses them (docs/modes.md).
        if let state = active, !state.mode.allowsMarkers {
            reportNotice = ReportNotice(kind: .refused, message: ReportNotice.refusedMessage(Self.markersOffMessage(state.mode)))
            return .refused
        }
        let fixLocation = lastLocation ?? manager.location
        let previous: (point: GeoPoint, time: Date)? = {
            guard let p = lastReportPoint, let t = lastReportAt else { return nil }
            return (point: p, time: t)
        }()
        let decision = reportPolicy.decide(
            now: now,
            fix: fixLocation.map { (point: GeoPoint($0.coordinate), time: $0.timestamp) },
            speed: fixLocation.flatMap { BreadcrumbPoint.validSpeed($0.speed) },
            lastReport: previous)
        if decision.needsFreshFix, allowFreshFix, isAuthorized {
            pendingMarkerTag = resolved
            requestFreshFixForReport()
            return .pending
        }
        if decision != .accept {
            if ReportNotice.showsRefusal(decision) {
                reportNotice = ReportNotice(kind: .refused, message: ReportNotice.refusedMessage(decision.message))
            } else if let quiet = ReportNotice.duplicateNotice(current: reportNotice) {
                reportNotice = quiet
            }
            return .refused
        }
        guard let loc = fixLocation else { return .refused }
        return commitMarker(tag: resolved, point: GeoPoint(loc.coordinate), now: now, container: container)
    }

    /// Siri "report police" (and any caller that must force the Police tag). The Drive button calls `dropMarker(tag: nil)` so it uses the last-used tag.
    @discardableResult
    func reportPolice(allowFreshFix: Bool = true) -> ReportOutcome {
        dropMarker(tag: .police, allowFreshFix: allowFreshFix)
    }

    private func commitMarker(tag: MarkerTag, point: GeoPoint, now: Date, container: ModelContainer) -> ReportOutcome {
        let previous: (point: GeoPoint, time: Date)? = {
            guard let p = lastReportPoint, let t = lastReportAt else { return nil }
            return (point: p, time: t)
        }()
        // Debounce still applies for an explicit map drop at the same spot.
        if let last = previous,
           now.timeIntervalSince(last.time) < reportPolicy.debounceSeconds,
           last.point.distance(to: point) <= reportPolicy.sameSpotMeters {
            if let quiet = ReportNotice.duplicateNotice(current: reportNotice) {
                reportNotice = quiet
            }
            return .refused
        }
        let sighting = PoliceSighting(location: point, timestamp: now, tag: tag)
        container.mainContext.insert(sighting)
        try? container.mainContext.save()
        lastReportAt = sighting.timestamp
        lastReportPoint = point
        lastReportID = sighting.id
        MarkerPreferences.setLastTag(tag)
        reportNotice = ReportNotice(kind: .logged,
                                    message: ReportNotice.loggedMessage(for: tag),
                                    markerID: sighting.id,
                                    tag: tag)
        refreshPatterns()
        return .logged
    }

    /// Change the tag of the marker just dropped (Drive snackbar chips). Updates last-used.
    func retagLastMarker(_ tag: MarkerTag) {
        guard let container, let id = lastReportID else { return }
        let descriptor = FetchDescriptor<PoliceSighting>(predicate: #Predicate<PoliceSighting> { $0.id == id })
        guard let sighting = (try? container.mainContext.fetch(descriptor))?.first else { return }
        sighting.markerTag = tag
        try? container.mainContext.save()
        MarkerPreferences.setLastTag(tag)
        if let notice = reportNotice, notice.kind == .logged, notice.markerID == id {
            reportNotice = ReportNotice(kind: .logged,
                                        message: ReportNotice.loggedMessage(for: tag),
                                        markerID: id,
                                        tag: tag)
        }
        refreshPatterns()
    }

    /// Siri / App Intent path: same `reportPolice` rules, then wait out a pending fresh-fix so the spoken result
    /// is a confirmation or a refusal (not "getting a fix"). A report already waiting on GPS is left to finish
    /// (`requestFreshFixForReport` will not start a second one).
    func performReportPoliceIntent() async -> String {
        _ = reportPolice()
        return await waitForPendingMarkerSpeech()
    }

    func performDropMarkerIntent(tag: MarkerTag?) async -> String {
        _ = dropMarker(tag: tag)
        return await waitForPendingMarkerSpeech()
    }

    private func waitForPendingMarkerSpeech() async -> String {
        if pendingReport {
            let deadline = Date().addingTimeInterval(5)
            while pendingReport, Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        return ReportIntentSpeech.spoken(protectedDataAvailable: protectedDataAvailable, notice: reportNotice)
    }

        /// Undo for the report just logged: deletes it and clears the debounce so the driver can report again right away.
    func undoLastReport() {
        guard let container, let id = lastReportID else { return }
        let descriptor = FetchDescriptor<PoliceSighting>(predicate: #Predicate<PoliceSighting> { $0.id == id })
        if let sighting = (try? container.mainContext.fetch(descriptor))?.first {
            container.mainContext.delete(sighting)
            try? container.mainContext.save()
        }
        lastReportID = nil
        lastReportAt = nil
        lastReportPoint = nil
        reportNotice = nil
        refreshPatterns()
    }

    /// Hide the snackbar (the view calls this after its timer, only if it still shows the same notice).
    func clearReportNotice(id: UUID) {
        if reportNotice?.id == id { reportNotice = nil }
    }

    /// One-shot fresh fix for a report tap, with a short timeout.
    private func requestFreshFixForReport() {
        guard !pendingReport else { return }
        pendingReport = true
        reportNotice = ReportNotice(kind: .working, message: ReportNotice.workingMessage)
        manager.requestLocation()
        pendingReportTask?.cancel()
        pendingReportTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if Task.isCancelled { return }
            self?.finishPendingReport()
        }
    }

    /// The fresh fix arrived (or the wait timed out): decide the report with whatever fix we have now.
    private func finishPendingReport() {
        guard pendingReport else { return }
        pendingReport = false
        pendingReportTask?.cancel()
        pendingReportTask = nil
        reportNotice = nil
        let tag = pendingMarkerTag
        pendingMarkerTag = nil
        dropMarker(tag: tag, allowFreshFix: false)
        // Make sure continuous updates carry on after the one-shot request (some setups stop them).
        if isAuthorized, isForeground || active != nil { startTracking() }
    }

    func refreshPatterns() {
        guard let container else { return }
        // Locked: keep the patterns we have rather than replacing them with an empty list from a failed read (R4-L3).
        guard protectedDataAvailable else { needsRefreshAfterUnlock = true; return }
        let context = container.mainContext
        let sightings = (try? context.fetch(FetchDescriptor<PoliceSighting>())) ?? []
        let now = Date()
        let records = sightings.map { $0.record }
        // Patterns and predictions use every stored marker, including unpinned ones
        // hidden after 90 days. Nothing is auto-deleted.
        cachedPatterns = analyzer.patterns(for: records, now: now)
        updateWarnings()
    }

    /// Why a live marker drop was refused during a walk or run (shown, and spoken by Siri).
    static let onFootMarkerMessage = "Markers are off during a walk or run."
    /// Why a live marker drop (button or Siri) was refused during a track session.
    static let trackMarkerMessage = "Markers are off during a track session."
    /// Start in track mode on a route that is not a track.
    static let trackNeedsTrackMessage = "Track mode needs a track. Set one up first."

    static func markersOffMessage(_ mode: ActivityMode) -> String {
        mode.isTrack ? trackMarkerMessage : onFootMarkerMessage
    }

    private func updateWarnings() {
        // Marker warnings (spoken and on screen) are drive-only; the ghost gap is still spoken on foot.
        guard isForeground || active != nil, sessionMode.allowsMarkers, let loc = lastLocation else {
            if !warnings.isEmpty { warnings = [] }
            return
        }
        let now = Date()
        let matches = analyzer.warnings(for: cachedPatterns, near: GeoPoint(loc.coordinate), at: now)
            .filter { $0.pattern.tag.isDrivingAlert }
        warnings = matches
        var spoke = false
        for m in matches where m.distanceMeters < 2000 {
            let key = m.pattern.id
            if let last = lastWarned[key], now.timeIntervalSince(last) < 20 * 60 { continue }
            lastWarned[key] = now
            // The app is always open on screen now, so a notification would never show. Say it out loud instead.
            if !spoke {
                speak(WarningCue.spokenText(for: m.pattern.tag))
                spoke = true
            }
        }
    }

    /// Short spoken cue while the app is open. Uses the playback audio category so it is heard with the
    /// silent switch on, and lowers other audio (music, navigation) while it speaks.
    private func speak(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        try? session.setActive(true)
        speech.speak(AVSpeechUtterance(string: text))
    }

    // MARK: Location handling

    private func handle(locations: [CLLocation]) {
        // Track and crossing fixes pass `FixFilter` (accuracy, staleness, teleports). `lastLocation`
        // keeps the older, looser 100 m rule for markers, warnings and idle start detection.
        let now = Date()
        let previousTrackFix = lastTrackFix
        var trackFixes: [CLLocation] = []
        for loc in locations {
            let decision = fixFilter.evaluate(Self.fixSample(loc), now: now)
            if decision.isAccepted { trackFixes.append(loc) }
        }
        if let newest = trackFixes.last { lastTrackFix = newest }
        // Consecutive accepted fixes, oldest first, for interpolating crossings.
        var pairSource: [CLLocation] = []
        if let previousTrackFix { pairSource.append(previousTrackFix) }
        pairSource.append(contentsOf: trackFixes)
        let crossingFixes: [(point: GeoPoint, time: Date)] = pairSource.map { loc in
            (point: GeoPoint(loc.coordinate), time: loc.timestamp)
        }

        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 100 }
        guard let latest = good.last else { return }
        let previousFix = lastLocation
        if let previous = lastLocation {
            if previous.distance(from: latest) >= 20 { lastMovementAt = Date() }
        } else {
            lastMovementAt = Date()
        }
        lastLocation = latest
        lastFixDate = latest.timestamp
        if pendingReport { finishPendingReport() }
        if locationIssue != nil { locationIssue = nil }

        // Keep a short ring of good fixes while idle and in the foreground so auto-start can
        // backfill the path from the real start of motion. Never used in the background, and
        // never after a session has begun (When In Use, session-only background tracking).
        if active == nil, isForeground {
            for loc in trackFixes {
                startFixBuffer.append(Self.fixSample(loc), now: now)
            }
        }

        // Backup for the start geofence while the app is open: leaving a route's start circle starts a drive.
        // The detector is fed on EVERY fix, also during a drive (the result is ignored then), so it always knows the
        // car has left the start circle and cannot fire "just left" at the destination once the drive ends.
        if isForeground {
            let here = GeoPoint(latest.coordinate)
            var startedRoute: UUID?
            for r in armedRoutes {
                // A start needs an exit edge, then two consecutive fresh, ≤30 m fixes beyond r+75
                // (`StartDetector.observe`). Poor, cached and launch-time fixes never decide.
                // The route picked on the Drive screen starts at the first good fix past its start line.
                if startDetector.observe(routeID: r.id, route: r.geometry, position: here,
                                         accuracy: latest.horizontalAccuracy, timestamp: latest.timestamp,
                                         now: now, quickStart: r.id == quickStartRouteID),
                   startedRoute == nil {
                    startedRoute = r.id
                }
            }
            if active == nil, let id = startedRoute, let route = fetchRoute(id: id) {
                // Sub-second start: the moment the path last left the start circle, between two fixes, from the
                // backfill buffer and this batch (the confirming fixes may already be well past the line).
                let leftStart = AutoStartBackfill.lastExit(buffer: startFixBuffer.snapshot, recent: crossingFixes,
                                                           center: route.geometry.start,
                                                           radius: route.geometry.radius)
                let allowRegion = !startDetector.allowsAutoStart(routeID: id, at: now)
                startDrive(route: route, auto: true, at: leftStart?.time ?? Date(), startPoint: leftStart?.point,
                           fromRegionExit: allowRegion)
            }
        }
        updateIdleTimer()

        if var state = active {
            if state.waitingForStart {
                if let route = fetchRoute(id: state.routeID), let current = trackFixes.last {
                    let before: CLLocation?
                    if trackFixes.count >= 2 {
                        before = trackFixes[trackFixes.count - 2]
                    } else {
                        before = previousTrackFix ?? previousFix
                    }
                    tryOpenStartGate(route: route,
                                     previous: before.map { (GeoPoint($0.coordinate), $0.timestamp) },
                                     current: GeoPoint(current.coordinate),
                                     currentTime: current.timestamp,
                                     currentSpeed: BreadcrumbPoint.validSpeed(current.speed))
                    // If the gate just opened, credit this fix past A on the official track.
                    if var started = active, !started.waitingForStart {
                        if appendTrackFix(current, to: &started) {
                            pointsSincePersist += 1
                        }
                        active = started
                    }
                }
                if pointsSincePersist >= 15 { persistActiveDrive() }
                updateWarnings()
                return
            }
            // Fixes already on the backfilled path, or from before the official start, are not appended again.
            let alreadyAt = state.points.last.map { state.startedAt.addingTimeInterval($0.t) } ?? state.startedAt
            for loc in trackFixes where loc.timestamp > alreadyAt {
                noteAwayFix(loc, in: &state)
                if appendTrackFix(loc, to: &state) {
                    pointsSincePersist += 1
                }
            }
            active = state

            if state.mode.isTrack || isWalkLapSession(state) {
                // Laps, the live delta vs the best lap, no destination, no runaway guard.
                // Walk/Run keeps the map; the HUD reads `trackStatus` for count, times and the gap.
                updateTrackStatus(at: latest.timestamp)
                if pointsSincePersist >= 15 { persistActiveDrive() }
                updateWarnings()
                return
            }

            let here = GeoPoint(latest.coordinate)
            let elapsed = max(0, latest.timestamp.timeIntervalSince(state.startedAt))
            // Matched by place on the ghost's path, so the gap agrees with the recap's time difference.
            applyLiveGap(liveGap.update(elapsed: elapsed, distanceMeters: state.distanceMeters,
                                        position: Self.ghostMatchPosition(latest), now: Date()))

            if pointsSincePersist >= 15 { persistActiveDrive() }

            // GPS-based arrival check (the geofence event is a slower fallback). No fixed minimum time:
            // `DrivePolicy.hasArrived` finishes as soon as saving the drive would pass the validity rules.
            if let route = fetchRoute(id: state.routeID) {
                // Every accepted fix of the run feeds the crossing into the arrival area, so the saved
                // arrival is the moment the path crossed that line, not the first fix past it.
                let geometry = route.geometry
                let arrivalRadius = policy.arrivalRadius(route: geometry)
                for loc in trackFixes where loc.timestamp > state.startedAt {
                    arrivalCrossing.observe(point: GeoPoint(loc.coordinate), time: loc.timestamp,
                                            center: geometry.end, radius: arrivalRadius)
                }
                if finishIfSettled(state: state, route: route, typical: typicalDuration(of: route), now: Date()) {
                    return
                }
            }

            // Cancel false starts and runaway drives (also re-checked every 30 s by the guard loop).
            runGuard()
        }
        updateWarnings()
    }

    /// Feeds one accepted fix to the Kalman filter and appends it (raw, plus the smoothed estimate) to the track.
    /// Speed: the Doppler speed when CoreLocation marks it valid, else the filtered speed.
    private func appendTrackFix(_ loc: CLLocation, to state: inout ActiveDriveState) -> Bool {
        // First point of any mode: wait until the opening fix has settled. Later points use FixFilter only.
        if state.points.isEmpty,
           !StartPathGate.accepts(Self.fixSample(loc), sessionStart: state.startedAt, now: Date()) {
            return false
        }
        let doppler = FixSample.validSpeed(speed: loc.speed, speedAccuracy: loc.speedAccuracy)
        let estimate = kalman.update(point: GeoPoint(loc.coordinate),
                                     accuracy: loc.horizontalAccuracy,
                                     time: loc.timestamp,
                                     velocity: KalmanTrack.velocity(speed: doppler, course: loc.course,
                                                                    courseAccuracy: loc.courseAccuracy))
        let appended = state.appendFix(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                                       rawSpeed: doppler ?? estimate.speed, at: loc.timestamp,
                                       minSpacing: state.mode.breadcrumbSpacing,
                                       accuracy: loc.horizontalAccuracy,
                                       smoothedPoint: estimate.point)
        if appended, lapTimer != nil, let point = state.points.last {
            feedLapTimer(point, state: state)
        }
        return appended
    }

    // MARK: Track mode (docs/track-mode.md)

    /// Spoken lap times: off unless the user turned them on (Settings, or the track screen); `TrackPreferences`.
    private var speaksLaps: Bool {
        TrackPreferences.speaksLaps(stored: UserDefaults.standard.object(forKey: TrackPreferences.speakLapsKey))
    }

    /// A Walk/Run session that has a lap line (on the route or placed for a free walk).
    private func isWalkLapSession(_ state: ActiveDriveState? = nil) -> Bool {
        let session = state ?? active
        guard let session, session.mode.isOnFoot else { return false }
        return session.walkLapLayout != nil
    }

    /// Place or clear the Walk/Run lap line. On a live session this updates the timer; otherwise it is used at Start
    /// and copied onto a new route if one is saved.
    func setWalkLapLayout(_ layout: TrackLayout?) {
        let walkLayout = layout.map {
            TrackLayout(startFinish: $0.startFinish, sectors: [], isTrackCircuit: false)
        }
        if var state = active, state.mode.isOnFoot {
            state.walkLapLayout = walkLayout
            active = state
            pendingWalkLapLayout = walkLayout
            setUpLapTiming(route: fetchRoute(id: state.routeID))
            persistActiveDrive()
            return
        }
        pendingWalkLapLayout = walkLayout
    }

    /// Builds the lap timer for a track or Walk/Run lap session, loads the best lap on this route from earlier
    /// sessions, and replays the points already recorded (a resumed session). Clears everything for any other run.
    private func setUpLapTiming(route: SavedRoute? = nil) {
        lapTimer = nil
        trackStatus = nil
        trackBestProfile = nil
        trackBestLap = nil
        guard let state = active else { return }
        let layout: TrackLayout
        let policy: LineCrossingPolicy
        let priorMode: ActivityMode
        if state.mode.isTrack, let track = route?.trackLayout, track.isCircuit {
            layout = track
            policy = .exact
            priorMode = .track
        } else if state.mode.isOnFoot, let walk = state.walkLapLayout ?? route?.walkLapLayout, !walk.isCircuit {
            layout = walk
            policy = .walkLap
            priorMode = state.mode
        } else {
            return
        }
        if let route, let best = ModeFiltering.bestTrackLap(route.drives(for: priorMode)) {
            trackBestLap = best.lap.duration
            trackBestProfile = LapProfile.build(LapGeometry.slice(best.run.breadcrumbs,
                                                                  from: best.lap.start, to: best.lap.end))
        }
        var timer = LapTimer(layout: layout, crossingPolicy: policy)
        for point in state.points {
            for event in timer.feed(point) {
                if case .lapCompleted(let lap) = event { noteCompletedLap(lap, points: state.points, pauses: state.pauses) }
            }
        }
        lapTimer = timer
        updateTrackStatus(at: lastFixDate ?? Date())
    }

    /// Counted laps for a Walk/Run (no paused laps). Empty when the session has no lap line or no complete crossing.
    private func countedWalkLaps(state: ActiveDriveState, points: [BreadcrumbPoint], pauses: [DrivePause]) -> [Lap] {
        guard let layout = state.walkLapLayout else { return [] }
        return LapStats.excludingPauses(LapTimer.laps(points: points, layout: layout, crossingPolicy: .walkLap),
                                        pauses: pauses)
    }

    private func attachWalkLaps(to drive: Drive, state: ActiveDriveState, points: [BreadcrumbPoint], pauses: [DrivePause]) {
        let laps = countedWalkLaps(state: state, points: points, pauses: pauses)
        if !laps.isEmpty { drive.lapData = Lap.encode(laps) }
    }

    /// Saves a Walk/Run that used a lap line. Manual stop always counts; completed laps are stored on the drive.
    /// The route stays in Walk/Run history (never Track).
    private func saveWalkLapSession(state: ActiveDriveState, route: SavedRoute, arrival: Date, duration: TimeInterval,
                                    points: [BreadcrumbPoint], arrivalFix: CLLocation?, container: ModelContainer) {
        let mode = state.mode
        let priorStats = route.stats(for: mode)
        let pauses = sessionPauses(state, duration: duration, points: points)
        let smoothedPoints = state.smoothed.count == state.points.count
            ? trackWithLastFix(state, duration: duration, fix: arrivalFix, base: state.smoothed)
            : points
        let distance = Breadcrumbs.length(of: smoothedPoints, excluding: pauses)
        let eligible = GhostEligibility.isEligible(scenePauses: pauses, points: points, arrivalOffset: duration)
        let drive = Drive(departure: state.startedAt, arrival: arrival, breadcrumbs: points,
                          distanceMeters: distance, wasAutoStarted: state.autoStarted, route: route,
                          ghostEligible: eligible, savedAnyway: false, activityRaw: state.activityRaw)
        attachWalkLaps(to: drive, state: state, points: points, pauses: pauses)
        container.mainContext.insert(drive)
        guard commitFinishedSession(container, state: state, arrival: arrival) else { return }
        let wasBest = drive.countsTowardGhost(in: mode)
            && (priorStats == nil || duration < (priorStats?.best ?? .infinity))
        lastResult = DriveResult(routeName: route.name, duration: duration, wasBest: wasBest,
                                 previousBest: priorStats?.best, average: priorStats?.average,
                                 autoStarted: state.autoStarted, driveID: drive.id,
                                 bestLap: LapStats.best(drive.laps)?.duration, activity: mode)
    }

    private func feedLapTimer(_ point: BreadcrumbPoint, state: ActiveDriveState) {
        guard var timer = lapTimer else { return }
        let events = timer.feed(point)
        lapTimer = timer
        for event in events {
            guard case .lapCompleted(let lap) = event else { continue }
            let previousBest = trackBestLap
            noteCompletedLap(lap, points: state.points, pauses: state.pauses)
            if speaksLaps, state.mode.isTrack {
                speak(LapFormat.lapAnnouncement(lap, previousBest: previousBest))
            }
        }
    }

    /// A finished lap becomes the best one to chase if it is faster and the app was not away during it.
    private func noteCompletedLap(_ lap: Lap, points: [BreadcrumbPoint], pauses: [DrivePause]) {
        guard !LapStats.excludingPauses([lap], pauses: pauses).isEmpty,
              lap.duration < (trackBestLap ?? .infinity) else { return }
        trackBestLap = lap.duration
        trackBestProfile = LapProfile.build(LapGeometry.slice(points, from: lap.start, to: lap.end))
    }

    private func updateTrackStatus(at time: Date) {
        guard let state = active, let timer = lapTimer else {
            if trackStatus != nil { trackStatus = nil }
            return
        }
        let status = TrackLiveStatus.make(timer: timer, best: trackBestProfile, bestLap: trackBestLap,
                                          at: max(0, time.timeIntervalSince(state.startedAt)))
        if status != trackStatus { trackStatus = status }
    }

    /// Saves a track session with its counted laps (no out-lap, no in-lap, none across a pause). A session without a
    /// complete lap is not saved. Laps are stored on the drive, so editing the track later never rewrites history.
    private func saveTrackSession(state: ActiveDriveState, route: SavedRoute, arrival: Date, duration: TimeInterval,
                                  points: [BreadcrumbPoint], container: ModelContainer) {
        guard let layout = route.trackLayout else {
            statusMessage = "This route is no longer a track, so the session wasn't saved."
            return
        }
        let pauses = sessionPauses(state, duration: duration, points: points)
        let laps = LapStats.excludingPauses(LapTimer.laps(points: points, layout: layout), pauses: pauses)
        guard let sessionBest = LapStats.best(laps) else {
            statusMessage = "No complete lap, so this session wasn't saved."
            reportNotice = ReportNotice(kind: .refused, message: "No complete lap, so this session wasn't saved.")
            return
        }
        let prior = ModeFiltering.bestTrackLap(route.drives(for: .track))?.lap.duration
        let distance = Breadcrumbs.length(of: points, excluding: pauses)
        let drive = Drive(departure: state.startedAt, arrival: arrival, breadcrumbs: points,
                          distanceMeters: distance, wasAutoStarted: false, route: route,
                          ghostEligible: true, savedAnyway: false, activityRaw: ActivityMode.track.storedRaw)
        drive.lapData = Lap.encode(laps)
        container.mainContext.insert(drive)
        guard commitFinishedSession(container, state: state, arrival: arrival) else { return }
        lastResult = DriveResult(routeName: route.name, duration: duration,
                                 wasBest: prior == nil || sessionBest.duration < (prior ?? .infinity),
                                 previousBest: prior, average: nil, autoStarted: false,
                                 driveID: drive.id, bestLap: sessionBest.duration, activity: .track)
    }

    /// Seed the official track from a pre-trigger backfill (auto-start).
    private func applyBackfill(_ result: AutoStartBackfill.Result, to state: inout ActiveDriveState) {
        state.startedAt = result.startedAt
        let crumbs = AutoStartBackfill.breadcrumbs(from: result)
        guard let first = crumbs.first else { return }
        state.resetTrack(to: first)
        for fix in result.points.dropFirst() {
            _ = state.appendFix(latitude: fix.point.latitude, longitude: fix.point.longitude,
                                rawSpeed: fix.speed ?? -1, at: fix.timestamp,
                                minSpacing: 10,
                                accuracy: fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil)
        }
    }

    /// Trim the live track (raw and smoothed) to the last real stop.
    private func trimActiveTrack(to endIndex: Int) {
        guard var state = active else { return }
        state.points = ArrivalTail.trimmed(state.points, endIndex: endIndex)
        if state.smoothed.count >= state.points.count {
            state.smoothed = ArrivalTail.trimmed(state.smoothed, endIndex: min(endIndex, state.smoothed.count - 1))
        }
        active = state
    }

    /// Auto-stop: the first good (≤30 m) fix inside the destination's arrival area (min of the
    /// geofence and 100 m) ends the run, if saving it would pass the validity rules. The saved
    /// arrival is the interpolated moment the path crossed into that area (`ArrivalCrossingTracker`,
    /// then `ArrivalTail.crossingFinish`), not the deciding fix's time. There is no settle wait; the
    /// overdue cap in `runGuard` is the backstop. `finishDrive` ends the session once (it returns
    /// early when no session is active), so a later fix or the destination geofence cannot save
    /// a second run.
    ///
    /// The deciding fix is the newest one `FixFilter` accepted (`lastTrackFix`), not `lastLocation`:
    /// `lastLocation` keeps any fix up to 100 m and skips the teleport and staleness checks, so one
    /// multipath jump into the arrival area could otherwise end the run early and save it as complete
    /// (with no settle wait left to absorb it).
    @discardableResult
    private func finishIfSettled(state: ActiveDriveState, route: SavedRoute,
                                 typical: TimeInterval?, now: Date) -> Bool {
        guard active != nil, let fix = lastTrackFix, fix.timestamp > state.startedAt else { return false }
        let here = GeoPoint(fix.coordinate)
        let elapsed = max(0, fix.timestamp.timeIntervalSince(state.startedAt))
        guard policy.hasArrived(elapsed: elapsed, points: state.points, current: here,
                                route: route.geometry, typicalDuration: typical,
                                accuracy: fix.horizontalAccuracy) else {
            return false
        }
        // Arrival = the moment the path crossed into the arrival area (between the last fix outside and the first
        // fix inside), so a run is timed at the same line every time; this fix only confirms it.
        let crossing = arrivalCrossing.arrival(decidingPoint: here, decidingTime: fix.timestamp,
                                               notBefore: state.startedAt)
        let crossingOffset = max(0, crossing.time.timeIntervalSince(state.startedAt))
        guard case .finish(let arrivalOffset, let endIndex) = ArrivalTail.crossingFinish(
            points: state.points, crossingOffset: crossingOffset) else { return false }
        let arrivalFix = crossing.time == fix.timestamp
            ? fix
            : CLLocation(coordinate: CLLocationCoordinate2D(latitude: crossing.point.latitude,
                                                            longitude: crossing.point.longitude),
                         altitude: fix.altitude, horizontalAccuracy: fix.horizontalAccuracy,
                         verticalAccuracy: fix.verticalAccuracy, course: fix.course, speed: fix.speed,
                         timestamp: crossing.time)
        trimActiveTrack(to: endIndex)
        finishDrive(arrival: state.startedAt.addingTimeInterval(arrivalOffset), arrivalFix: arrivalFix)
        return true
    }

    private static func fixSample(_ loc: CLLocation) -> FixSample {
        FixSample(point: GeoPoint(loc.coordinate), timestamp: loc.timestamp,
                  horizontalAccuracy: loc.horizontalAccuracy,
                  speed: FixSample.validSpeed(speed: loc.speed, speedAccuracy: loc.speedAccuracy))
    }

    private func handleExit(regionID: String) {
        // Auto-start only while the app is open: nothing starts tracking from the background.
        // A region exit never starts a drive by itself (iOS can report one right after the app
        // opens at home, or from a weak indoor fix). It opens a window in which `observe` starts
        // the drive on two fresh, ≤30 m fixes beyond r+75 (garage: GPS was weak inside).
        guard regionID.hasPrefix(Self.startPrefix), active == nil, isForeground,
              let id = UUID(uuidString: String(regionID.dropFirst(Self.startPrefix.count))),
              fetchRoute(id: id) != nil else { return }
        startDetector.noteRegionExit(routeID: id, at: Date())
    }

    private func handleEnter(regionID: String) {
        // Start-region entry is not enabled (F7): this handler is only the destination
        // geofence, which may finish a settled run. It must not start a drive.
        guard regionID.hasPrefix(Self.endPrefix),
              let state = active,
              let id = UUID(uuidString: String(regionID.dropFirst(Self.endPrefix.count))),
              id == state.routeID,
              let route = fetchRoute(id: id) else { return }
        // Finish only if saving would pass the validity rules (an early pass-by of a long route does not finish it).
        let now = Date()
        let duration = now.timeIntervalSince(state.startedAt)
        let points = trackWithLastFix(state, duration: duration, fix: lastLocation)
        // A Walk/Run with a lap line runs until Stop; passing the route end does not finish it.
        if isWalkLapSession(state) { return }
        if policy.completion(duration: duration, points: points, route: route.geometry,
                             typicalDuration: typicalDuration(of: route)) == .complete {
            // Same rule as GPS arrival: a good fix inside the arrival area ends the run now.
            _ = finishIfSettled(state: state, route: route, typical: typicalDuration(of: route), now: now)
        }
    }

    private func handleAuthorizationChange() {
        authorization = manager.authorizationStatus
        if isAuthorized {
            rebuildGeofences(resetDetector: true)
            if isForeground || active != nil { startTracking() }
        } else {
            geofenceIssue = nil
            applyLocationLoss(LocationAccessPolicy.lossAction(authorized: false, errorCode: nil))
        }
    }

    private func handleLocationError(code: Int) {
        if let text = LocationAccessPolicy.message(forLocationErrorCode: code) { locationIssue = text }
        if code == LocationAccessPolicy.deniedErrorCode { authorization = manager.authorizationStatus }
        applyLocationLoss(LocationAccessPolicy.lossAction(authorized: isAuthorized, errorCode: code))
    }

    /// Permission is gone (revoked mid-session or a denied error): drop the background flags and stop updates at
    /// once. Main actor, like every other location-manager call here. The session itself is left open (nothing is
    /// thrown away); the running guard ends it on a tracking gap, and a re-grant resumes via `startTracking`.
    private func applyLocationLoss(_ action: LocationAccessPolicy.LossAction) {
        guard action == .stopUpdates else { return }
        applyLocationSettings(locationLost: true)
        if let locationSource {
            locationSource.stop()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    private func handleMonitoringFailure(code: Int, regionID: String?) {
        geofenceIssue = LocationAccessPolicy.message(forMonitoringFailureCode: code, regionID: regionID)
    }

    // MARK: CLLocationManagerDelegate (called on the main thread; hop onto the main actor)

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            self.handle(locations: locations)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in
            self.handleExit(regionID: id)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in
            self.handleEnter(regionID: id)
        }
    }

    /// Spoken warning finished: give the audio back to music or navigation.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.handleAuthorizationChange()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // "No fix yet" style errors are filtered out by the policy; real ones (for example denied) are shown.
        let code = (error as? CLError)?.code.rawValue ?? -1
        Task { @MainActor in
            self.handleLocationError(code: code)
        }
    }

    /// A start or end geofence could not be registered (for example the 20-region limit).
    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        let code = (error as? CLError)?.code.rawValue ?? -1
        let id = region?.identifier
        Task { @MainActor in
            self.handleMonitoringFailure(code: code, regionID: id)
        }
    }

    #if DEBUG
    /// Jump a UI-test / App Store demo session to a mid-run clock and path. The start-gate
    /// fix must already have been accepted. `elapsed` is session time at `now`; points are
    /// session-relative breadcrumbs whose last `t` matches that elapsed time.
    func applyDemoClock(elapsed: TimeInterval, points: [BreadcrumbPoint], now: Date = Date()) {
        guard var state = active, elapsed > 0, let last = points.last else { return }
        state.waitingForStart = false
        state.startedAt = now.addingTimeInterval(-elapsed)
        state.points = points
        state.smoothed = points
        let distance = Breadcrumbs.length(of: points)
        state.distanceMeters = distance
        state.smoothedDistanceMeters = distance
        state.lastFixAt = now
        state.tail = last
        active = state
        lastLocation = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: last.lat, longitude: last.lon),
            altitude: 0,
            horizontalAccuracy: last.acc ?? 5,
            verticalAccuracy: -1,
            timestamp: now)
        lastFixDate = now
        setUpLapTiming(route: fetchRoute(id: state.routeID))
        applyLiveGap(liveGap.update(elapsed: elapsed, distanceMeters: distance, position: last.geo, now: now))
        persistActiveDrive()
    }
    #endif
}
