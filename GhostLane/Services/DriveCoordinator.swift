import Foundation
import CoreLocation
import SwiftData
import Observation
import UserNotifications
import UIKit

/// Persisted snapshot of a drive in progress, so a relaunch (e.g. by a geofence event) can resume it.
struct ActiveDriveState: Codable {
    var routeID: UUID
    var routeName: String
    var startedAt: Date
    var autoStarted: Bool
    var points: [BreadcrumbPoint]
    var distanceMeters: Double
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
}

/// Owns location updates, geofences, the drive in progress and police-pattern warnings.
///
/// Created once at launch (see `GhostLaneApp`) so that geofence events that relaunch the app
/// in the background are handled even before any view exists.
@MainActor
@Observable
final class DriveCoordinator: NSObject, CLLocationManagerDelegate {
    static let shared = DriveCoordinator()

    // MARK: Observable state

    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var lastLocation: CLLocation?
    private(set) var active: ActiveDriveState?
    /// Seconds behind (+) or ahead (-) of the best past run on this route.
    private(set) var ghostDelta: TimeInterval?
    private(set) var ghostTotalDuration: TimeInterval?
    private(set) var warnings: [PatternWarning] = []
    private(set) var lastResult: DriveResult?
    private(set) var lastReportAt: Date?
    var statusMessage: String?

    // MARK: Internals

    private let manager = CLLocationManager()
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var ghost: GhostComparer?
    @ObservationIgnored private var cachedPatterns: [SightingPattern] = []
    @ObservationIgnored private var lastWarned: [String: Date] = [:]
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var pointsSincePersist = 0
    @ObservationIgnored private var analyzer = SightingAnalyzer()

    private static let startPrefix = "gl-start-"
    private static let endPrefix = "gl-end-"
    private static let stateKey = "ghostlane.activeDrive"
    private static let minimumSavedDuration: TimeInterval = 60
    private static let staleDriveAge: TimeInterval = 12 * 3600

    var isAuthorized: Bool {
        authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    var hasAlwaysAuthorization: Bool { authorization == .authorizedAlways }

    // MARK: Setup

    override init() {
        super.init()
        manager.delegate = self
        authorization = manager.authorizationStatus
    }

    /// Call once, as early as possible after the model container exists.
    func configure(container: ModelContainer) {
        self.container = container
        restoreActiveDrive()
        syncGeofences()
        refreshPatterns()
        if active != nil {
            startTracking()
        }
    }

    func requestPermissions() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            // Geofences that wake the app in the background need "Always".
            manager.requestAlwaysAuthorization()
        default:
            break
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// The scene became active / inactive.
    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        if foreground {
            authorization = manager.authorizationStatus
            if isAuthorized { startTracking() }
            refreshPatterns()
            syncGeofences()
        } else if active == nil {
            stopTrackingIfIdle()
        }
    }

    // MARK: Tracking

