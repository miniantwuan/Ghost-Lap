import Foundation

/// North-up or heading-up for the live session map (`@AppStorage(MapOrientation.storageKey)`, default north-up).
/// Pure Foundation so the toggle, its labels and the camera choice are unit tested.
enum MapOrientation: Equatable, CaseIterable {
    case northUp
    case headingUp

    /// `@AppStorage` key; stores `true` for heading-up. Missing (first launch) = north-up.
    static let storageKey = "ghostlane.mapHeadingUp"

    init(headingUp: Bool) { self = headingUp ? .headingUp : .northUp }

    var isHeadingUp: Bool { self == .headingUp }

    var toggled: MapOrientation { self == .northUp ? .headingUp : .northUp }

    /// Standard SF Symbols: an outlined north arrow for north-up, a filled one when the map turns with you.
    var systemImage: String { self == .northUp ? "location.north.line" : "location.north.line.fill" }

    /// Names the current mode and what a tap does (VoiceOver reads the whole label).
    var accessibilityLabel: String {
        switch self {
        case .northUp: return "Map north up. Switch to heading up"
        case .headingUp: return "Map heading up. Switch to north up"
        }
    }

    var accessibilityHint: String {
        switch self {
        case .northUp: return "Turns the map so the direction you are going points up"
        case .headingUp: return "Keeps north at the top of the map"
        }
    }
}

/// What the live map camera should do. The view maps it to `MapCameraPosition`.
enum LiveMapCamera: Equatable {
    /// `.userLocation(followsHeading:fallback:)`: north up, or turning with the compass heading.
    case followUser(followsHeading: Bool)
    /// No compass heading: a camera centered on the newest fix and rotated to the GPS course (degrees from north).
    case course(center: GeoPoint, heading: Double, distance: Double)

    /// Below this speed (m/s) the GPS course is noise (a car at a light), so the map keeps its last orientation.
    static let minCourseSpeed: Double = 2
    /// Camera distance (m) for the course camera: a drive sees farther ahead than a walk.
    static func distance(onFoot: Bool) -> Double { onFoot ? 500 : 1_500 }

    /// - Parameters:
    ///   - headingAvailable: `CLLocationManager.headingAvailable()` (a compass is present).
    ///   - course/courseAccuracy/speed: from the newest fix (negative = invalid, CoreLocation style).
    ///   - previousHeading: the course camera's last heading, kept while stopped so the map doesn't spin.
    static func choose(_ orientation: MapOrientation, headingAvailable: Bool,
                       location: GeoPoint?, course: Double?, courseAccuracy: Double?, speed: Double?,
                       previousHeading: Double? = nil, onFoot: Bool = false) -> LiveMapCamera {
        guard orientation.isHeadingUp else { return .followUser(followsHeading: false) }
        if headingAvailable { return .followUser(followsHeading: true) }
        guard let location else { return .followUser(followsHeading: false) }
        let valid = validCourse(course: course, courseAccuracy: courseAccuracy, speed: speed)
        guard let heading = valid ?? previousHeading else { return .followUser(followsHeading: false) }
        return .course(center: location, heading: heading, distance: distance(onFoot: onFoot))
    }

    /// A GPS course worth turning the map for: valid (>= 0), with a known accuracy under 45°, while moving.
    static func validCourse(course: Double?, courseAccuracy: Double?, speed: Double?) -> Double? {
        guard let course, course >= 0, course < 360, let speed, speed >= minCourseSpeed else { return nil }
        if let courseAccuracy, courseAccuracy < 0 || courseAccuracy > 45 { return nil }
        return course
    }
}
