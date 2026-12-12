import Foundation

/// In-progress "Make a segment" placement on a drive summary. Pure Foundation.
enum SegmentDraft: Equatable {
    case idle
    case placingStart
    case placingEnd(start: SegmentMatching.Snap)
    case naming(start: SegmentMatching.Snap, end: SegmentMatching.Snap, defaultName: String, highlight: [GeoPoint])

    /// Taps are accepted only while placing (not while the name alert is up, and not when idle).
    var isPlacing: Bool {
        switch self {
        case .placingStart, .placingEnd: return true
        case .idle, .naming: return false
        }
    }

    /// A segment is already being made (placing or naming).
    var isActive: Bool {
        if case .idle = self { return false }
        return true
    }

    var startPin: GeoPoint? {
        switch self {
        case .placingEnd(let start), .naming(let start, _, _, _): return start.point
        default: return nil
        }
    }

    var endPin: GeoPoint? {
        switch self {
        case .naming(_, let end, _, _): return end.point
        default: return nil
        }
    }

    var highlight: [GeoPoint] {
        switch self {
        case .naming(_, _, _, let path): return path
        default: return []
        }
    }

    /// One-line hint shown while placing. Nil when idle or naming.
    var hint: String? {
        switch self {
        case .placingStart, .placingEnd:
            return SegmentCopy.placementHint
        default:
            return nil
        }
    }
}

enum SegmentTapOutcome: Equatable {
    /// A second gesture arrived too soon after the last one — one tap means one pin.
    case ignoredDebounced
    /// The tap was not close enough to the drive's line to snap.
    case ignoredOffTrack
    /// The two pins are too close along the path (or not in a forward order of at least the minimum).
    case ignoredTooClose
    /// No placement in progress, or already naming.
    case ignoredBusy
    case startSet
    case endSet
}

/// Shared copy for the Segments list, empty state, and placement hint.
enum SegmentCopy {
    static func explanation(for mode: ActivityMode) -> String { SessionNoun.segmentIntro(mode) }
    static let placementHint = "Tap where the segment starts, then where it ends."
    static func offTrack(for mode: ActivityMode) -> String { SessionNoun.pinOnLine(mode) }
    static let tooClose = "Tap farther along the path for the end."
}

/// Tap-to-pin state machine and debounce for making a segment. Pure Foundation.
enum SegmentPlacement {
    /// Ignore a second tap inside this window so a repeated gesture cannot drop two pins.
    static let debounceInterval: TimeInterval = 0.4
    /// Same floor as `SegmentMatching.match`: the end must be after the start along the path.
    static let minimumLengthMeters: Double = 5

    /// Enter placement. One segment-in-progress at a time: an already-active draft is left as is.
    static func begin(_ draft: SegmentDraft) -> SegmentDraft {
        draft.isActive ? draft : .placingStart
    }

    static func cancel(_ draft: SegmentDraft) -> SegmentDraft { .idle }

    /// Apply one tap. `lastTapAt` is the time of the last *considered* tap (accepted or rejected
    /// except busy); a later tap inside `debounceInterval` is ignored and does not change the draft.
    static func handleTap(at raw: GeoPoint,
                          on points: [BreadcrumbPoint],
                          draft: SegmentDraft,
                          lastTapAt: Date?,
                          now: Date,
                          existingNames: [String]) -> (draft: SegmentDraft, lastTapAt: Date, outcome: SegmentTapOutcome) {
        if let last = lastTapAt, now.timeIntervalSince(last) < debounceInterval, now >= last {
            return (draft, last, .ignoredDebounced)
        }
        switch draft {
        case .idle, .naming:
            return (draft, lastTapAt ?? now, .ignoredBusy)
        case .placingStart:
            guard let snap = SegmentMatching.snap(raw, to: points) else {
                return (draft, now, .ignoredOffTrack)
            }
            return (.placingEnd(start: snap), now, .startSet)
        case .placingEnd(let first):
            guard let snap = SegmentMatching.snap(raw, to: points) else {
                return (draft, now, .ignoredOffTrack)
            }
            // Save in along-track order so the source drive always matches (start then end).
            let earlier = snap.distanceAlong < first.distanceAlong ? snap : first
            let later = snap.distanceAlong < first.distanceAlong ? first : snap
            guard later.distanceAlong > earlier.distanceAlong + minimumLengthMeters,
                  later.elapsed > earlier.elapsed else {
                return (draft, now, .ignoredTooClose)
            }
            let highlight = highlightedPath(points: points, from: earlier, to: later)
            let name = SegmentMatching.nextSegmentName(existing: existingNames)
            return (.naming(start: earlier, end: later, defaultName: name, highlight: highlight), now, .endSet)
        }
    }

    /// Track points from the start snap to the end snap, inclusive, for the highlight polyline.
    static func highlightedPath(points: [BreadcrumbPoint],
                                from start: SegmentMatching.Snap,
                                to end: SegmentMatching.Snap) -> [GeoPoint] {
        var result: [GeoPoint] = [start.point]
        var along = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let step = a.geo.distance(to: b.geo)
            let next = along + step
            if next > start.distanceAlong + 0.5 && next < end.distanceAlong - 0.5 {
                result.append(b.geo)
            }
            along = next
        }
        if result.last.map({ $0.distance(to: end.point) > 1 }) ?? true {
            result.append(end.point)
        }
        return result
    }
}

/// One-time, idempotent cleanup of exact-duplicate saved segments.
enum SegmentDeduping {
    /// Start and end must both be within this many meters of an earlier segment's start and end.
    static let radius: Double = 30

    struct Record: Equatable {
        var id: UUID
        var start: GeoPoint
        var end: GeoPoint
        var createdAt: Date
        /// The user gave this segment its own name (not the automatic "Segment N"). Such a segment is never
        /// removed silently: two named segments at the same spot are both meant.
        var hasCustomName: Bool = false
    }

    /// True for a name the app picked ("Segment 3"), false for one the user typed.
    static func isAutomaticName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("Segment ") else { return false }
        let number = trimmed.dropFirst("Segment ".count)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }

    /// IDs of later exact duplicates to remove. Keeps the earliest `createdAt` (then by id), and never removes a
    /// segment the user named. Running again on the remaining set returns an empty list.
    static func idsToRemove(_ segments: [Record]) -> [UUID] {
        let sorted = segments.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var kept: [Record] = []
        var remove: [UUID] = []
        for segment in sorted {
            let isDuplicate = kept.contains { existing in
                existing.start.distance(to: segment.start) <= radius
                    && existing.end.distance(to: segment.end) <= radius
            }
            if isDuplicate && !segment.hasCustomName {
                remove.append(segment.id)
            } else {
                kept.append(segment)
            }
        }
        return remove
    }
}
