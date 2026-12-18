import Foundation

/// North-up or heading-up (Follow) for the live session map (Drive map only). The default is the Settings picker
/// (`@AppStorage(MapOrientation.storageKey)`, a bool, default north-up). The map button is a plain two-way toggle
/// between North up and Follow for the current session; it does not change the Settings default.
///
/// - `northUp`: the map follows the user with north at the top (`userLocation(followsHeading: false)`).
/// - `headingUp` (Follow): the map turns with the direction of travel (the GPS course), like a car navigation
///   app, and holds its last direction while stopped. The phone's compass is not used: a phone in a car mount
///   reads the car's metal and the mount, not the road, so compass Follow pointed the map the wrong way.
///
/// Toggling only changes rotation: the current zoom is kept and the map stays centered on the user.
/// The choice only changes when the user taps the button (`toggled`) or changes Settings. Camera moves (a
/// recenter, a new fix, the tab coming back, a stray pan) never write it: `LiveMapCamera.recenter` hands back the same orientation.
/// Pure Foundation so the toggle, its labels and the camera choice are unit tested.
enum MapOrientation: Equatable, CaseIterable {
    case northUp
    case headingUp

    /// `@AppStorage` key; stores `true` for heading-up. Missing (first launch) = north-up.
    static let storageKey = "ghostlane.mapHeadingUp"

    init(headingUp: Bool) { self = headingUp ? .headingUp : .northUp }

    var isHeadingUp: Bool { self == .headingUp }

    var toggled: MapOrientation { self == .northUp ? .headingUp : .northUp }

    /// Standard SF Symbols (both exist since SF Symbols 2, iOS 14): a plain north arrow for north-up and a
    /// filled north arrow with a line when the map turns with you.
    var systemImage: String { self == .northUp ? "location.north" : "location.north.line.fill" }

    /// Visible letter above the direction arrow on the live-map orientation button (hidden from VoiceOver).
    var badge: String { isHeadingUp ? "F" : "N" }

    /// Short mode name, matching the badge, VoiceOver value, and Settings picker: "Follow" or "North up".
    var modeName: String { isHeadingUp ? "Follow" : "North up" }

    /// Control name for VoiceOver. The mode itself is the value, so one read is
    /// "Map orientation, Follow, button" rather than mixing "heading up" and "Follow".
    static let accessibilityLabel = "Map orientation"

    var accessibilityLabel: String { Self.accessibilityLabel }

    /// VoiceOver / UI-test value of the current mode (not the action a tap will take).
    var accessibilityValue: String { modeName }

    var accessibilityHint: String {
        switch self {
        case .northUp: return "Switches to Follow, so the map turns with you"
        case .headingUp: return "Switches to North up"
        }
    }

    /// Posted once (VoiceOver only) when a user pan stops the map following. The button itself never shows
    /// a third state: it is only North up or Follow, and a tap always switches between them and recenters.
    static let followPausedAnnouncement = "Map stopped following you"

    /// The mode the live map is in. `settingsDefault` is the Settings picker (`storageKey`); `sessionChoice` is
    /// what the button picked during this session, if anything. Each session starts from the Settings default.
    static func live(settingsDefault headingUp: Bool, sessionChoice: MapOrientation?) -> MapOrientation {
        sessionChoice ?? MapOrientation(headingUp: headingUp)
    }
}

/// What the live map camera should do. The view maps it to `MapCameraPosition`.
enum LiveMapCamera: Equatable {
    /// `.userLocation(followsHeading:fallback:)`: north-up follows the user without turning. `choose` never
    /// asks for `followsHeading: true` (compass follow); Follow uses `.course`. The fallback camera carries the
    /// current zoom so a toggle only changes rotation.
    case followUser(followsHeading: Bool)
    /// North-up, used only as a fallback camera (heading 0, current zoom) when assigning the follow position.
    /// Not re-applied on every fix: that reset was choppy.
    case north(center: GeoPoint, distance: Double)
    /// Follow: a camera centered on the newest fix and rotated to the GPS course (degrees from north).
    case course(center: GeoPoint, heading: Double, distance: Double)

