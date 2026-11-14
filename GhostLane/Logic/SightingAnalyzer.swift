import Foundation

struct SightingRecord: Hashable, Identifiable {
    let id: UUID
    let location: GeoPoint
    let timestamp: Date
    let tag: MarkerTag
    let isPinned: Bool

    init(id: UUID = UUID(), location: GeoPoint, timestamp: Date,
         tag: MarkerTag = .police, isPinned: Bool = false) {
        self.id = id
        self.location = location
        self.timestamp = timestamp
        self.tag = tag
        self.isPinned = isPinned
    }
}

struct SightingCluster: Identifiable, Hashable {
    /// Stable-ish key derived from the rounded centroid, e.g. "40.7123,-74.0011".
    var id: String {
        String(format: "%.3f,%.3f", center.latitude, center.longitude)
    }
    let center: GeoPoint
    let sightings: [SightingRecord]
    var count: Int { sightings.count }
}

struct SightingPattern: Identifiable, Hashable {
    var id: String { "\(clusterID)#\(weekday)#\(tag.storageRaw)#\(tag.customLabel ?? "")" }
    let clusterID: String
    let center: GeoPoint
    /// The tag this pattern was computed from. Mixed tags at one spot are not one pattern.
    var tag: MarkerTag = .police
    /// Calendar weekday, 1 = Sunday ... 7 = Saturday.
    let weekday: Int
    /// Number of the considered past occurrences of this weekday with a report in the time window.
    let hits: Int
    /// Number of past occurrences of this weekday that were considered (e.g. the last 4 Tuesdays).
    let outOf: Int
    /// Time window (minute of day) containing the reports.
    let windowStartMinute: Double
    let windowEndMinute: Double
    /// Total reports in this cluster (all days).
    let totalReports: Int
    /// IDs of every report in this cluster (all days), so a view can find the markers a pattern covers.
    var memberIDs: [UUID] = []
}

struct PatternWarning: Identifiable, Hashable {
    var id: String { pattern.id }
    let pattern: SightingPattern
    /// Distance from the driver to the cluster center in meters.
    let distanceMeters: Double
}

/// Clusters the user's own police reports by location (~300 m) and finds
/// recurring weekday/time-of-day patterns. Uses only the user's data.
struct SightingAnalyzer {
    var clusterRadiusMeters: Double = 300
    /// How many past occurrences of a weekday to look at ("the last 4 Tuesdays").
    var lookbackOccurrences: Int = 4
    /// Minimum number of those occurrences with a report to call it a pattern.
    var minimumHits: Int = 2
    /// Width of the "usual" time window, minutes.
    var windowMinutes: Double = 60
    var calendar: Calendar = .current

    // MARK: Clustering

    /// Greedy leader clustering with centroid updates, followed by reassignment passes.
    func cluster(_ sightings: [SightingRecord]) -> [SightingCluster] {
        guard !sightings.isEmpty else { return [] }
        let sorted = sightings.sorted { $0.timestamp < $1.timestamp }

        var centers: [GeoPoint] = []
        var members: [[SightingRecord]] = []

        for s in sorted {
            var bestIdx: Int?
            var bestDist = Double.infinity
            for (i, c) in centers.enumerated() {
                let d = c.distance(to: s.location)
                if d <= clusterRadiusMeters && d < bestDist {
                    bestDist = d
                    bestIdx = i
                }
            }
            if let i = bestIdx {
                members[i].append(s)
                if let c = GeoPoint.centroid(of: members[i].map { $0.location }) {
                    centers[i] = c
                }
            } else {
                centers.append(s.location)
                members.append([s])
            }
        }

        // Two refinement passes: reassign every sighting to its nearest centroid.
        for _ in 0..<2 {
            var newMembers = Array(repeating: [SightingRecord](), count: centers.count)
            for s in sorted {
                var bestIdx = 0
                var bestDist = Double.infinity
                for (i, c) in centers.enumerated() {
                    let d = c.distance(to: s.location)
                    if d < bestDist {
                        bestDist = d
                        bestIdx = i
                    }
                }
                newMembers[bestIdx].append(s)
            }
            var keptCenters: [GeoPoint] = []
            var keptMembers: [[SightingRecord]] = []
            for m in newMembers where !m.isEmpty {
                if let c = GeoPoint.centroid(of: m.map { $0.location }) {
                    keptCenters.append(c)
                    keptMembers.append(m)
                }
            }
            centers = keptCenters
            members = keptMembers
        }

        return zip(centers, members)
            .map { SightingCluster(center: $0, sightings: $1) }
            .sorted { $0.count > $1.count }
    }

    // MARK: Patterns

    /// Start-of-day dates of the last `count` occurrences of `weekday`, strictly before today.
    func pastOccurrences(of weekday: Int, count: Int, before now: Date) -> [Date] {
        var result: [Date] = []
        let today = calendar.startOfDay(for: now)
        var day = today
        var guardCounter = 0
        while result.count < count && guardCounter < 7 * count + 14 {
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
            if calendar.component(.weekday, from: day) == weekday {
                result.append(day)
            }
            guardCounter += 1
        }
        return result
    }

    func patterns(for sightings: [SightingRecord], now: Date) -> [SightingPattern] {
        var output: [SightingPattern] = []
        let byTag = Dictionary(grouping: sightings, by: { $0.tag })
        for (tag, rows) in byTag {
            output.append(contentsOf: patternsForSameTag(rows, now: now, tag: tag))
        }
        return output.sorted {
            if $0.hits != $1.hits { return $0.hits > $1.hits }
            return $0.totalReports > $1.totalReports
        }
    }

