import Foundation

/// Value-type snapshot of a recorded drive. The SwiftData `Drive` model converts
/// to this so the logic layer never touches the database.
struct DriveRecord: Hashable, Identifiable {
    let id: UUID
    let departure: Date
    let duration: TimeInterval
    /// False for a run that had a pause (app left the screen). It still counts as a drive, but can never be the best or the ghost.
    let ghostEligible: Bool

    /// THE shared filter: only clean runs (never paused) feed predictions, averages, best, worst and the ghost.
    static func countable(_ drives: [DriveRecord]) -> [DriveRecord] {
        drives.filter { $0.ghostEligible }
    }

    init(id: UUID = UUID(), departure: Date, duration: TimeInterval, ghostEligible: Bool = true) {
        self.id = id
        self.departure = departure
        self.duration = duration
        self.ghostEligible = ghostEligible
    }
}

struct RouteStats: Equatable {
    /// Number of clean runs counted (paused runs are excluded everywhere).
    let count: Int
    /// Paused runs that were left out of every number below.
    let excludedCount: Int
    let best: TimeInterval
    let average: TimeInterval
    let worst: TimeInterval
    let bestID: UUID
    let worstID: UUID

    init?(drives: [DriveRecord]) {
        let eligible = DriveRecord.countable(drives)
        guard let best = eligible.min(by: { $0.duration < $1.duration }),
              let worst = eligible.max(by: { $0.duration < $1.duration }) else { return nil }
        self.count = eligible.count
        self.excludedCount = drives.count - eligible.count
        self.best = best.duration
        self.worst = worst.duration
        self.bestID = best.id
        self.worstID = worst.id
        self.average = eligible.reduce(0.0) { $0 + $1.duration } / Double(eligible.count)
    }

    /// Average duration per calendar weekday (1 = Sunday ... 7 = Saturday).
    static func averageByWeekday(_ drives: [DriveRecord], calendar: Calendar) -> [Int: TimeInterval] {
        var sums: [Int: (total: Double, n: Int)] = [:]
        for d in DriveRecord.countable(drives) {
            let wd = calendar.component(.weekday, from: d.departure)
            let cur = sums[wd] ?? (0, 0)
            sums[wd] = (cur.total + d.duration, cur.n + 1)
        }
        return sums.mapValues { $0.total / Double($0.n) }
    }
}
