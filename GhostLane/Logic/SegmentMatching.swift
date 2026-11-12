import Foundation

/// A named pin used as a checkpoint (a split) or as one end of a segment.
struct CheckpointPin: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double

    init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }

    init(id: UUID = UUID(), name: String, point: GeoPoint) {
        self.init(id: id, name: name, latitude: point.latitude, longitude: point.longitude)
    }

    var geo: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}

enum CheckpointList {
    static func encode(_ pins: [CheckpointPin]) -> Data {
        (try? JSONEncoder().encode(pins)) ?? Data()
    }

    static func decode(_ data: Data) -> [CheckpointPin] {
        guard !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([CheckpointPin].self, from: data)) ?? []
    }

    static func nextName(existing: [String], prefix: String = "Checkpoint") -> String {
        var n = 1
        let set = Set(existing)
        while set.contains("\(prefix) \(n)") { n += 1 }
        return "\(prefix) \(n)"
    }
}

/// One traversal of a named stretch: start pin then end pin, in order.
struct SegmentPass: Equatable {
    var startElapsed: TimeInterval
    var endElapsed: TimeInterval
    var duration: TimeInterval { max(0, endElapsed - startElapsed) }
    var distanceMeters: Double
    var startPoint: GeoPoint
    var endPoint: GeoPoint
    var averageSpeedMps: Double? {
        guard duration > 0, distanceMeters > 0 else { return nil }
        return distanceMeters / duration
    }
}

/// Time from the drive's official start (A) to a checkpoint, and the same mark on the ghost.
struct CheckpointSplit: Equatable {
    var id: UUID
    var name: String
    var elapsed: TimeInterval?
    var ghostElapsed: TimeInterval?
    /// Drive minus ghost (positive = behind), nil if either time is missing.
    var delta: TimeInterval? {
        guard let elapsed, let ghostElapsed else { return nil }
        return elapsed - ghostElapsed
    }
}

/// A ranked time through a segment from one saved drive.
struct SegmentRanking: Equatable {
    var driveID: UUID
    var routeName: String
    var departure: Date
    var duration: TimeInterval
    var distanceMeters: Double
    var averageSpeedMps: Double?
}

/// Snap a pin to a track, match a two-pin segment across drives, and compute checkpoint splits.
/// Pure Foundation. Matching uses a 40 m tolerance and interpolates time at the closest approach.
enum SegmentMatching {
    static let defaultTolerance: Double = 40
    /// Long-press must be this close to the path or it is ignored (meters).
    static let snapMaxDistance: Double = 150

    struct Snap: Equatable {
        var point: GeoPoint
        var distanceAlong: Double
        var elapsed: TimeInterval
        var distanceToTrack: Double
    }

