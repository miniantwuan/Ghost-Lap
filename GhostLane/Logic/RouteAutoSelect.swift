import Foundation

/// Picks which route should be selected on the Drive tab (and any shared picker).
///
/// On launch, choose the route whose start is nearest the current location. A tap overrides
/// that for the rest of the session (`userPickedManually`). Auto-select must not fight a
/// manual choice. With no location, keep a valid current selection or fall back to the first
/// route. Ties (starts equally near) keep the current selection if it is one of the tied
/// routes; otherwise the first in the given order wins.
enum RouteAutoSelect {
    struct Candidate: Equatable {
        let id: UUID
        let start: GeoPoint
    }

    /// Starts within this many meters of the nearest start count as a tie.
    static let tieMeters: Double = 1

    /// - Parameters:
    ///   - routes: candidates in display order (used to break ties).
    ///   - currentLocation: where the phone is now, if known.
    ///   - currentSelection: the id currently selected, if any.
    ///   - userPickedManually: true after the user taps a route in this session.
    /// - Returns: the id that should be selected, or nil when there are no routes.
    static func selectedID(routes: [Candidate],
                           currentLocation: GeoPoint?,
                           currentSelection: UUID?,
                           userPickedManually: Bool) -> UUID? {
        guard !routes.isEmpty else { return nil }

        if userPickedManually, let currentSelection, routes.contains(where: { $0.id == currentSelection }) {
            return currentSelection
        }

        guard let here = currentLocation else {
            if let currentSelection, routes.contains(where: { $0.id == currentSelection }) {
                return currentSelection
            }
            return routes[0].id
        }

        let scored = routes.map { ($0, $0.start.distance(to: here)) }
        guard let nearest = scored.map(\.1).min() else { return routes[0].id }
        let tied = scored.filter { $0.1 <= nearest + tieMeters }.map(\.0)
        if let currentSelection, tied.contains(where: { $0.id == currentSelection }) {
            return currentSelection
        }
        return tied.first?.id ?? routes[0].id
    }
}

/// Driven distance shown to the user: only from real, countable runs, never a straight-line estimate.
enum RouteDistance {
    static let metersPerMile = 1609.344

    /// Median of positive distances (meters). Returns nil when there are no real runs to show.
    static func medianMeters(_ distances: [Double]) -> Double? {
        let sorted = distances.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    static func milesString(_ meters: Double) -> String {
        String(format: "%.1f mi", meters / metersPerMile)
    }
}
