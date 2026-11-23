import Foundation

// Track mode: laps of a closed loop, timed at a start/finish LINE (and up to 3 sector lines).
// Pure Foundation, unit tested. See docs/track-mode.md.

// MARK: - Layout

/// A finite timing line on the ground, with the direction of travel that counts as crossing it.
struct TrackLine: Codable, Equatable {
    var aLatitude: Double
    var aLongitude: Double
    var bLatitude: Double
    var bLongitude: Double
    /// Direction of travel (degrees clockwise from north) that counts as a forward crossing.
    var headingDegrees: Double

    /// Default width of a line placed from one point and a heading (meters).
    static let defaultWidth: Double = 20

    init(a: GeoPoint, b: GeoPoint, headingDegrees: Double) {
        aLatitude = a.latitude
        aLongitude = a.longitude
        bLatitude = b.latitude
        bLongitude = b.longitude
        self.headingDegrees = Self.normalized(headingDegrees)
    }

    var a: GeoPoint { GeoPoint(latitude: aLatitude, longitude: aLongitude) }
    var b: GeoPoint { GeoPoint(latitude: bLatitude, longitude: bLongitude) }
    var center: GeoPoint {
        GeoPoint(latitude: (aLatitude + bLatitude) / 2, longitude: (aLongitude + bLongitude) / 2)
    }
    var widthMeters: Double { a.distance(to: b) }

    /// Unit vector (east, north) of the forward direction.
    var forwardVector: (east: Double, north: Double) {
        let r = headingDegrees * .pi / 180
        return (sin(r), cos(r))
    }

    /// Two tapped ends. Forward is the right-hand side of a→b (driving from the left of the line to its right
    /// when standing at `a` looking at `b`); `flipped()` reverses it.
    static func between(_ a: GeoPoint, _ b: GeoPoint) -> TrackLine {
        let v = project(b, origin: a)
        let bearing = atan2(v.east, v.north) * 180 / .pi
        return TrackLine(a: a, b: b, headingDegrees: bearing + 90)
    }

    /// One point and the course heading: a line `width` meters wide, centered on `center`, perpendicular to the course.
    static func across(center: GeoPoint, headingDegrees: Double, width: Double = defaultWidth) -> TrackLine {
        let r = headingDegrees * .pi / 180
        let half = max(1, width) / 2
        // Perpendicular to the heading: rotate the heading vector by 90°.
        let pe = cos(r) * half, pn = -sin(r) * half
        return TrackLine(a: center.offset(east: -pe, north: -pn), b: center.offset(east: pe, north: pn),
                         headingDegrees: headingDegrees)
    }

    func flipped() -> TrackLine {
        TrackLine(a: a, b: b, headingDegrees: headingDegrees + 180)
    }

    static func normalized(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        let m = degrees.truncatingRemainder(dividingBy: 360)
        return m < 0 ? m + 360 : m
    }

    /// Equirectangular projection around `origin` (meters east, north). Exact enough over a track.
    static func project(_ point: GeoPoint, origin: GeoPoint) -> (east: Double, north: Double) {
        let m = 111_320.0
        let cosLat = max(1e-9, cos(origin.latitude * .pi / 180))
        return ((point.longitude - origin.longitude) * m * cosLat, (point.latitude - origin.latitude) * m)
    }

    static func unproject(_ v: (east: Double, north: Double), origin: GeoPoint) -> GeoPoint {
        let m = 111_320.0
        let cosLat = max(1e-9, cos(origin.latitude * .pi / 180))
        return GeoPoint(latitude: origin.latitude + v.north / m, longitude: origin.longitude + v.east / (m * cosLat))
    }
}

/// A track: the start/finish line and up to 3 sector lines, crossed in order. Stored as JSON on
/// `SavedRoute.trackData` (schema V6). `nil` data means the route is not a track.
///
/// The same JSON can hold an optional Walk/Run lap line (`isTrackCircuit == false`). Missing
/// `isTrackCircuit` (every existing track row) means a track circuit, so Walk/Run history is unchanged.
struct TrackLayout: Codable, Equatable {
    static let maxSectors = 3

    var startFinish: TrackLine
    var sectors: [TrackLine]
    /// `false` = a Walk/Run lap line (not a kart/car track). `nil` or `true` = a track circuit.
    var isTrackCircuit: Bool?

    /// A kart/car track, including every layout saved before this field existed.
    var isCircuit: Bool { isTrackCircuit ?? true }