    /// Closest point on the track (interpolated on a segment) to `point`.
    static func snap(_ point: GeoPoint, to points: [BreadcrumbPoint],
                     maxDistance: Double = snapMaxDistance) -> Snap? {
        guard points.count >= 2 else {
            guard let only = points.first else { return nil }
            let d = only.geo.distance(to: point)
            guard d <= maxDistance else { return nil }
            return Snap(point: only.geo, distanceAlong: 0, elapsed: only.t, distanceToTrack: d)
        }
        var best: Snap?
        var along = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let hit = GeoPoint.closestPoint(onSegmentFrom: a.geo, to: b.geo, target: point)
            let step = a.geo.distance(to: b.geo)
            if best == nil || hit.distance < best!.distanceToTrack {
                let dt = b.t - a.t
                let elapsed = a.t + hit.fraction * max(0, dt)
                best = Snap(point: hit.point,
                            distanceAlong: along + hit.fraction * step,
                            elapsed: elapsed,
                            distanceToTrack: hit.distance)
            }
            along += step
        }
        guard let best, best.distanceToTrack <= maxDistance else { return nil }
        return best
    }

    /// Every approach of the track to `pin` that comes within `tolerance`, grouped into
    /// contiguous visits (one closest-approach sample per visit).
    static func approaches(points: [BreadcrumbPoint],
                           pin: GeoPoint,
                           tolerance: Double = defaultTolerance) -> [Snap] {
        guard points.count >= 2 else { return [] }
        var visits: [Snap] = []
        var current: Snap?
        var along = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let hit = GeoPoint.closestPoint(onSegmentFrom: a.geo, to: b.geo, target: pin)
            let step = a.geo.distance(to: b.geo)
            let dt = b.t - a.t
            let snap = Snap(point: hit.point,
                            distanceAlong: along + hit.fraction * step,
                            elapsed: a.t + hit.fraction * max(0, dt),
                            distanceToTrack: hit.distance)
            let aDist = a.geo.distance(to: pin)
            let bDist = b.geo.distance(to: pin)
            let inRange = hit.distance <= tolerance
            if inRange {
                // Leaving a visit: the car was inside and this segment goes back out,
                // so do not merge a return pass with the next outbound pass.
                if aDist > tolerance, let done = current {
                    visits.append(done)
                    current = nil
                }
                if current == nil || snap.distanceToTrack < current!.distanceToTrack {
                    current = snap
                }
                if bDist > tolerance, let done = current {
                    visits.append(done)
                    current = nil
                }
            } else if let done = current {
                visits.append(done)
                current = nil
            }
            along += step
        }
        if let done = current { visits.append(done) }
        return visits
    }

    /// First complete start-then-end pass in track order, or the fastest if the track
    /// goes through more than once. Requires a real traversal (end after start along the path).
    static func match(points: [BreadcrumbPoint],
                      start: GeoPoint,
                      end: GeoPoint,
                      tolerance: Double = defaultTolerance) -> SegmentPass? {
        let starts = approaches(points: points, pin: start, tolerance: tolerance)
        let ends = approaches(points: points, pin: end, tolerance: tolerance)
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        var passes: [SegmentPass] = []
        for s in starts {
            if let e = ends.first(where: { $0.distanceAlong > s.distanceAlong + 5 && $0.elapsed > s.elapsed }) {
                let dist = max(0, e.distanceAlong - s.distanceAlong)
                passes.append(SegmentPass(startElapsed: s.elapsed, endElapsed: e.elapsed,
                                          distanceMeters: dist, startPoint: s.point, endPoint: e.point))
            }
        }
        return passes.min(by: { $0.duration < $1.duration })
    }

    /// Time from A to this checkpoint (first visit). Ghost time is the first visit on the ghost track.
    static func split(id: UUID = UUID(),
                      name: String,
                      pin: GeoPoint,
                      drive: [BreadcrumbPoint],
                      ghost: [BreadcrumbPoint] = [],
                      tolerance: Double = defaultTolerance) -> CheckpointSplit {
        let elapsed = approaches(points: drive, pin: pin, tolerance: tolerance).first?.elapsed
        let ghostElapsed = approaches(points: ghost, pin: pin, tolerance: tolerance).first?.elapsed
        return CheckpointSplit(id: id, name: name, elapsed: elapsed, ghostElapsed: ghostElapsed)
    }

    static func nextSegmentName(existing: [String]) -> String {
        CheckpointList.nextName(existing: existing, prefix: "Segment")
    }

    /// Like `match`, but if the usual visit walk misses, snap both pins onto this track
    /// (within `tolerance`) and time the stretch between those snaps. A segment built by
    /// tapping this drive's line always gets a time on this drive.
    static func matchOnTrack(points: [BreadcrumbPoint],
                             start: GeoPoint,
                             end: GeoPoint,
                             tolerance: Double = defaultTolerance) -> SegmentPass? {
        if let pass = match(points: points, start: start, end: end, tolerance: tolerance) {
            return pass
        }
        guard let s = snap(start, to: points, maxDistance: tolerance),
              let e = snap(end, to: points, maxDistance: tolerance),
              e.distanceAlong > s.distanceAlong + 5,
              e.elapsed > s.elapsed else { return nil }
        return SegmentPass(startElapsed: s.elapsed, endElapsed: e.elapsed,
                           distanceMeters: max(0, e.distanceAlong - s.distanceAlong),
                           startPoint: s.point, endPoint: e.point)
    }

    /// Rank every drive that passes this stretch, fastest first.
    static func rankings(start: GeoPoint,
                         end: GeoPoint,
                         drives: [(id: UUID, routeName: String, departure: Date, points: [BreadcrumbPoint])],
                         tolerance: Double = defaultTolerance) -> [SegmentRanking] {
        var result: [SegmentRanking] = []
        for drive in drives {
            guard let pass = matchOnTrack(points: drive.points, start: start, end: end, tolerance: tolerance) else { continue }
            result.append(SegmentRanking(driveID: drive.id,
                                         routeName: drive.routeName,
                                         departure: drive.departure,
                                         duration: pass.duration,
                                         distanceMeters: pass.distanceMeters,
                                         averageSpeedMps: pass.averageSpeedMps))
        }
        return result.sorted { $0.duration < $1.duration }
    }
}