    private func patternsForSameTag(_ sightings: [SightingRecord], now: Date, tag: MarkerTag) -> [SightingPattern] {
        var output: [SightingPattern] = []
        for cluster in self.cluster(sightings) {
            for weekday in 1...7 {
                let days = pastOccurrences(of: weekday, count: lookbackOccurrences, before: now)
                guard !days.isEmpty else { continue }
                let daySet = Set(days)

                // (day, minuteOfDay) for this cluster's reports on those days.
                var points: [(day: Date, minute: Double)] = []
                for s in cluster.sightings {
                    let d = calendar.startOfDay(for: s.timestamp)
                    if daySet.contains(d) {
                        points.append((d, TimeUtils.minuteOfDay(s.timestamp, calendar: calendar)))
                    }
                }
                guard !points.isEmpty else { continue }

                // Slide a window starting at each report; keep the one covering the most distinct days.
                var bestDays = 0
                var bestTotal = 0
                var bestMin = 0.0
                var bestMax = 0.0
                for anchor in points {
                    let inWindow = points.filter { $0.minute >= anchor.minute && $0.minute <= anchor.minute + windowMinutes }
                    let distinctDays = Set(inWindow.map { $0.day }).count
                    if distinctDays > bestDays || (distinctDays == bestDays && inWindow.count > bestTotal) {
                        bestDays = distinctDays
                        bestTotal = inWindow.count
                        bestMin = inWindow.map { $0.minute }.min() ?? anchor.minute
                        bestMax = inWindow.map { $0.minute }.max() ?? anchor.minute
                    }
                }

                guard bestDays >= minimumHits else { continue }
                output.append(SightingPattern(
                    clusterID: cluster.id, center: cluster.center, tag: tag, weekday: weekday,
                    hits: bestDays, outOf: days.count,
                    windowStartMinute: bestMin, windowEndMinute: bestMax,
                    totalReports: cluster.count,
                    memberIDs: cluster.sightings.map(\.id)))
            }
        }
        return output
    }

    // MARK: Matching

    /// Minutes before a pattern's usual window opens that it already counts as active (warnings and the live map).
    static let warningLeadMinutes: Double = 20
    /// Minutes after a pattern's usual window closes that it still counts as active.
    static let warningTrailMinutes: Double = 15

    /// The one weekday/time-window test shared by spoken warnings and the live Drive map:
    /// `date` falls on the pattern's weekday, between window start − lead and window end + trail.
    static func isActive(_ pattern: SightingPattern,
                         at date: Date,
                         calendar: Calendar,
                         leadMinutes: Double = warningLeadMinutes,
                         trailMinutes: Double = warningTrailMinutes) -> Bool {
        guard calendar.component(.weekday, from: date) == pattern.weekday else { return false }
        let minute = TimeUtils.minuteOfDay(date, calendar: calendar)
        return minute >= pattern.windowStartMinute - leadMinutes
            && minute <= pattern.windowEndMinute + trailMinutes
    }

    /// Patterns that apply to the current weekday/time and are within `warnDistance` of `location`.
    /// `leadMinutes` warns slightly before the usual window opens; `trailMinutes` keeps it active a bit after.
    func warnings(for patterns: [SightingPattern],
                  near location: GeoPoint,
                  at date: Date,
                  warnDistance: Double = 3000,
                  leadMinutes: Double = SightingAnalyzer.warningLeadMinutes,
                  trailMinutes: Double = SightingAnalyzer.warningTrailMinutes) -> [PatternWarning] {
        var out: [PatternWarning] = []
        for p in patterns {
            guard Self.isActive(p, at: date, calendar: calendar,
                                leadMinutes: leadMinutes, trailMinutes: trailMinutes) else { continue }
            let d = p.center.distance(to: location)
            if d <= warnDistance {
                out.append(PatternWarning(pattern: p, distanceMeters: d))
            }
        }
        return out.sorted { $0.distanceMeters < $1.distanceMeters }
    }

    // MARK: Text

    /// "Reported near here on 3 of the last 4 Tuesdays, usually 7:00 AM – 8:00 AM."
    func summary(for pattern: SightingPattern, nearHere: Bool = true) -> String {
        let name = weekdayName(pattern.weekday)
        let place = nearHere ? "near here" : "in this area"
        let (start, end) = displayWindow(pattern)
        return "Reported \(place) on \(pattern.hits) of the last \(pattern.outOf) \(name)s, usually \(TimeUtils.clockString(minuteOfDay: start)) – \(TimeUtils.clockString(minuteOfDay: end))."
    }

    /// Glance version for the Drive tab while driving: "3 of last 4 Tue".
    func shortSummary(for pattern: SightingPattern) -> String {
        "\(pattern.hits) of last \(pattern.outOf) \(weekdayName(pattern.weekday).prefix(3))"
    }

    private static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    func weekdayName(_ weekday: Int) -> String {
        let idx = max(1, min(7, weekday)) - 1
        return SightingAnalyzer.weekdayNames[idx]
    }

    /// Window rounded outward to 15-minute marks and at least 30 minutes wide.
    func displayWindow(_ pattern: SightingPattern) -> (Double, Double) {
        var start = (pattern.windowStartMinute / 15).rounded(.down) * 15
        var end = (pattern.windowEndMinute / 15).rounded(.up) * 15
        if end - start < 30 { end = start + 30 }
        start = max(0, start)
        end = min(1440, end)
        return (start, end)
    }
}
