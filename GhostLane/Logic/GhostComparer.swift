import Foundation

/// Compares a live drive against the breadcrumb of a past ("ghost") drive.
/// Progress is matched by finding the nearest ghost sample ahead of the last match.
struct GhostComparer {
    let points: [BreadcrumbPoint]
    /// Max distance (m) between the live position and the ghost path to count as "on the ghost's route".
    var maxOffRouteMeters: Double = 400
    /// How many samples ahead of the cursor to search first.
    var searchWindow: Int = 200
    private(set) var cursor: Int = 0

    init(points: [BreadcrumbPoint]) {
        self.points = points
    }

    var totalDuration: TimeInterval? { points.last?.t }

    /// Ghost elapsed time (seconds since its start) at the position nearest `position`, or nil if off route.
    mutating func ghostElapsed(near position: GeoPoint) -> TimeInterval? {
        guard !points.isEmpty else { return nil }
        if let idx = nearestIndex(from: cursor, to: min(points.count - 1, cursor + searchWindow), position: position) {
            cursor = idx
            return points[idx].t
        }
        if let idx = nearestIndex(from: cursor, to: points.count - 1, position: position) {
            cursor = idx
            return points[idx].t
        }
        return nil
    }

    /// Positive = you are behind the ghost, negative = ahead.
    mutating func delta(elapsed: TimeInterval, position: GeoPoint) -> TimeInterval? {
        guard let g = ghostElapsed(near: position) else { return nil }
        return elapsed - g
    }

    private func nearestIndex(from lower: Int, to upper: Int, position: GeoPoint) -> Int? {
        guard lower <= upper else { return nil }
        var bestIdx = -1
        var bestDist = Double.infinity
        for i in lower...upper {
            let d = points[i].geo.distance(to: position)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        guard bestIdx >= 0, bestDist <= maxOffRouteMeters else { return nil }
        return bestIdx
    }
}