    /// Below this speed (m/s) the GPS course is noise (a car at a light), so the map keeps its last orientation.
    static let minCourseSpeed: Double = 2
    /// Default camera distance (m) when the current zoom is not known: a drive sees farther ahead than a walk.
    static func distance(onFoot: Bool) -> Double { onFoot ? 500 : 1_500 }

    /// Distance to keep when the orientation changes: the current camera distance if known, else the mode default.
    static func preservedDistance(current: Double?, onFoot: Bool) -> Double {
        if let current, current.isFinite, current > 0 { return current }
        return distance(onFoot: onFoot)
    }

    /// Ignore sub-threshold jitter from a following `userLocation` camera. Writing `@State` on every
    /// `onMapCameraChange(.continuous)` tick re-renders the live map and can keep a sheet or
    /// full-screen cover from dismissing (aa50628, test14 / test15).
    static let distanceRecordMeters: Double = 5
    static let distanceRecordFraction: Double = 0.02

    /// True when `new` should replace a recorded camera distance: the first reading, or a change of
    /// at least 5 m and 2% (a pinch or a real zoom), never a one-meter follow wobble.
    static func shouldRecordDistance(previous: Double?, new: Double) -> Bool {
        guard new.isFinite, new > 0 else { return false }
        guard let previous, previous.isFinite, previous > 0 else { return true }
        let slack = max(distanceRecordMeters, abs(previous) * distanceRecordFraction)
        return abs(new - previous) >= slack
    }

    /// Ignore sub-threshold center jitter from a following `userLocation` camera. Writing `@State`
    /// on every `onMapCameraChange` tick re-renders the presenting tree and can keep Settings
    /// from dismissing (21cb384, test15 on Markers). The first valid reading is recorded; later
    /// updates only if the center moved at least `distanceRecordMeters`.
    static func shouldRecordCenter(previous: GeoPoint?, new: GeoPoint) -> Bool {
        guard new.latitude.isFinite, new.longitude.isFinite else { return false }
        guard let previous, previous.latitude.isFinite, previous.longitude.isFinite else { return true }
        return previous.distance(to: new) >= distanceRecordMeters
    }

    /// - Parameters:
    ///   - course/courseAccuracy/speed: from the newest fix (negative = invalid, CoreLocation style).
    ///   - previousHeading: the course camera's last heading, kept while stopped so the map doesn't spin.
    ///   - currentDistance: the live map's current camera distance, kept across a north/heading toggle.
    static func choose(_ orientation: MapOrientation,
                       location: GeoPoint?, course: Double?, courseAccuracy: Double?, speed: Double?,
                       previousHeading: Double? = nil, onFoot: Bool = false,
                       currentDistance: Double? = nil) -> LiveMapCamera {
        let distance = preservedDistance(current: currentDistance, onFoot: onFoot)
        guard orientation.isHeadingUp else {
            // Follow the user with north up. Do not hand the view a fresh .north camera on every
            // fix: resetting the camera at 1 Hz was choppy and also jumped the zoom.
            return .followUser(followsHeading: false)
        }
        // Follow turns with the direction of travel, never the compass (see MapOrientation).
        guard let location else { return .followUser(followsHeading: false) }
        let valid = validCourse(course: course, courseAccuracy: courseAccuracy, speed: speed)
        guard let heading = valid ?? previousHeading else { return .followUser(followsHeading: false) }
        return .course(center: location, heading: heading, distance: distance)
    }

    /// A GPS course worth turning the map for: valid (>= 0), with a known accuracy under 45°, while moving.
    static func validCourse(course: Double?, courseAccuracy: Double?, speed: Double?) -> Double? {
        guard let course, course >= 0, course < 360, let speed, speed >= minCourseSpeed else { return nil }
        if let courseAccuracy, courseAccuracy < 0 || courseAccuracy > 45 { return nil }
        return course
    }

    /// Whether the camera is set again on every fix. North-up uses `userLocation` follow, so it must not be
    /// re-applied (that reset was choppy and jumped the zoom). Follow drives the course camera by hand once
    /// there is a direction to turn to (`hasCourse`: a heading kept from earlier, or a usable course on this
    /// fix). Before the car first moves, Follow is a plain `userLocation` follow and is left alone too.
    static func reappliesOnFix(_ orientation: MapOrientation, hasCourse: Bool) -> Bool {
        orientation.isHeadingUp && hasCourse
    }

