import Foundation

struct PredictionConfig {
    /// Standard deviation of the Gaussian kernel over time-of-day, in minutes.
    var bandwidthMinutes: Double = 25
    /// Weight multiplier applied when a past drive was on the same weekday as the query.
    var sameWeekdayMultiplier: Double = 2.5
    /// If the total kernel weight is below this, fall back to a plain mean of same-day-type drives.
    var minimumTotalWeight: Double = 0.05
    /// How far ahead (minutes) to look when searching for a later departure.
    var horizonMinutes: Int = 60
    /// Arrival may be this many seconds later than "leave now" and still count as "about the same".
    var arrivalToleranceSeconds: TimeInterval = 0
}

struct DurationPrediction: Equatable {
    /// Kernel-weighted mean duration in seconds.
    var duration: TimeInterval
    /// Kernel-weighted standard deviation in seconds.
    var spread: TimeInterval
    /// Number of past drives of the same day type that were considered.
    var sampleCount: Int
    /// Sum of kernel weights (roughly "how many drives are really close in time").
    var totalWeight: Double
    /// True when no drive was near that time of day and we fell back to a plain average.
    var isLowConfidence: Bool
}

struct TimelinePoint: Identifiable, Equatable {
    var id: Int { minutesFromNow }
    let minutesFromNow: Int
    let departure: Date
    let arrival: Date
    let duration: TimeInterval
}

struct LeaveAdvice: Equatable {
    /// Wait this many minutes before leaving.
    let minutesFromNow: Int
    let departure: Date
    /// Predicted arrival if you leave at `departure`.
    let arrival: Date
    /// Predicted arrival if you leave right now.
    let arrivalIfLeaveNow: Date
    let predictedDuration: TimeInterval
}

/// Kernel-weighted duration predictor.
///
/// For a query departure time we look at every past drive of the same day type
/// (weekday / weekend), weight it with a Gaussian over the circular distance between
/// time-of-day values, and multiply the weight when the weekday matches exactly.
struct PredictionEngine {
    private struct Sample {
        let minuteOfDay: Double
        let weekday: Int
        let duration: TimeInterval
        let dayType: DayType
    }

    let config: PredictionConfig
    let calendar: Calendar
    private let samples: [Sample]

    init(drives: [DriveRecord], calendar: Calendar = .current, config: PredictionConfig = PredictionConfig()) {
        self.config = config
        self.calendar = calendar
        self.samples = DriveRecord.countable(drives).filter { $0.duration > 0 }.map { d in
            Sample(
                minuteOfDay: TimeUtils.minuteOfDay(d.departure, calendar: calendar),
                weekday: calendar.component(.weekday, from: d.departure),
                duration: d.duration,
                dayType: DayType.of(d.departure, calendar: calendar)
            )
        }
    }

    /// Gaussian kernel over circular time-of-day distance (minutes).
    static func kernel(deltaMinutes: Double, bandwidth: Double) -> Double {
        var d = abs(deltaMinutes)
        if d > 720 { d = 1440 - d }
        let z = d / max(bandwidth, 0.001)
        return exp(-0.5 * z * z)
    }

    /// Predicted drive duration if leaving at `date`, or nil with no usable history.
    func predictDuration(departingAt date: Date) -> DurationPrediction? {
        let type = DayType.of(date, calendar: calendar)
        let weekday = calendar.component(.weekday, from: date)
        let t = TimeUtils.minuteOfDay(date, calendar: calendar)

        let pool = samples.filter { $0.dayType == type }
        guard !pool.isEmpty else { return nil }

        var sumW = 0.0
        var sumWX = 0.0
        var weighted: [(w: Double, x: Double)] = []
        weighted.reserveCapacity(pool.count)
        for s in pool {
            var w = PredictionEngine.kernel(deltaMinutes: s.minuteOfDay - t, bandwidth: config.bandwidthMinutes)
            if s.weekday == weekday { w *= config.sameWeekdayMultiplier }
            sumW += w
            sumWX += w * s.duration
            weighted.append((w, s.duration))
        }

        if sumW < config.minimumTotalWeight {
            let mean = pool.reduce(0.0) { $0 + $1.duration } / Double(pool.count)
            let variance = pool.reduce(0.0) { $0 + ($1.duration - mean) * ($1.duration - mean) } / Double(pool.count)
            return DurationPrediction(duration: mean, spread: variance.squareRoot(),
                                      sampleCount: pool.count, totalWeight: sumW, isLowConfidence: true)
        }

        let mean = sumWX / sumW
        var varNum = 0.0
        for item in weighted {
            varNum += item.w * (item.x - mean) * (item.x - mean)
        }
        let spread = (varNum / sumW).squareRoot()
        return DurationPrediction(duration: mean, spread: spread, sampleCount: pool.count,
                                  totalWeight: sumW, isLowConfidence: false)
    }

    /// Predicted arrival for every departure minute from now to now + horizon.
    func timeline(from now: Date) -> [TimelinePoint] {
        var result: [TimelinePoint] = []
        for m in 0...max(0, config.horizonMinutes) {
            let dep = now.addingTimeInterval(Double(m) * 60)
            guard let p = predictDuration(departingAt: dep) else { return [] }
            result.append(TimelinePoint(minutesFromNow: m, departure: dep,
                                        arrival: dep.addingTimeInterval(p.duration), duration: p.duration))
        }
        return result
    }

    /// The latest departure within the horizon whose predicted arrival is no later than
    /// the arrival you would get by leaving now (plus tolerance). Nil if waiting never
    /// gets you there that early.
    func leaveLaterAdvice(from now: Date) -> LeaveAdvice? {
        let points = timeline(from: now)
        guard let first = points.first else { return nil }
        let limit = first.arrival.addingTimeInterval(config.arrivalToleranceSeconds)
        guard let hit = points.dropFirst().last(where: { $0.arrival <= limit }) else { return nil }
        return LeaveAdvice(minutesFromNow: hit.minutesFromNow, departure: hit.departure,
                           arrival: hit.arrival, arrivalIfLeaveNow: first.arrival,
                           predictedDuration: hit.duration)
    }
}