    init(startFinish: TrackLine, sectors: [TrackLine] = [], isTrackCircuit: Bool? = nil) {
        self.startFinish = startFinish
        self.sectors = Array(sectors.prefix(Self.maxSectors))
        self.isTrackCircuit = isTrackCircuit
    }

    /// Number of timed sectors per lap (sector lines + 1).
    var sectorCount: Int { sectors.count + 1 }

    static func decode(_ data: Data?) -> TrackLayout? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(TrackLayout.self, from: data)
    }

    func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }
}

// MARK: - Laps

/// One complete lap: from a forward start/finish crossing to the next counted one. Times are seconds since the
/// session started. Out-laps (before the first crossing) and in-laps (after the last) are never laps.
struct Lap: Codable, Equatable, Identifiable {
    var number: Int
    var start: Double
    var end: Double
    /// Sector durations in order (they add up to `duration`), or empty when a sector line was missed.
    /// A track without sector lines has one sector: the whole lap.
    var sectors: [Double]
    var topSpeed: Double?
    var distanceMeters: Double

    var id: Int { number }
    var duration: Double { end - start }

    static func decode(_ data: Data?) -> [Lap] {
        guard let data, !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Lap].self, from: data)) ?? []
    }

    static func encode(_ laps: [Lap]) -> Data {
        (try? JSONEncoder().encode(laps)) ?? Data()
    }
}

/// Splits a stream of track points into laps and sectors. Feed points in time order (as they are recorded, or
/// replayed from a saved track); the result is the same either way.
struct LapTimer: Equatable {
    enum Event: Equatable {
        /// The first forward crossing: the out-lap is over and lap 1 begins.
        case lapStarted(time: Double)
        case lapCompleted(Lap)
        /// Sector line `index` (0-based) crossed; `split` is the sector's duration.
        case sector(index: Int, time: Double, split: Double)
    }

    /// A start/finish crossing sooner than this after the lap began is ignored (GPS jitter on the line, a spin).
    static let minLapSeconds: Double = 10
    /// A sector crossing sooner than this after the previous split is ignored.
    static let minSectorSeconds: Double = 2

    let layout: TrackLayout
    /// How the start/finish (and sector) lines are crossed. Track uses a strict intersection; Walk/Run
    /// laps use a buffered, direction-tolerant test for small building loops and 3–5 m GPS error.
    var crossingPolicy: LineCrossingPolicy = .exact
    private(set) var laps: [Lap] = []
    /// When the lap in progress began (seconds since the session start), nil during the out-lap.
    private(set) var lapStart: Double?
    /// Crossing times of the sector lines in the lap in progress.
    private(set) var sectorTimes: [Double] = []
    /// Distance driven in the lap in progress (meters, raw track, interpolated at the line).
    private(set) var lapDistance: Double = 0
    private(set) var lapTopSpeed: Double?
    private(set) var last: BreadcrumbPoint?

    init(layout: TrackLayout, crossingPolicy: LineCrossingPolicy = .exact) {
        self.layout = layout
        self.crossingPolicy = crossingPolicy
    }

    /// Replays a whole track (the summary, a resumed session).
    static func laps(points: [BreadcrumbPoint], layout: TrackLayout,
                     crossingPolicy: LineCrossingPolicy = .exact) -> [Lap] {
        var timer = LapTimer(layout: layout, crossingPolicy: crossingPolicy)
        for p in points { _ = timer.feed(p) }
        return timer.laps
    }

    var completedCount: Int { laps.count }

    /// Sector splits so far in the lap in progress.
    var currentSplits: [Double] {
        guard let lapStart else { return [] }
        var previous = lapStart
        return sectorTimes.map { t in
            defer { previous = t }
            return t - previous
        }
    }