    /// Largest turn (degrees) between two Follow cameras that is animated. Every turn up to this size glides,
    /// including a 90 degree corner taken between two fixes and the catch-up after a stop, so the map never
    /// snaps round in the middle of a turn. Only a full reversal (the first heading, or a course that flips
    /// round) is applied at once, because either way round is as long and the map could swing the wrong way.
    /// Dec 15 2026: this was 45, so any corner that turned more than 45 degrees between two fixes snapped the
    /// map once a second all the way through the turn.
    static let maxAnimatedTurnDegrees: Double = 150

    /// Fastest the Follow camera turns (degrees per second). A bigger catch-up glides for longer instead of
    /// whipping round in one fix's time.
    static let maxCameraTurnDegreesPerSecond: Double = 120

    /// Each glide runs a little longer than the time between fixes, so the next fix always arrives while the
    /// map is still moving and takes over from there, instead of the map stopping and then starting again.
    static let glideOverlap: Double = 1.15

    /// Longest one Follow glide may last, so a late fix never leaves the map crawling.
    static let maxGlideSeconds: Double = 2

    /// Fastest believable turn of the car (degrees per second) used to bend the lead around a corner.
    static let maxLeadTurnDegreesPerSecond: Double = 45

    /// How long each Follow glide lasts: the time since the previous fix (iOS sends about one a second), so one
    /// glide ends as the next fix arrives and the map never stops between fixes. Clamped so a late or doubled
    /// fix cannot make the camera crawl or snap.
    static func glideSeconds(sincePreviousFix seconds: Double?) -> Double {
        guard let seconds, seconds.isFinite, seconds > 0 else { return 1.0 }
        return min(max(seconds, 0.5), 1.5)
    }

    /// The animation length for one Follow camera: a little past the next fix (`glideOverlap`), and longer
    /// for a big catch-up turn so the map never turns faster than `maxCameraTurnDegreesPerSecond`.
    static func glideDuration(glideSeconds seconds: Double, turnDegrees: Double) -> Double {
        let base = (seconds.isFinite && seconds > 0 ? seconds : 1.0) * glideOverlap
        let turn = turnDegrees.isFinite ? abs(turnDegrees) / maxCameraTurnDegreesPerSecond : 0
        return min(max(base, turn), maxGlideSeconds)
    }

