import Foundation

/// Detect when a drive leaves a saved route's usual path, group those branches,
/// and compare time from the split to the rejoin against the other branch.
///
/// Pure Foundation. The usual path is the route's ghost (quickest counted run
/// that stayed on the main path). A branch is a sustained departure of about
/// 350 m from that path's 90 m corridor. Alternates never replace the ghost.
enum AlternateRoutes {
    /// Mid of the 80–100 m corridor around the usual path.
    static let corridorMeters: Double = 90
    /// Mid of the 300–400 m rule: shorter off-path stretches are not a branch.
    static let minBranchMeters: Double = 350
    /// Continuous on-path travel before a rejoin is confirmed (GPS hysteresis).
    static let minRejoinMeters: Double = 80
    /// In-order snap may look this far backward along the usual path.
    static let backwardSlackMeters: Double = 80
    /// Splits (and rejoins) this close along the usual path can be the same branch.
    static let splitMatchMeters: Double = 200
    /// Fraction of a drive's off-path samples that must sit in the prototype's corridor.
    static let followFraction: Double = 0.7
    /// Corridor used when matching a drive to an existing branch (top of 80–100 m).
    static let followCorridorMeters: Double = 100

    /// A confirmed departure from the usual path, with the split and rejoin along that path.
    struct Detection: Equatable {
        /// Meters along the usual path at the last on-path point before the branch.
        var splitMeters: Double
        /// Meters along the usual path at the first point back (or at the end B).
        var rejoinMeters: Double
        var splitPoint: GeoPoint
        var rejoinPoint: GeoPoint
        /// Drive-track distance at the split and at the rejoin.
        var splitDriveMeters: Double
        var rejoinDriveMeters: Double
        /// Drive-track distance spent off the usual path for this branch.
        var offPathDriveMeters: Double
    }

    /// The group this drive belongs to, plus the detection that produced it.
    struct Assignment: Equatable {
        var groupId: UUID
        var detection: Detection
    }

    /// A previously saved alternate, used to reuse a group id when a new drive follows the same branch.
    struct ExistingBranch: Equatable {
        var groupId: UUID
        var points: [BreadcrumbPoint]
    }

    /// One drive, reduced to the fields path summaries need. Pure Foundation (no SwiftData).
    struct PathDrive: Equatable {
        var id: UUID
        var duration: TimeInterval
        var ghostEligible: Bool
        var groupId: UUID?
        var splitMeters: Double?
        var rejoinMeters: Double?
    }

    /// Usual path or one alternate, with its best time and how many counted drives used it.
    struct PathSummary: Equatable, Identifiable {
        var id: String
        var groupId: UUID?
        var title: String
        var bestDuration: TimeInterval
        var driveCount: Int
        var bestID: UUID
        var splitMeters: Double?
        var rejoinMeters: Double?
    }

    /// Time from split to rejoin on this drive versus the best on the other branch.
    struct SplitComparison: Equatable {
        var thisDuration: TimeInterval
        var otherBest: TimeInterval
        /// This drive minus the other branch's best (negative = ahead).
        var delta: TimeInterval
        var copy: String
        var spoken: String
    }

    /// Counted usual-path runs only: used for the route's ghost, History Ghost/Average/Worst, and predictions.
    static func countsTowardGhost(eligible: Bool, groupId: UUID?) -> Bool {
        eligible && groupId == nil
    }

    /// Detect a branch of at least `minBranchMeters` off the usual path. Returns nil when the
    /// drive stays in the corridor, or when a departure is too short to count (GPS noise, a brief excursion).
    static func detect(drive: [BreadcrumbPoint], usual: [BreadcrumbPoint]) -> Detection? {
        guard usual.count >= 2, drive.count >= 2 else { return nil }
        let pathCum = cumulative(usual)
        var cursor = 0.0
        var driveMeters = 0.0
        var prev: GeoPoint?
        var lastOn: (driveMeters: Double, along: Double, point: GeoPoint)?
        var confirmedSplit: (driveMeters: Double, along: Double, point: GeoPoint)?
        var maybeOn: (driveMeters: Double, along: Double, point: GeoPoint)?
        var wasOnAfterStart = false

        for p in drive {
            if let prev {
                driveMeters += prev.distance(to: p.geo)
            }
            prev = p.geo
            guard let snap = snapForward(p.geo, path: usual, pathCum: pathCum, cursor: cursor) else {
                continue
            }
            let on = snap.distanceToTrack <= corridorMeters
            if on {
                cursor = max(cursor, snap.distanceAlong)
            }

            if confirmedSplit == nil {
                if on {
                    lastOn = (driveMeters, snap.distanceAlong, p.geo)
                    wasOnAfterStart = true
                } else if wasOnAfterStart, let last = lastOn {
                    if driveMeters - last.driveMeters >= minBranchMeters {
                        confirmedSplit = last
                        maybeOn = nil
                    }
                }
            } else {
                if on {
                    if maybeOn == nil {
                        maybeOn = (driveMeters, snap.distanceAlong, p.geo)
                    }
                    if let start = maybeOn, driveMeters - start.driveMeters >= minRejoinMeters {
                        return makeDetection(split: confirmedSplit!, rejoin: start, driveMeters: driveMeters)
                    }
                } else {
                    maybeOn = nil
                }
            }
        }

        guard let split = confirmedSplit else { return nil }
        if let rejoin = maybeOn {
            // Ended while coming back — treat the first point back as the rejoin, even if
            // the on-path tail is shorter than the hysteresis (typical at the end B).
            return makeDetection(split: split, rejoin: rejoin, driveMeters: driveMeters)
        }
        // Never came back: the rejoin is the end B of the usual path.
        let endAlong = pathCum.last ?? 0
        let endPoint = usual.last!.geo
        return makeDetection(split: split,
                             rejoin: (driveMeters, endAlong, endPoint),
                             driveMeters: driveMeters)
    }