    mutating func feed(_ p: BreadcrumbPoint) -> [Event] {
        defer { last = p }
        guard let prev = last, p.t > prev.t else {
            if last == nil, lapStart != nil { noteSpeed(p.speed) }
            return []
        }
        let segment = prev.geo.distance(to: p.geo)
        var events: [Event] = []

        // Crossings on this segment, in time order: the next expected sector line, and start/finish.
        var hits: [(fraction: Double, time: Double, sector: Int?)] = []
        if let sf = CrossingInterpolator.lineCrossing(from: prev.geo, at: prev.t, to: p.geo, at: p.t,
                                                      line: layout.startFinish, policy: crossingPolicy) {
            hits.append((sf.fraction, sf.time, nil))
        }
        if lapStart != nil, sectorTimes.count < layout.sectors.count {
            let index = sectorTimes.count
            if let s = CrossingInterpolator.lineCrossing(from: prev.geo, at: prev.t, to: p.geo, at: p.t,
                                                         line: layout.sectors[index], policy: crossingPolicy) {
                hits.append((s.fraction, s.time, index))
            }
        }
        hits.sort { $0.time < $1.time }

        var consumed = 0.0   // fraction of this segment already credited
        for hit in hits {
            if let index = hit.sector {
                guard let start = lapStart, index == sectorTimes.count else { continue }
                let previous = sectorTimes.last ?? start
                guard hit.time - previous >= Self.minSectorSeconds else { continue }
                sectorTimes.append(hit.time)
                events.append(.sector(index: index, time: hit.time, split: hit.time - previous))
            } else if let start = lapStart {
                guard hit.time - start >= Self.minLapSeconds else { continue }
                lapDistance += max(0, hit.fraction - consumed) * segment
                consumed = hit.fraction
                let lap = completeLap(start: start, end: hit.time)
                laps.append(lap)
                events.append(.lapCompleted(lap))
                beginLap(at: hit.time)
            } else {
                consumed = hit.fraction
                beginLap(at: hit.time)
                events.append(.lapStarted(time: hit.time))
            }
        }
        if lapStart != nil {
            lapDistance += max(0, 1 - consumed) * segment
            noteSpeed(p.speed)
        }
        return events
    }

    private mutating func beginLap(at time: Double) {
        lapStart = time
        sectorTimes = []
        lapDistance = 0
        lapTopSpeed = nil
    }

    private mutating func noteSpeed(_ speed: Double?) {
        guard let speed, speed.isFinite, speed >= 0 else { return }
        lapTopSpeed = max(lapTopSpeed ?? speed, speed)
    }

    private func completeLap(start: Double, end: Double) -> Lap {
        var sectors: [Double] = []
        if sectorTimes.count == layout.sectors.count {
            var previous = start
            for t in sectorTimes + [end] {
                sectors.append(t - previous)
                previous = t
            }
        }
        return Lap(number: laps.count + 1, start: start, end: end, sectors: sectors,
                   topSpeed: lapTopSpeed, distanceMeters: lapDistance)
    }
}

// MARK: - Lap statistics

enum LapStats {
    static func best(_ laps: [Lap]) -> Lap? {
        laps.min(by: { $0.duration < $1.duration })
    }

    /// Sum of the best time of each sector over laps that have every sector. Without sector lines it is the
    /// best lap. Nil when some sector has no time.
    static func theoreticalBest(_ laps: [Lap], sectorCount: Int) -> Double? {
        guard sectorCount > 0 else { return nil }
        let complete = laps.filter { $0.sectors.count == sectorCount }
        guard !complete.isEmpty else { return nil }
        return (0..<sectorCount).reduce(0.0) { sum, i in
            sum + (complete.map { $0.sectors[i] }.min() ?? 0)
        }
    }

    /// Best time per sector (nil where no complete lap exists), for highlighting in the lap table.
    static func bestSectors(_ laps: [Lap], sectorCount: Int) -> [Double?] {
        let complete = laps.filter { $0.sectors.count == sectorCount }
        return (0..<max(0, sectorCount)).map { i in complete.map { $0.sectors[i] }.min() }
    }

    /// Laps that overlap a stretch where the app was away are dropped (the track has a hole in it).
    static func excludingPauses(_ laps: [Lap], pauses: [DrivePause]) -> [Lap] {
        laps.filter { lap in !pauses.contains { $0.start < lap.end && $0.end > lap.start } }
    }
}

// MARK: - Geometry of a lap

enum LapGeometry {
    /// Position at time `t` by linear interpolation between the bracketing points.
    static func position(at t: Double, in points: [BreadcrumbPoint]) -> GeoPoint? {
        guard let first = points.first, let last = points.last else { return nil }
        if t <= first.t { return first.geo }
        if t >= last.t { return last.geo }
        for (a, b) in zip(points, points.dropFirst()) where b.t >= t {
            let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
            return GeoPoint(latitude: a.lat + (b.lat - a.lat) * f, longitude: a.lon + (b.lon - a.lon) * f)
        }
        return last.geo
    }