    /// Signed shortest turn (degrees, -180...180) from one heading to another; nil if either is unknown.
    static func turnDegrees(from previous: Double?, to new: Double) -> Double? {
        guard let previous, previous.isFinite, new.isFinite else { return nil }
        var delta = (new - previous).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    /// How fast the car is turning (degrees per second, + clockwise), from the last two course headings,
    /// clamped to a believable rate. Zero when unknown.
    static func turnRate(previousHeading: Double?, newHeading: Double, seconds: Double) -> Double {
        guard let delta = turnDegrees(from: previousHeading, to: newHeading),
              seconds.isFinite, seconds > 0 else { return 0 }
        let rate = delta / seconds
        return min(max(rate, -maxLeadTurnDegreesPerSecond), maxLeadTurnDegreesPerSecond)
    }

    /// Fastest speed (m/s) used to lead the Follow camera, so a bad speed reading cannot throw the map ahead.
    static let maxLeadSpeed: Double = 70

    /// Where the car will be when the glide ends: `seconds` further along the direction of travel at the current
    /// speed. Gliding to the fix itself left the map a full second behind the car (the blue dot ran ahead of the
    /// center and the camera paused at each fix); North up has no lag because MapKit follows the dot itself.
    /// In a turn (`turnRate`, degrees per second) the lead bends round the corner with the car (the chord of the
    /// arc) instead of running straight off the outside of the bend and being pulled back at the next fix.
    static func leadCenter(_ location: GeoPoint, heading: Double, speed: Double?, seconds: Double,
                           turnRate: Double = 0) -> GeoPoint {
        guard let speed, speed.isFinite, speed >= minCourseSpeed, heading.isFinite,
              seconds.isFinite, seconds > 0 else { return location }
        let meters = min(speed, maxLeadSpeed) * seconds
        let rate = turnRate.isFinite ? turnRate : 0
        let radians = (heading + rate * seconds / 2) * .pi / 180
        return location.offset(east: meters * sin(radians), north: meters * cos(radians))
    }

    /// True when the next Follow camera should glide from the last one rather than jump.
    static func animatesCourseStep(previousHeading: Double?, newHeading: Double) -> Bool {
        guard let delta = turnDegrees(from: previousHeading, to: newHeading) else { return false }
        return abs(delta) <= maxAnimatedTurnDegrees
    }

    /// Fallback / one-shot camera that keeps the current zoom and stays on the user: heading 0 for north-up,
    /// the current or GPS course for heading-up.
    static func fallbackCamera(orientation: MapOrientation, location: GeoPoint, heading: Double?,
                               onFoot: Bool, currentDistance: Double?) -> LiveMapCamera {
        let distance = preservedDistance(current: currentDistance, onFoot: onFoot)
        if orientation.isHeadingUp {
            return .course(center: location, heading: heading ?? 0, distance: distance)
        }
        return .north(center: location, distance: distance)
    }

    /// A user pan this far from the vehicle (m) pauses follow until the orientation button is
    /// tapped or a new session starts. Larger than GPS / `userLocation` follow jitter so a
    /// tracking camera does not pause itself.
    static let followPauseMeters: Double = 80

    /// True when the vehicle is no longer well inside the visible area (the camera stayed at
    /// the start, or the user has driven out of a still camera).
    static func vehicleOffCamera(center: GeoPoint?, vehicle: GeoPoint?,
                                 slack: Double = followPauseMeters) -> Bool {
        guard let center, let vehicle,
              center.latitude.isFinite, center.longitude.isFinite,
              vehicle.latitude.isFinite, vehicle.longitude.isFinite else { return false }
        return center.distance(to: vehicle) > slack
    }

    /// A user pan, not a programmatic camera write or follow jitter, pauses vehicle tracking.
    /// Policy: pan and zoom are allowed; rotation is not (the F/N button owns heading). A pan
    /// that moves the camera center more than `followPauseMeters` from the vehicle pauses
    /// follow until the orientation button is tapped or a session starts (auto or manual).
    /// Only a gesture `.onEnd` may pause: mid-drag frames and animated recenters must not (C1/C2).
    static func shouldPauseFollow(programmatic: Bool, cameraCenter: GeoPoint?, vehicle: GeoPoint?,
                                  isGestureEnd: Bool = true) -> Bool {
        guard isGestureEnd, !programmatic else { return false }
        return vehicleOffCamera(center: cameraCenter, vehicle: vehicle)
    }

    /// What a camera change that just ended (`onMapCameraChange(.onEnd)`, not a write of ours) means for follow.
    enum EndedChangeOutcome: Equatable {
        /// MapKit's own follow moved the map: nothing to do.
        case ignore
        /// The user panned the car well off the screen: stop following until the button is tapped.
        case pauseFollow
        /// The user zoomed or nudged the map near the car: MapKit has already dropped follow, so follow again
        /// at the new zoom.
        case resumeFollow
    }

    /// MapKit ends a camera change every time its own `userLocation` follow moves the map, not only after a
    /// gesture. Those must never pause follow, however far MapKit's location dot is from the app's last fix
    /// (MapKit's dot is smoothed and lags; `lastLocation` accepts fixes up to 100 m), so only a change the user
    /// made (`MapCameraPosition.positionedByUser`) counts. A pan that leaves the car more than `followPauseMeters`
    /// off-center pauses follow, as before. A pinch zoom or a small pan also makes MapKit stop following, but used
    /// to leave the button showing "following" over a still map until the car drove 80 m off-center and the map
    /// jumped; now follow resumes at once, keeping the new zoom.
    static func outcomeOfEndedChange(positionedByUser: Bool, cameraCenter: GeoPoint?,
                                     vehicle: GeoPoint?) -> EndedChangeOutcome {
        guard positionedByUser else { return .ignore }
        return shouldPauseFollow(programmatic: false, cameraCenter: cameraCenter, vehicle: vehicle,
                                 isGestureEnd: true) ? .pauseFollow : .resumeFollow
    }

    /// If MapKit never delivers `.onEnd` after a programmatic write (a no-op of an
    /// identical camera), clear the programmatic flags after this many seconds since
    /// the last programmatic write or `.continuous` callback of that animation (C4).
    static let programmaticWatchdogSeconds: TimeInterval = 1.5

    /// Whether a `.continuous` camera callback should bump the watchdog clock.
    /// True only during a programmatic write, so follow jitter and user pans do not
    /// extend the flag.
    static func shouldBumpProgrammaticWatchdog(programmatic: Bool) -> Bool { programmatic }

    /// True when a programmatic write has been outstanding longer than the watchdog.
    static func programmaticWriteExpired(writtenAt: Date?, now: Date) -> Bool {
        guard let writtenAt else { return false }
        return now.timeIntervalSince(writtenAt) >= programmaticWatchdogSeconds
    }

    /// Outcome of a missed `.onEnd` after a programmatic write (watchdog or next location tick).
    enum ProgrammaticWatchdogAction: Equatable {
        case none
        /// Clear the programmatic flag, arm follow, and if a North Up heading-0 handoff
        /// was pending, apply the follow camera now.
        case clear(applyPendingNorthUpFollow: Bool)
    }

    static func programmaticWatchdogAction(writtenAt: Date?, pendingNorthUpFollow: Bool,
                                           now: Date) -> ProgrammaticWatchdogAction {
        guard programmaticWriteExpired(writtenAt: writtenAt, now: now) else { return .none }
        return .clear(applyPendingNorthUpFollow: pendingNorthUpFollow)
    }

    /// Whether the live map should write a new camera for this location tick.
    /// Auto-start and the orientation button clear `followPaused` first, then recenter.
    /// North-up / compass follow are not rewritten on every fix unless the vehicle has
    /// left the camera (or a heading-0 reset is pending after switching to North Up).
    static func shouldUpdateCamera(followPaused: Bool, reappliesOnFix: Bool,
                                   vehicleOffCamera: Bool, forceHeadingReset: Bool = false) -> Bool {
        if forceHeadingReset { return true }
        if followPaused { return false }
        return reappliesOnFix || vehicleOffCamera
    }

    /// A still camera at the current view, used when a pan pauses follow so MapKit's
    /// `userLocation` follow does not pull the map back. The live view maps this to
    /// `.camera` through the same writer as every other camera update.
    static func pausedFollowCamera(center: GeoPoint, heading: Double, distance: Double) -> LiveMapCamera {
        let heading = heading.isFinite ? heading : 0
        let distance = distance.isFinite && distance > 0 ? distance : Self.distance(onFoot: false)
        return .course(center: center, heading: heading, distance: distance)
    }

    /// Recenter on the user (a pan, the tab returning, a toggle). The orientation comes back unchanged: a
    /// recenter re-applies the saved choice and never switches it. The current zoom is kept.
    static func recenter(_ orientation: MapOrientation,
                         location: GeoPoint?, course: Double?, courseAccuracy: Double?, speed: Double?,
                         previousHeading: Double? = nil, onFoot: Bool = false,
                         currentDistance: Double? = nil)
        -> (orientation: MapOrientation, camera: LiveMapCamera) {
        (orientation, choose(orientation, location: location, course: course,
                             courseAccuracy: courseAccuracy, speed: speed, previousHeading: previousHeading,
                             onFoot: onFoot, currentDistance: currentDistance))
    }
}

/// Watchdog for a programmatic camera write whose `.onEnd` never arrives (C4).
///
/// A pure state machine so the view never polls. A write opens a window; programmatic
/// `.continuous` frames extend it (a slow animation is not cleared early) but only up to
/// `hardLimitSeconds` after the write, so continuous follow jitter cannot keep the flag
/// alive forever. `nextCheckDelay` is nil whenever nothing is outstanding, so the view's
/// single-shot sleep loop ends and nothing is rescheduled without a new write or frame.
struct ProgrammaticCameraWatchdog: Equatable {
    /// No programmatic flag may outlive its write by more than this, whatever the frames do.
    static let hardLimitSeconds: TimeInterval = 3
    /// Never sleep for less than this, so a due deadline cannot become a busy loop.
    static let minimumSleepSeconds: TimeInterval = 0.05

