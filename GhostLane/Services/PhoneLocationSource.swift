import CoreLocation
import Foundation

/// The phone's own GPS as a `LocationSource`: a thin wrapper around the coordinator's existing `CLLocationManager`
/// (about 1 Hz, 3–5 m outdoors). Start and stop are the manager's `startUpdatingLocation` / `stopUpdatingLocation`.
///
/// The phone's fixes keep their existing path: the manager's delegate is `DriveCoordinator` (its `nonisolated`
/// callback hops to the main actor), because a `CLLocation` carries speed and course accuracy that the filters use.
/// `onFixes` is therefore not called for the phone. An external receiver added later implements `LocationSource`,
/// calls `onFixes` itself, and the coordinator feeds those fixes through `ingest(_:)` into the same pipeline.
@MainActor
final class PhoneLocationSource: LocationSource {
    let name = "iPhone GPS"
    let nominalRateHz: Double = 1
    private(set) var isRunning = false
    var onFixes: (@MainActor ([LocationFix]) -> Void)?

    private let manager: CLLocationManager

    init(manager: CLLocationManager) {
        self.manager = manager
    }

    /// Idle: foreground only. During a session the coordinator turns `allowsBackgroundLocationUpdates` on, so updates
    /// continue in the background until the session ends.
    func start() {
        manager.startUpdatingLocation()
        isRunning = true
    }

    func stop() {
        manager.stopUpdatingLocation()
        isRunning = false
    }
}

extension LocationFix {
    /// A `CLLocation` for the coordinator's pipeline. Unknown values become CoreLocation's "invalid" (-1); a known
    /// speed or course is given a nominal 1 m/s / 10° accuracy so the filters treat it as valid.
    var clLocation: CLLocation {
        let speedValue = speed.flatMap { $0 >= 0 ? $0 : nil }
        let courseValue = course.flatMap { $0 >= 0 ? $0 : nil }
        return CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                          altitude: altitude ?? 0,
                          horizontalAccuracy: horizontalAccuracy.flatMap { $0 >= 0 ? $0 : nil } ?? -1,
                          verticalAccuracy: altitude == nil ? -1 : 10,
                          course: courseValue ?? -1,
                          courseAccuracy: courseValue == nil ? -1 : 10,
                          speed: speedValue ?? -1,
                          speedAccuracy: speedValue == nil ? -1 : 1,
                          timestamp: timestamp)
    }
}
