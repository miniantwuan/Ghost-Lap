import Foundation

/// History list order. Persisted as `@AppStorage(HistorySort.storageKey)`, default newest first.
/// The ghost badge is computed separately (`RouteStats.bestID`) and does not follow this order.
/// Pure Foundation, unit tested.
enum HistorySort: String, CaseIterable, Identifiable {
    case newest
    case oldest
    case fastest
    case slowest
    /// Earliest leave time of day first (6:00 before 17:00), regardless of the date.
    case departureTime

    var id: String { rawValue }

    static let storageKey = "ghostlane.historySort"

    var title: String {
        switch self {
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .fastest: return "Fastest"
        case .slowest: return "Slowest"
        case .departureTime: return "Departure time"
        }
    }

    /// Seconds from midnight in `calendar` (0...86400). Used for `.departureTime`.
    static func secondsOfDay(_ date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (c.hour ?? 0) * 3_600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
    }

    /// Stable order. Ties: for newest/oldest, the shorter duration first, then a stable index;
    /// for fastest/slowest and departure time, the newer departure first.
    func sorted<T>(_ items: [T], departure: (T) -> Date, duration: (T) -> TimeInterval,
                   calendar: Calendar = .current) -> [T] {
        let indexed = Array(items.enumerated())
        let result: [(offset: Int, element: T)]
        switch self {
        case .newest:
            result = indexed.sorted { a, b in
                let da = departure(a.element), db = departure(b.element)
                if da != db { return da > db }
                let ta = duration(a.element), tb = duration(b.element)
                if ta != tb { return ta < tb }
                return a.offset < b.offset
            }
        case .oldest:
            result = indexed.sorted { a, b in
                let da = departure(a.element), db = departure(b.element)
                if da != db { return da < db }
                let ta = duration(a.element), tb = duration(b.element)
                if ta != tb { return ta < tb }
                return a.offset < b.offset
            }
        case .fastest:
            result = indexed.sorted { a, b in
                let ta = duration(a.element), tb = duration(b.element)
                if ta != tb { return ta < tb }
                let da = departure(a.element), db = departure(b.element)
                if da != db { return da > db }
                return a.offset < b.offset
            }
        case .slowest:
            result = indexed.sorted { a, b in
                let ta = duration(a.element), tb = duration(b.element)
                if ta != tb { return ta > tb }
                let da = departure(a.element), db = departure(b.element)
                if da != db { return da > db }
                return a.offset < b.offset
            }
        case .departureTime:
            result = indexed.sorted { a, b in
                let sa = Self.secondsOfDay(departure(a.element), calendar: calendar)
                let sb = Self.secondsOfDay(departure(b.element), calendar: calendar)
                if sa != sb { return sa < sb }
                let da = departure(a.element), db = departure(b.element)
                if da != db { return da > db }
                return a.offset < b.offset
            }
        }
        return result.map(\.element)
    }
}