    private(set) var firstWrite: Date?
    private(set) var lastEvent: Date?

    var isActive: Bool { firstWrite != nil }

    /// A new programmatic write (re)opens the window.
    mutating func noteWrite(at now: Date) {
        firstWrite = now
        lastEvent = now
    }

    /// A programmatic `.continuous` frame. Ignored when nothing is outstanding.
    mutating func noteFrame(at now: Date) {
        guard isActive, let last = lastEvent, now > last else { return }
        lastEvent = now
    }

    mutating func clear() {
        firstWrite = nil
        lastEvent = nil
    }

    private var deadline: Date? {
        guard let firstWrite, let lastEvent else { return nil }
        return min(lastEvent.addingTimeInterval(LiveMapCamera.programmaticWatchdogSeconds),
                   firstWrite.addingTimeInterval(Self.hardLimitSeconds))
    }

    func isExpired(now: Date) -> Bool {
        guard let deadline else { return false }
        return now >= deadline
    }

    /// Seconds to sleep before the next check, or nil when no write is outstanding.
    func nextCheckDelay(now: Date) -> TimeInterval? {
        guard let deadline else { return nil }
        return max(Self.minimumSleepSeconds, deadline.timeIntervalSince(now))
    }

    func action(pendingNorthUpFollow: Bool, now: Date) -> LiveMapCamera.ProgrammaticWatchdogAction {
        isExpired(now: now) ? .clear(applyPendingNorthUpFollow: pendingNorthUpFollow) : .none
    }
}

/// Holds the watchdog off the SwiftUI @State graph so each `.continuous` frame can bump it
/// without refreshing the view.
final class ProgrammaticCameraWriteClock {
    var watchdog = ProgrammaticCameraWatchdog()
}

/// The last Follow frame written and whether the driver's finger is on the map. A reference box so the drive
/// screen can update it on every frame without redrawing.
final class FollowFrameBox {
    var lastCenter: GeoPoint?
    var lastDistance: Double?
    var userInteracting = false