    /// Assign this drive to an existing alternate group if it follows that branch; otherwise start a new group.
    static func assignment(drive: [BreadcrumbPoint],
                           usual: [BreadcrumbPoint],
                           existing: [ExistingBranch]) -> Assignment? {
        guard let detection = detect(drive: drive, usual: usual) else { return nil }
        for branch in existing {
            if followsBranch(drive: drive, prototype: branch.points, detection: detection, usual: usual) {
                return Assignment(groupId: branch.groupId, detection: detection)
            }
        }
        return Assignment(groupId: UUID(), detection: detection)
    }

    /// True when `drive` takes the same turn as `prototype` (nearby split/rejoin, off-path samples in corridor).
    static func followsBranch(drive: [BreadcrumbPoint],
                              prototype: [BreadcrumbPoint],
                              detection: Detection,
                              usual: [BreadcrumbPoint]) -> Bool {
        guard let proto = detect(drive: prototype, usual: usual) else { return false }
        if abs(detection.splitMeters - proto.splitMeters) > splitMatchMeters { return false }
        if abs(detection.rejoinMeters - proto.rejoinMeters) > splitMatchMeters { return false }

        let protoOff = portion(prototype, from: proto.splitDriveMeters, to: proto.rejoinDriveMeters)
        let driveOff = portion(drive, from: detection.splitDriveMeters, to: detection.rejoinDriveMeters)
        guard protoOff.count >= 2, driveOff.count >= 3 else { return false }

        var hits = 0
        var total = 0
        for p in driveOff {
            total += 1
            if SegmentMatching.snap(p.geo, to: protoOff, maxDistance: followCorridorMeters) != nil {
                hits += 1
            }
        }
        return Double(hits) / Double(total) >= followFraction
    }

    /// Usual path first, then each alternate numbered in split-point order. Counted (eligible) drives only.
    static func pathSummaries(_ drives: [PathDrive]) -> [PathSummary] {
        let counted = drives.filter { $0.ghostEligible }
        let usual = counted.filter { $0.groupId == nil }
        var groups: [UUID: [PathDrive]] = [:]
        for d in counted {
            if let g = d.groupId {
                groups[g, default: []].append(d)
            }
        }
        var result: [PathSummary] = []
        if let best = usual.min(by: { $0.duration < $1.duration }) {
            result.append(PathSummary(id: "usual",
                                      groupId: nil,
                                      title: "Usual path",
                                      bestDuration: best.duration,
                                      driveCount: usual.count,
                                      bestID: best.id,
                                      splitMeters: nil,
                                      rejoinMeters: nil))
        }
        let ordered = groups.keys.sorted { a, b in
            let sa = groups[a]!.compactMap(\.splitMeters).min() ?? .greatestFiniteMagnitude
            let sb = groups[b]!.compactMap(\.splitMeters).min() ?? .greatestFiniteMagnitude
            if sa != sb { return sa < sb }
            return a.uuidString < b.uuidString
        }
        for (i, g) in ordered.enumerated() {
            let list = groups[g]!
            guard let best = list.min(by: { $0.duration < $1.duration }) else { continue }
            result.append(PathSummary(id: g.uuidString,
                                      groupId: g,
                                      title: "Alternate \(i + 1)",
                                      bestDuration: best.duration,
                                      driveCount: list.count,
                                      bestID: best.id,
                                      splitMeters: list.compactMap(\.splitMeters).min(),
                                      rejoinMeters: list.compactMap(\.rejoinMeters).max()))
        }
        return result
    }

    /// Elapsed time on `points` from the split pin to the rejoin pin, or nil if either does not snap.
    static func branchElapsed(points: [BreadcrumbPoint],
                              split: GeoPoint,
                              rejoin: GeoPoint,
                              maxDistance: Double = SegmentMatching.snapMaxDistance) -> TimeInterval? {
        guard let a = SegmentMatching.snap(split, to: points, maxDistance: maxDistance),
              let b = SegmentMatching.snap(rejoin, to: points, maxDistance: maxDistance),
              b.elapsed >= a.elapsed else { return nil }
        return b.elapsed - a.elapsed
    }

