import Foundation

/// Per-drive GPS quality from the stored breadcrumbs (`BreadcrumbPoint.acc`). Pure Foundation.
/// Older drives have no accuracy stored and show nothing.
enum GPSQuality {
    /// The summary shows "GPS ±N m" only when the median is worse than this.
    static let showAboveMeters: Double = 10

    /// Median horizontal accuracy (m) of the points that carry one, or nil if none do.
    static func medianAccuracy(_ points: [BreadcrumbPoint]) -> Double? {
        let values = points.compactMap(\.acc).filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !values.isEmpty else { return nil }
        let mid = values.count / 2
        return values.count % 2 == 1 ? values[mid] : (values[mid - 1] + values[mid]) / 2
    }

    /// "GPS ±14 m" when the median is worse than 10 m, else nil.
    static func summaryLabel(_ points: [BreadcrumbPoint]) -> String? {
        guard let median = medianAccuracy(points), median > showAboveMeters else { return nil }
        return "GPS \u{00B1}\(Int(median.rounded())) m"
    }

    static func spokenLabel(_ points: [BreadcrumbPoint]) -> String? {
        guard let median = medianAccuracy(points), median > showAboveMeters else { return nil }
        return "GPS accuracy about \(Int(median.rounded())) meters"
    }
}