    func reset() {
        lastCenter = nil
        lastDistance = nil
        userInteracting = false
    }
}

// MARK: - Follow camera between fixes

extension LiveMapCamera {
    /// How often the Follow camera is moved between GPS fixes (about 30 times a second).
    static let followFrameSeconds: Double = 1.0 / 30

    /// Where the Follow camera is and where it is heading between two GPS fixes.
    ///
    /// GPS gives about one fix a second. A SwiftUI `Map` camera write runs MapKit's own short ease (the duration
    /// asked of `withAnimation` is not kept), so moving the camera once per fix made the map jump and stop every
    /// second while the blue dot moved smoothly. Instead the drive screen moves the camera itself every frame along
    /// this path: from where it is now, it catches up over `catchUpSeconds` to where the car will be, then keeps
    /// going at the car's speed until the next fix. It stops after `maxExtrapolationSeconds` without a fix, so a
    /// lost signal never runs the map away. Pure Foundation so it can be unit tested.
    struct FollowMotion: Equatable {
        var start: GeoPoint
        var startTime: Date
        /// Meters per second east and north while catching up.
        var catchUpEast: Double
        var catchUpNorth: Double
        /// Meters per second east and north after catching up: the car's own speed and direction.
        var cruiseEast: Double
        var cruiseNorth: Double
        var catchUpSeconds: Double
        var startHeading: Double
        var endHeading: Double

        /// Time to close the gap to the car after each fix.
        static let defaultCatchUpSeconds: Double = 1.0
        /// The camera stops moving this long after the last fix.
        static let maxExtrapolationSeconds: Double = 2.5
        /// A gap bigger than this (after a pause or a GPS gap) is jumped, not glided.
        static let snapMeters: Double = 250
        /// The map never turns faster than this (degrees per second); a sharp corner turns over a little longer.
        static let maxTurnDegreesPerSecond: Double = 120

