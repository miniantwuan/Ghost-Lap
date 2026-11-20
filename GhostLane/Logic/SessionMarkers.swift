import Foundation

/// Which markers belong on a saved drive's summary map: only ones created during that session.
/// A marker at the exact start or end instant counts (the range is inclusive). Pattern spots and older
/// (or later) markers are excluded. Markers have no session id, so this is by timestamp only.
/// Pure Foundation, unit tested.
enum SessionMarkers {
    static func isDuringSession(marker: Date, start: Date, end: Date) -> Bool {
        marker >= start && marker <= end
    }

    static func filter<T>(_ markers: [T], timestamp: (T) -> Date, start: Date, end: Date) -> [T] {
        markers.filter { isDuringSession(marker: timestamp($0), start: start, end: end) }
    }
}
