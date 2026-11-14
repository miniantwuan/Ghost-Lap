import Foundation

/// One position fix from any receiver, in plain values (no CoreLocation), so sources and the fake used in tests
/// stay platform-free. `DriveCoordinator` turns these into `CLLocation`s and runs its normal fix pipeline.
struct LocationFix: Equatable {
    var latitude: Double
    var longitude: Double
    var timestamp: Date
    /// Meters; negative or nil = unknown.
    var horizontalAccuracy: Double?
    /// Meters per second; negative or nil = unknown.
    var speed: Double?
    /// Degrees clockwise from north; negative or nil = unknown.
    var course: Double?
    var altitude: Double?

    init(latitude: Double, longitude: Double, timestamp: Date, horizontalAccuracy: Double? = nil,
         speed: Double? = nil, course: Double? = nil, altitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
        self.speed = speed
        self.course = course
        self.altitude = altitude
    }
}

/// Where position fixes come from. Today the only implementation is the phone's own GPS (`PhoneLocationSource`,
/// a thin wrapper around the coordinator's `CLLocationManager`, about 1 Hz and 3–5 m). The seam exists so an
/// external receiver (a 10–25 Hz Bluetooth GNSS puck) can be added later without touching lap timing: it only has
/// to call `onFixes` on the main actor. See docs/track-mode.md.
@MainActor
protocol LocationSource: AnyObject {
    /// Shown in diagnostics, e.g. "iPhone GPS".
    var name: String { get }
    /// Nominal update rate in fixes per second (the phone is about 1).
    var nominalRateHz: Double { get }
    var isRunning: Bool { get }
    /// Called with each batch of new fixes, oldest first.
    var onFixes: (@MainActor ([LocationFix]) -> Void)? { get set }
    func start()
    func stop()
}

/// A scripted source for tests and previews: `emit` delivers fixes only while started.
@MainActor
final class ReplayLocationSource: LocationSource {
    let name: String
    let nominalRateHz: Double
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var onFixes: (@MainActor ([LocationFix]) -> Void)?

    init(name: String = "Replay", nominalRateHz: Double = 1) {
        self.name = name
        self.nominalRateHz = nominalRateHz
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        startCount += 1
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        stopCount += 1
    }

    /// Delivers `fixes` if running; returns whether they were delivered.
    @discardableResult
    func emit(_ fixes: [LocationFix]) -> Bool {
        guard isRunning, !fixes.isEmpty else { return false }
        onFixes?(fixes)
        return true
    }
}

/// Feeds a source's fixes into a `LapTimer`, the same way the coordinator does after its filters. Lets the seam be
/// tested end to end with a fake source.
@MainActor
final class TrackFixRecorder {
    private(set) var timer: LapTimer
    private(set) var points: [BreadcrumbPoint] = []
    private(set) var events: [LapTimer.Event] = []
    let sessionStart: Date

    init(layout: TrackLayout, sessionStart: Date, source: LocationSource) {
        timer = LapTimer(layout: layout)
        self.sessionStart = sessionStart
        source.onFixes = { [weak self] fixes in self?.ingest(fixes) }
    }

    func ingest(_ fixes: [LocationFix]) {
        for fix in fixes {
            let p = BreadcrumbPoint(lat: fix.latitude, lon: fix.longitude,
                                    t: fix.timestamp.timeIntervalSince(sessionStart),
                                    speed: (fix.speed ?? -1) >= 0 ? fix.speed : nil,
                                    acc: (fix.horizontalAccuracy ?? -1) >= 0 ? fix.horizontalAccuracy : nil)
            points.append(p)
            events += timer.feed(p)
        }
    }
}