        /// The camera center at `now`.
        func center(at now: Date) -> GeoPoint {
            let dt = min(max(0, now.timeIntervalSince(startTime)), Self.maxExtrapolationSeconds)
            let first = min(dt, catchUpSeconds)
            let second = max(0, dt - catchUpSeconds)
            return start.offset(east: catchUpEast * first + cruiseEast * second,
                                north: catchUpNorth * first + cruiseNorth * second)
        }

        /// The camera heading at `now`, turning the short way from `startHeading` to `endHeading`.
        func heading(at now: Date) -> Double {
            let delta = LiveMapCamera.turnDegrees(from: startHeading, to: endHeading) ?? 0
            let turnSeconds = max(catchUpSeconds, abs(delta) / Self.maxTurnDegreesPerSecond)
            let dt = max(0, now.timeIntervalSince(startTime))
            let fraction = turnSeconds > 0 ? min(1, dt / turnSeconds) : 1
            return LiveMapCamera.normalizedHeading(startHeading + delta * fraction)
        }

        /// The path after a new fix. `previous` is the path the camera is on (nil the first time); the new one starts
        /// where the camera is now, so nothing jumps. `fixAge` is how old the fix already is.
        static func next(previous: FollowMotion?, fix: GeoPoint, fixAge: Double, speed: Double?, heading: Double,
                         now: Date, catchUpSeconds: Double = defaultCatchUpSeconds) -> FollowMotion {
            let moving: Double
            if let speed, speed.isFinite, speed >= LiveMapCamera.minCourseSpeed {
                moving = min(speed, LiveMapCamera.maxLeadSpeed)
            } else {
                moving = 0
            }
            let radians = heading * .pi / 180
            let cruiseEast = moving * sin(radians)
            let cruiseNorth = moving * cos(radians)
            let age = fixAge.isFinite ? min(max(0, fixAge), 2) : 0
            // Where the car will be when the catch-up ends.
            let target = fix.offset(east: cruiseEast * (age + catchUpSeconds),
                                    north: cruiseNorth * (age + catchUpSeconds))
            let shown = previous?.center(at: now)
            let shownHeading = previous?.heading(at: now) ?? heading
            guard let shown, shown.distance(to: target) <= snapMeters, catchUpSeconds > 0 else {
                // First fix, or too far to glide: start on the car (where it is now) and move with it.
                let here = fix.offset(east: cruiseEast * age, north: cruiseNorth * age)
                return FollowMotion(start: here, startTime: now, catchUpEast: cruiseEast, catchUpNorth: cruiseNorth,
                                    cruiseEast: cruiseEast, cruiseNorth: cruiseNorth, catchUpSeconds: catchUpSeconds,
                                    startHeading: shownHeading, endHeading: heading)
            }
            let gap = shown.eastNorth(to: target)
            return FollowMotion(start: shown, startTime: now,
                                catchUpEast: gap.east / catchUpSeconds, catchUpNorth: gap.north / catchUpSeconds,
                                cruiseEast: cruiseEast, cruiseNorth: cruiseNorth, catchUpSeconds: catchUpSeconds,
                                startHeading: shownHeading, endHeading: heading)
        }
    }

    /// A Follow frame moves the map at most a few meters, so a camera this far from the last frame written (or a
    /// zoom this different) is the driver panning or pinching.
    static let followUserMoveMeters: Double = 15
    static let followUserZoomFraction: Double = 0.03

    static func followFrameLooksLikeUser(written: GeoPoint?, writtenDistance: Double?,
                                         seen: GeoPoint, seenDistance: Double) -> Bool {
        guard let written, seen.latitude.isFinite, seen.longitude.isFinite else { return false }
        if written.distance(to: seen) > followUserMoveMeters { return true }
        if let writtenDistance, writtenDistance > 0, seenDistance.isFinite, seenDistance > 0,
           abs(seenDistance - writtenDistance) / writtenDistance > followUserZoomFraction {
            return true
        }
        return false
    }

    /// A heading in 0..<360.
    static func normalizedHeading(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        let h = degrees.truncatingRemainder(dividingBy: 360)
        return h < 0 ? h + 360 : h
    }
}