    /// Best (shortest) split-to-rejoin time among `otherDrives`.
    static func otherBranchBest(split: GeoPoint,
                                rejoin: GeoPoint,
                                otherDrives: [[BreadcrumbPoint]]) -> TimeInterval? {
        let times = otherDrives.compactMap { branchElapsed(points: $0, split: split, rejoin: rejoin) }
        return times.min()
    }

    /// Compare this drive's split-to-rejoin time with the other branch's best. Nil if either cannot be timed.
    static func comparison(thisPoints: [BreadcrumbPoint],
                           split: GeoPoint,
                           rejoin: GeoPoint,
                           otherDrives: [[BreadcrumbPoint]]) -> SplitComparison? {
        guard let thisDuration = branchElapsed(points: thisPoints, split: split, rejoin: rejoin),
              let otherBest = otherBranchBest(split: split, rejoin: rejoin, otherDrives: otherDrives) else {
            return nil
        }
        let delta = thisDuration - otherBest
        let text = comparisonCopy(delta: delta)
        return SplitComparison(thisDuration: thisDuration,
                               otherBest: otherBest,
                               delta: delta,
                               copy: text.copy,
                               spoken: text.spoken)
    }

    /// "Beat your best by 0:12" / "0:12 behind your best" / "Even with your best". Never says "race" or mph.
    static func comparisonCopy(delta: TimeInterval) -> (copy: String, spoken: String) {
        let clock = unsignedClock(abs(delta))
        switch GhostDeltaStyle.state(delta) {
        case .ahead:
            let copy = "Beat your best by \(clock)"
            return (copy, copy)
        case .even:
            return ("Even with your best", "Even with your best")
        case .behind:
            let copy = "\(clock) behind your best"
            return (copy, copy)
        }
    }

    /// Point on `path` at `meters` along it (clamped to the ends).
    static func point(along path: [BreadcrumbPoint], at meters: Double) -> GeoPoint? {
        guard let first = path.first else { return nil }
        if meters <= 0 { return first.geo }
        var acc = 0.0
        for (a, b) in zip(path, path.dropFirst()) {
            let step = a.geo.distance(to: b.geo)
            if acc + step >= meters {
                let fraction = step > 0 ? (meters - acc) / step : 0
                let t = min(1, max(0, fraction))
                return GeoPoint(latitude: a.lat + (b.lat - a.lat) * t,
                                longitude: a.lon + (b.lon - a.lon) * t)
            }
            acc += step
        }
        return path.last?.geo
    }

    // MARK: - Internals

    static func unsignedClock(_ seconds: TimeInterval) -> String {
        let total = Int(abs(seconds).rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    private static func makeDetection(
        split: (driveMeters: Double, along: Double, point: GeoPoint),
        rejoin: (driveMeters: Double, along: Double, point: GeoPoint),
        driveMeters: Double
    ) -> Detection {
        Detection(splitMeters: split.along,
                  rejoinMeters: rejoin.along,
                  splitPoint: split.point,
                  rejoinPoint: rejoin.point,
                  splitDriveMeters: split.driveMeters,
                  rejoinDriveMeters: rejoin.driveMeters,
                  offPathDriveMeters: max(0, rejoin.driveMeters - split.driveMeters))
    }

    private static func cumulative(_ points: [BreadcrumbPoint]) -> [Double] {
        var c = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            c.append(c.last! + a.geo.distance(to: b.geo))
        }
        return c
    }

    /// Closest point on the remaining usual path, preferring forward progress with a little backward slack.
    private static func snapForward(_ point: GeoPoint,
                                    path: [BreadcrumbPoint],
                                    pathCum: [Double],
                                    cursor: Double) -> SegmentMatching.Snap? {
        let startCum = max(0, cursor - backwardSlackMeters)
        var i = 0
        while i + 1 < pathCum.count && pathCum[i + 1] < startCum {
            i += 1
        }
        let slice = Array(path[i...])
        guard let snap = SegmentMatching.snap(point, to: slice, maxDistance: .greatestFiniteMagnitude) else {
            return nil
        }
        return SegmentMatching.Snap(point: snap.point,
                                    distanceAlong: pathCum[i] + snap.distanceAlong,
                                    elapsed: snap.elapsed,
                                    distanceToTrack: snap.distanceToTrack)
    }

    /// Breadcrumbs whose cumulative drive distance is between `from` and `to` (inclusive, with a small pad).
    private static func portion(_ points: [BreadcrumbPoint], from: Double, to: Double) -> [BreadcrumbPoint] {
        var acc = 0.0
        var prev: GeoPoint?
        var out: [BreadcrumbPoint] = []
        let lo = from - 20
        let hi = to + 20
        for p in points {
            if let prev {
                acc += prev.distance(to: p.geo)
            }
            prev = p.geo
            if acc >= lo && acc <= hi {
                out.append(p)
            }
        }
        return out
    }
}