    /// The points between `t0` and `t1`, with interpolated ends, re-timed so `t0` is 0.
    static func slice(_ points: [BreadcrumbPoint], from t0: Double, to t1: Double) -> [BreadcrumbPoint] {
        guard t1 > t0, let start = position(at: t0, in: points), let end = position(at: t1, in: points) else { return [] }
        var result = [BreadcrumbPoint(lat: start.latitude, lon: start.longitude, t: 0, speed: nil)]
        for p in points where p.t > t0 && p.t < t1 {
            result.append(BreadcrumbPoint(lat: p.lat, lon: p.lon, t: p.t - t0, speed: p.speed, acc: p.acc))
        }
        result.append(BreadcrumbPoint(lat: end.latitude, lon: end.longitude, t: t1 - t0, speed: nil))
        return result
    }

    /// Cumulative distance along `profile` at time `t` (same distance scale as the summary heat map's stretches).
    static func distance(atTime t: Double, profile: TrackDistanceProfile) -> Double {
        let times = profile.times, distances = profile.distances
        guard let first = times.first, let last = times.last, times.count == distances.count else { return 0 }
        if t <= first { return distances.first ?? 0 }
        if t >= last { return distances.last ?? 0 }
        for i in 1..<times.count where times[i] >= t {
            let span = times[i] - times[i - 1]
            let f = span > 0 ? (t - times[i - 1]) / span : 1
            return distances[i - 1] + (distances[i] - distances[i - 1]) * f
        }
        return distances.last ?? 0
    }
}

/// Distance-to-time profile of one lap, for the live delta "at the same distance into the lap" (ghost-style).
struct LapProfile: Equatable {
    var distances: [Double]
    var times: [Double]

    var length: Double { distances.last ?? 0 }
    var duration: Double { times.last ?? 0 }

    /// From a lap's points (t = 0 at the start line, see `LapGeometry.slice`).
    static func build(_ lapPoints: [BreadcrumbPoint]) -> LapProfile? {
        guard lapPoints.count >= 2 else { return nil }
        var distances = [0.0], times = [lapPoints[0].t]
        var total = 0.0
        for (a, b) in zip(lapPoints, lapPoints.dropFirst()) where b.t >= a.t {
            total += a.geo.distance(to: b.geo)
            distances.append(total)
            times.append(b.t)
        }
        guard total > 0 else { return nil }
        return LapProfile(distances: distances, times: times)
    }

    /// Time into the lap at `distance` meters, nil before the start or beyond this lap's length.
    func time(atDistance d: Double) -> Double? {
        guard d.isFinite, d >= 0, d <= length, distances.count == times.count, distances.count >= 2 else { return nil }
        for i in 1..<distances.count where distances[i] >= d {
            let span = distances[i] - distances[i - 1]
            let f = span > 0 ? (d - distances[i - 1]) / span : 0
            return times[i - 1] + (times[i] - times[i - 1]) * f
        }
        return times.last
    }

    /// Live delta: negative = ahead of the best lap, positive = behind. Nil past the best lap's length.
    func delta(elapsedInLap: Double, distanceInLap: Double) -> Double? {
        guard elapsedInLap.isFinite, let reference = time(atDistance: distanceInLap) else { return nil }
        return elapsedInLap - reference
    }
}

// MARK: - Formatting and speech

enum LapFormat {
    /// "1:02.4" or "58.3" (tenths, rounded first so 59.96 is "1:00.0").
    static func time(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let tenths = Int((seconds * 10).rounded())
        let m = tenths / 600
        let s = (tenths % 600) / 10
        let t = tenths % 10
        return m > 0 ? String(format: "%d:%02d.%d", m, s, t) : String(format: "%d.%d", s, t)
    }