    private func startTracking() {
        guard isAuthorized else { return }
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .automotiveNavigation
        manager.distanceFilter = 10
        manager.pausesLocationUpdatesAutomatically = false
        // Requires the "location" entry in UIBackgroundModes (set in Info.plist).
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    private func stopTrackingIfIdle() {
        guard active == nil, !isForeground else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    // MARK: Geofences

    /// Rebuild the start/end geofences for every route with auto-detect on.
    /// Call after saving, editing or deleting routes.
    func syncGeofences() {
        for region in manager.monitoredRegions {
            if region.identifier.hasPrefix(Self.startPrefix) || region.identifier.hasPrefix(Self.endPrefix) {
                manager.stopMonitoring(for: region)
            }
        }
        guard let container, isAuthorized,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }

        let routes = (try? container.mainContext.fetch(FetchDescriptor<SavedRoute>())) ?? []
        for route in routes where route.autoDetect {
            let radius = min(max(route.geofenceRadius, 100), manager.maximumRegionMonitoringDistance)

            let start = CLCircularRegion(center: route.start.coordinate, radius: radius,
                                         identifier: Self.startPrefix + route.id.uuidString)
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

    func fetchRoute(id: UUID) -> SavedRoute? {
        guard let container else { return nil }
        let descriptor = FetchDescriptor<SavedRoute>(predicate: #Predicate<SavedRoute> { $0.id == id })
        return (try? container.mainContext.fetch(descriptor))?.first
    }

    func startDrive(route: SavedRoute, auto: Bool, at date: Date = Date()) {
        guard active == nil else { return }
        var state = ActiveDriveState(routeID: route.id, routeName: route.name, startedAt: date,
                                     autoStarted: auto, points: [], distanceMeters: 0)
        if let loc = lastLocation, abs(loc.timestamp.timeIntervalSince(date)) < 30 {
            state.points.append(BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                                t: 0, speed: max(0, loc.speed)))
        }
        active = state
        lastResult = nil
        ghostDelta = nil
        lastWarned = [:]
        prepareGhost(for: route)
        refreshPatterns()
        persistActiveDrive()
        startTracking()
        UIApplication.shared.isIdleTimerDisabled = true
        if auto {
            notify(title: "Ghost Lane started", body: "Timing \(route.name). Left the start area.")
        }
    }

    /// Stop timing. Saves the drive unless it was too short.
    func finishDrive(arrival: Date = Date(), reason: String? = nil) {
        guard let state = active else { return }
        defer {
            active = nil
            ghost = nil
            ghostDelta = nil
            ghostTotalDuration = nil
            UserDefaults.standard.removeObject(forKey: Self.stateKey)
            UIApplication.shared.isIdleTimerDisabled = false
            stopTrackingIfIdle()
        }

        let duration = arrival.timeIntervalSince(state.startedAt)
        guard duration >= Self.minimumSavedDuration else {
            statusMessage = "Drive discarded (shorter than a minute)."
            return
        }
        guard let container, let route = fetchRoute(id: state.routeID) else {
            statusMessage = "Route no longer exists; drive discarded."
            return
        }

        var points = state.points
        if let loc = lastLocation, loc.timestamp > state.startedAt {
            let t = max(points.last?.t ?? 0, min(duration, loc.timestamp.timeIntervalSince(state.startedAt)))
            points.append(BreadcrumbPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                          t: t, speed: max(0, loc.speed)))
        }
        let distance = Breadcrumbs.length(of: points)

        let priorStats = route.stats
        let drive = Drive(departure: state.startedAt, arrival: arrival, breadcrumbs: points,
                          distanceMeters: distance, wasAutoStarted: state.autoStarted, route: route)
        container.mainContext.insert(drive)
        try? container.mainContext.save()

        let wasBest = priorStats == nil || duration < (priorStats?.best ?? .infinity)
        lastResult = DriveResult(routeName: route.name, duration: duration, wasBest: wasBest,
                                 previousBest: priorStats?.best, average: priorStats?.average,
                                 autoStarted: state.autoStarted)
        let body = wasBest ? "New best: \(TimeUtils.durationString(duration))!" : "Took \(TimeUtils.durationString(duration))."
        notify(title: "Drive saved", body: "\(route.name). \(body)")
        if let reason { statusMessage = reason }
    }

    func cancelDrive() {
        guard active != nil else { return }
        active = nil
        ghost = nil
        ghostDelta = nil
        ghostTotalDuration = nil
        UserDefaults.standard.removeObject(forKey: Self.stateKey)
        UIApplication.shared.isIdleTimerDisabled = false
        stopTrackingIfIdle()
    }

    func dismissResult() { lastResult = nil }

    private func prepareGhost(for route: SavedRoute) {
        ghost = nil
        ghostTotalDuration = nil
        guard let best = route.drives.min(by: { $0.duration < $1.duration }) else { return }
        let points = best.breadcrumbs
        guard points.count > 2 else { return }
        ghost = GhostComparer(points: points)
        ghostTotalDuration = best.duration
    }

    // MARK: Persistence of the drive in progress

    private func persistActiveDrive() {
        guard let state = active, let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.stateKey)
        pointsSincePersist = 0
    }

    private func restoreActiveDrive() {
        guard active == nil,
              let data = UserDefaults.standard.data(forKey: Self.stateKey),
              let state = try? JSONDecoder().decode(ActiveDriveState.self, from: data) else { return }
        if Date().timeIntervalSince(state.startedAt) > Self.staleDriveAge || fetchRoute(id: state.routeID) == nil {
            UserDefaults.standard.removeObject(forKey: Self.stateKey)
            return
        }
        active = state
        if let route = fetchRoute(id: state.routeID) { prepareGhost(for: route) }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    // MARK: Police reports

    /// Log a sighting at the current location. Returns false if there is no location yet.
    @discardableResult
    func reportPolice() -> Bool {
        guard let container, let loc = lastLocation ?? manager.location else {
            statusMessage = "No GPS fix yet."
            return false
        }
        let sighting = PoliceSighting(location: GeoPoint(loc.coordinate), timestamp: Date())
        container.mainContext.insert(sighting)
        try? container.mainContext.save()
        lastReportAt = sighting.timestamp
        refreshPatterns()
        return true
    }

    func refreshPatterns() {
        guard let container else { return }
        let sightings = (try? container.mainContext.fetch(FetchDescriptor<PoliceSighting>())) ?? []
        cachedPatterns = analyzer.patterns(for: sightings.map { $0.record }, now: Date())
        updateWarnings()
    }

    private func updateWarnings() {
        guard isForeground || active != nil, let loc = lastLocation else {
            if !warnings.isEmpty { warnings = [] }
            return
        }
        let now = Date()
        let matches = analyzer.warnings(for: cachedPatterns, near: GeoPoint(loc.coordinate), at: now)
        warnings = matches
        for m in matches where m.distanceMeters < 2000 {
            let key = m.pattern.id
            if let last = lastWarned[key], now.timeIntervalSince(last) < 20 * 60 { continue }
            lastWarned[key] = now
            let text = analyzer.summary(for: m.pattern)
            notify(title: "Police reported ahead? (\(Int(m.distanceMeters / 100) * 100) m)", body: text)
        }
    }

    // MARK: Location handling

    private func handle(locations: [CLLocation]) {
        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 100 }
        guard let latest = good.last else { return }
        lastLocation = latest

        if var state = active {
            for loc in good {
                let t = max(0, loc.timestamp.timeIntervalSince(state.startedAt))
                let geo = GeoPoint(loc.coordinate)
                if let last = state.points.last {
                    let moved = last.geo.distance(to: geo)
                    guard moved >= 20 else { continue }
                    state.distanceMeters += moved
                }
                state.points.append(BreadcrumbPoint(lat: geo.latitude, lon: geo.longitude, t: t, speed: max(0, loc.speed)))
                pointsSincePersist += 1
            }
            active = state

            let here = GeoPoint(latest.coordinate)
            let elapsed = max(0, latest.timestamp.timeIntervalSince(state.startedAt))
            ghostDelta = ghost?.delta(elapsed: elapsed, position: here)

            if pointsSincePersist >= 15 { persistActiveDrive() }

            // GPS-based arrival check (the geofence event is a slower fallback).
            if let route = fetchRoute(id: state.routeID), elapsed > 180 {
                let radius = max(route.geofenceRadius, 100)
                if route.end.distance(to: here) <= radius {
                    finishDrive(arrival: latest.timestamp)
                    return
                }
            }
        }
        updateWarnings()
    }

    private func handleExit(regionID: String) {
        guard regionID.hasPrefix(Self.startPrefix), active == nil,
              let id = UUID(uuidString: String(regionID.dropFirst(Self.startPrefix.count))),
              let route = fetchRoute(id: id) else { return }
        startDrive(route: route, auto: true)
    }

    private func handleEnter(regionID: String) {
        guard regionID.hasPrefix(Self.endPrefix),
              let state = active,
              let id = UUID(uuidString: String(regionID.dropFirst(Self.endPrefix.count))),
              id == state.routeID,
              Date().timeIntervalSince(state.startedAt) > 180 else { return }
        finishDrive(arrival: Date())
    }

    private func handleAuthorizationChange() {
        authorization = manager.authorizationStatus
        if isAuthorized {
            syncGeofences()
            if isForeground || active != nil { startTracking() }
        }
    }

    // MARK: Notifications

    private func notify(title: String, body: String) {
        // Skip while the app is visible; the UI already shows it.
        if UIApplication.shared.applicationState == .active { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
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

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.handleAuthorizationChange()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient location errors (e.g. no fix in a tunnel) are expected; keep going.
    }
}
