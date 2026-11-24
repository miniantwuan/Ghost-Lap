import Foundation

// Location permission and geofence rules, kept free of CoreLocation so they can be unit tested.
// Ghost Lap uses "When In Use" location only (never Always). Idle, it uses location only while the app is open; a
// session the user started keeps tracking in the background until it ends (`backgroundUpdates`).

enum LocationAuthState: Equatable {
    case notDetermined, restricted, denied, whenInUse, always
}

enum PermissionAction: Equatable {
    case requestWhenInUse
    case openSettings
    case nothing
}

enum LocationAccessPolicy {
    /// Shown on the Drive tab at all times.
    static let openAppNote = "Ghost Lap keeps timing a drive, walk, run or track session you started if you switch apps or lock the phone (the blue location pill shows it). It never tracks you when nothing is running."

    /// Background location updates (and the blue indicator) are on exactly while a user-started session runs, and off
    /// at every end (stop, discard, auto-end, false start, error). Authorization stays When In Use.
    static func backgroundUpdates(sessionActive: Bool) -> Bool {
        sessionActive
    }

    /// The flags `applyLocationSettings` sets: on only while a user-started session runs AND location is still
    /// authorized. A revoked permission or a denied error mid-session turns them off at once (pre-submit check).
    static func backgroundUpdates(sessionActive: Bool, authorized: Bool) -> Bool {
        backgroundUpdates(sessionActive: sessionActive) && authorized
    }

    /// What DriveCoordinator does when permission changes or the location manager reports an error.
    enum LossAction: Equatable {
        /// Nothing to undo (still authorized, or a harmless/temporary error such as no fix yet or no network).
        case keepRunning
        /// Permission is gone: background flags off (`applyLocationSettings`) and `stopUpdatingLocation`. A session
        /// in progress stays open (nothing is thrown away); the running guard ends it on a tracking gap, and a
        /// re-grant resumes tracking through `startTracking`.
        case stopUpdates
    }

    /// CLError.denied.
    static let deniedErrorCode = 1

    /// - Parameters:
    ///   - authorized: When In Use (or Always) is still granted per the latest status.
    ///   - errorCode: the CLError raw value of a delivered error, or nil for an authorization change.
    static func lossAction(authorized: Bool, errorCode: Int?) -> LossAction {
        if !authorized { return .stopUpdates }
        if errorCode == deniedErrorCode { return .stopUpdates }
        return .keepRunning
    }

    static func canTrack(_ state: LocationAuthState) -> Bool {
        state == .whenInUse || state == .always
    }

    /// Request When In Use once on first launch, when the system has not asked yet. Never Always.
    static func shouldRequestOnLaunch(_ state: LocationAuthState) -> Bool {
        state == .notDetermined
    }

    /// What RootView does about location right now (`launchStep`).
    enum LaunchStep: Equatable {
        case none
        /// Call `requestWhenInUseAuthorization` (the system prompt; iOS only shows it while the status is notDetermined).
        case requestWhenInUse
        /// Show the "Location is off" alert with an Open Settings button (denied or restricted).
        case showSettingsPrompt
    }

    /// The step to take at launch, when the app comes back to the foreground, when the first-launch tutorial is
    /// dismissed, and when the Drive tab opens. The same rule everywhere, so an UPDATED install behaves like a fresh
    /// one: there is no "asked" flag to be left over from an older build (the only gate is the live system status).
    /// - Never while the tutorial is up (the prompt waits until it is dismissed) or during a session the user started.
    /// - UI tests (`-uitest-demo`) never prompt: the workflow grants location with simctl.
    /// - The Settings alert shows at most once per launch (`settingsPromptShown`).
    static func launchStep(_ state: LocationAuthState, tutorialShowing: Bool, sessionActive: Bool,
                           isUITest: Bool, settingsPromptShown: Bool) -> LaunchStep {
        guard !tutorialShowing, !sessionActive, !isUITest else { return .none }
        switch state {
        case .notDetermined: return .requestWhenInUse
        case .denied, .restricted: return settingsPromptShown ? .none : .showSettingsPrompt
        case .whenInUse, .always: return .none
        }
    }

    static let settingsPromptTitle = "Location is off"

    /// What the "Allow location" button does.
    static func buttonAction(_ state: LocationAuthState) -> PermissionAction {
        switch state {
        case .notDetermined: return .requestWhenInUse
        case .denied, .restricted: return .openSettings
        case .whenInUse, .always: return .nothing
        }
    }

    static func buttonTitle(_ state: LocationAuthState) -> String {
        buttonAction(state) == .openSettings ? "Open Settings" : "Allow location"
    }

    static func permissionMessage(_ state: LocationAuthState) -> String {
        switch state {
        case .denied:
            return "Location is turned off for Ghost Lap. Open Settings, tap Location, and choose While Using the App."
        case .restricted:
            return "Location is restricted on this phone (for example by Screen Time), so Ghost Lap cannot time a drive, walk, run or track session."
        default:
            return "Ghost Lap needs location access to time your drives, walks, runs and track sessions. Choose While Using the App."
        }
    }

    static let monitoringUnavailableMessage = "Auto start and stop is not available on this device. Use the Start button."

    /// Text for a location manager error code (CLError raw value), or nil if it is a harmless, temporary error.
    static func message(forLocationErrorCode code: Int) -> String? {
        switch code {
        case 0, 6, 7:   // locationUnknown, region monitoring delayed: they sort themselves out
            return nil
        case 2:         // network: common in Airplane mode, clears by itself, GPS still works
            return "No network right now (Airplane mode?). GPS timing still works; this clears on its own."
        case 1:         // denied
            return "Location access is off for Ghost Lap. Open Settings to turn it on."
        default:
            return "Location problem. Timing may be missing GPS points."
        }
    }

    /// Text for a failed region (geofence) registration.
    static func message(forMonitoringFailureCode code: Int, regionID: String?) -> String {
        switch code {
        case 4:
            return "iOS refused auto start and stop for your routes. Check Location in Settings, then use the Start button."
        case 5:
            return "iOS could not watch one of your start or end points. It allows only \(GeofenceBudget.regionLimit) watched places in total (2 per route). Turn off auto-detect on a route you do not use, or use the Start button."
        default:
            return "Auto start and stop hit a problem. Use the Start button if a session does not start by itself."
        }
    }
}

/// iOS lets an app watch at most 20 geofences. Each route with auto-detect uses 2 (start and end).
enum GeofenceBudget {
    static let regionLimit = 20
    static let regionsPerRoute = 2

    struct Plan: Equatable {
        /// Routes that get geofences (the oldest first).
        let monitored: Int
        /// Routes left out because the limit is reached.
        let skipped: Int
    }

    static func plan(autoDetectRoutes: Int, limit: Int = regionLimit) -> Plan {
        let capacity = max(0, limit / regionsPerRoute)
        let monitored = min(max(0, autoDetectRoutes), capacity)
        return Plan(monitored: monitored, skipped: max(0, autoDetectRoutes) - monitored)
    }

    /// Visible warning, or nil when every route fits.
    static func message(for plan: Plan) -> String? {
        guard plan.skipped > 0 else { return nil }
        let noun = plan.skipped == 1 ? "route is" : "routes are"
        return "iOS allows only \(regionLimit) watched places, so auto start and stop works for \(plan.monitored) routes. \(plan.skipped) newer \(noun) left out. Turn off auto-detect on a route you do not use."
    }
}
