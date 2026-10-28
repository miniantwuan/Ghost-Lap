import Foundation

/// Value-type snapshot of a recorded drive. The SwiftData `Drive` model converts
/// to this so the logic layer never touches the database.
struct DriveRecord: Hashable, Identifiable {
    let id: UUID
    let departure: Date
    let duration: TimeInterval

    init(id: UUID = UUID(), departure: Date, duration: TimeInterval) {
        self.id = id
        self.departure = departure
        self.duration = duration
    }
}

struct RouteStats: Equatable {
    let count: Int
    let best: TimeInterval
    let average: TimeInterval
    let worst: TimeInterval
    let bestID: UUID
    let worstID: UUID

    init?(drives: [DriveRecord]) {
        guard let best = drives.min(by: { $0.duration < $1.duration }),
              let worst = drives.max(by: { $0.duration < $1.duration }) else { return nil }
        self.count = drives.count
        self.best = best.duration
        self.worst = worst.duration
        self.bestID = best.id
        self.worstID = worst.id
        self.average = drives.reduce(0.0) { $0 + $1.duration } / Double(drives.count)
    }

    /// Average duration per calendar weekday (1 = Sunday ... 7 = Saturday).
    static func averageByWeekday(_ drives: [DriveRecord], calendar: Calendar) -> [Int: TimeInterval] {
        var sums: [Int: (total: Double, n: Int)] = [:]
        for d in drives {
            let wd = calendar.component(.weekday, from: d.departure)
            let cur = sums[wd] ?? (0, 0)
            sums[wd] = (cur.total + d.duration, cur.n + 1)
        }
        return sums.mapValues { $0.total / Double($0.n) }
    }
}