    /// "+0.8" / "−1.2" / "0.0" (no sign when it rounds to zero).
    static func delta(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "—" }
        let tenths = Int((abs(seconds) * 10).rounded())
        let body = String(format: "%d.%d", tenths / 10, tenths % 10)
        if tenths == 0 { return body }
        return (seconds < 0 ? "−" : "+") + body
    }

    /// Under a twentieth of a second either way is even.
    static func state(_ delta: Double) -> GhostDeltaStyle.State {
        if abs(delta) < 0.05 { return .even }
        return delta < 0 ? .ahead : .behind
    }

    static func spokenTime(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        let m = tenths / 600, s = (tenths % 600) / 10, t = tenths % 10
        let secs = "\(s) point \(t) seconds"
        return m > 0 ? "\(m) minute\(m == 1 ? "" : "s") \(secs)" : secs
    }

    static func spokenDelta(_ delta: Double) -> String {
        let tenths = Int((abs(delta) * 10).rounded())
        let amount = "\(tenths / 10) point \(tenths % 10) seconds"
        switch state(delta) {
        case .even: return "even with your best lap"
        case .ahead: return "\(amount) faster than your best lap"
        case .behind: return "\(amount) slower than your best lap"
        }
    }

    /// What is spoken at the end of a lap: "Lap 3, 1 minute 2 point 4 seconds, 0 point 8 seconds slower than your
    /// best lap." With no earlier best: "…, your first timed lap." A new best says so.
    static func lapAnnouncement(_ lap: Lap, previousBest: Double?) -> String {
        let head = "Lap \(lap.number), \(spokenTime(lap.duration))"
        guard let previousBest else { return head + ", your first timed lap." }
        let delta = lap.duration - previousBest
        if delta < 0 { return head + ", new best lap, \(spokenDelta(delta))." }
        return head + ", \(spokenDelta(delta))."
    }
}

// MARK: - Track runs across sessions

extension ModeFiltering {
    /// Every lap of the track sessions in `runs` (all on one route = one track), with its session.
    /// Paused (not counted) sessions and alternates are left out, like every other comparison.
    static func trackLaps<T: ModeRun>(_ runs: [T]) -> [(run: T, lap: Lap)] {
        runs.filter {
            ActivityMode.countsTowardGhost(eligible: $0.ghostEligible, groupId: $0.alternateGroupId,
                                           activityRaw: $0.activityRaw, mode: .track)
        }.flatMap { run in Lap.decode(run.lapData).map { (run: run, lap: $0) } }
    }

    /// The fastest lap on this track and its session.
    static func bestTrackLap<T: ModeRun>(_ runs: [T]) -> (run: T, lap: Lap)? {
        trackLaps(runs).min(by: { $0.lap.duration < $1.lap.duration })
    }

    /// Lap records (one per lap, id = its session) for best / average / worst lap.
    static func lapRecords<T: ModeRun>(_ runs: [T]) -> [DriveRecord] {
        trackLaps(runs).map { item in
            let r = item.run.record
            return DriveRecord(id: r.id, departure: r.departure.addingTimeInterval(item.lap.start),
                               duration: item.lap.duration, ghostEligible: true)
        }
    }
}

// MARK: - Preferences

/// Track-mode settings in UserDefaults (plain values, read by the views' `@AppStorage` and the coordinator).
enum TrackPreferences {
    /// Speak each lap time and the gap to the best lap. Default OFF (Anthony, a7ef969 on-device test): a fresh install, or
    /// anyone who never touched the toggle, hears nothing. The key is only ever written by the user's own toggle (no
    /// `register(defaults:)`, and `@AppStorage` does not write its default), so a stored value is always a choice and
    /// is kept: someone who turned it ON keeps hearing laps.
    static let speakLapsKey = "trackSpeakLaps"
    static let speakLapsDefault = false

    /// The effective setting from a stored value (nil = never set).
    static func speaksLaps(stored: Any?) -> Bool {
        (stored as? Bool) ?? speakLapsDefault
    }
}

// MARK: - Live status

/// What the track live screen shows. Built by the coordinator from `LapTimer` on every recorded point.
struct TrackLiveStatus: Equatable {
    /// Session-relative time the lap in progress began; nil during the out-lap.
    var lapStart: Double?
    var completedLaps: Int
    var lastLap: Double?
    var lastLapMeters: Double?
    var bestLap: Double?
    var bestLapMeters: Double?
    /// Negative = ahead of the best lap at the same distance into the lap.
    var delta: Double?
    /// Sector splits so far in this lap.
    var splits: [Double]
    var sectorCount: Int

    static func make(timer: LapTimer, best: LapProfile?, bestLap: Double?, at t: Double) -> TrackLiveStatus {
        var delta: Double?
        if let start = timer.lapStart, let best {
            delta = best.delta(elapsedInLap: t - start, distanceInLap: timer.lapDistance)
        }
        return TrackLiveStatus(lapStart: timer.lapStart, completedLaps: timer.completedCount,
                               lastLap: timer.laps.last?.duration,
                               lastLapMeters: timer.laps.last?.distanceMeters,
                               bestLap: bestLap, bestLapMeters: best?.length, delta: delta,
                               splits: timer.currentSplits, sectorCount: timer.layout.sectorCount)
    }
}
