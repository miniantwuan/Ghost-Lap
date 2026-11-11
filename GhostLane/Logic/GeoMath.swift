import Foundation

/// A plain latitude/longitude pair. Kept free of CoreLocation so the pure logic
/// (prediction, clustering, ghost comparison) stays easy to unit test.
struct GeoPoint: Codable, Hashable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in meters (haversine).
    func distance(to other: GeoPoint) -> Double {
        let r = 6_371_000.0
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
        return r * c
    }

    /// Simple arithmetic mean of a set of points. Fine for the small (< 1 km)
    /// clusters we use it for.
    static func centroid(of points: [GeoPoint]) -> GeoPoint? {
        guard !points.isEmpty else { return nil }
        let n = Double(points.count)
        let lat = points.reduce(0.0) { $0 + $1.latitude } / n
        let lon = points.reduce(0.0) { $0 + $1.longitude } / n
        return GeoPoint(latitude: lat, longitude: lon)
    }
}

/// One recorded GPS sample of a drive. `t` is seconds since the drive started.
struct BreadcrumbPoint: Codable, Hashable {
    var lat: Double
    var lon: Double
    var t: Double
    /// Meters per second, or nil when the GPS gave no valid speed (CoreLocation reports -1). Zero (stopped) is valid.
    var speed: Double?

    init(lat: Double, lon: Double, t: Double, speed: Double? = nil) {
        self.lat = lat
        self.lon = lon
        self.t = t
        self.speed = speed
    }

    var geo: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }

    /// A raw CoreLocation speed is valid only if it is finite and not negative (-1 means "unknown").
    static func validSpeed(_ raw: Double) -> Double? {
        raw.isFinite && raw >= 0 ? raw : nil
    }
}

/// A stretch of a drive during which the app was away (locked, or another app in front) and nothing was tracked.
/// Times are seconds since the drive started.
struct DrivePause: Codable, Hashable {
    var start: Double
    var end: Double
}

enum Breadcrumbs {
    static func encode(_ points: [BreadcrumbPoint]) -> Data {
        (try? JSONEncoder().encode(points)) ?? Data()
    }

    static func decode(_ data: Data) -> [BreadcrumbPoint] {
        guard !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([BreadcrumbPoint].self, from: data)) ?? []
    }

    /// Total path length in meters. A segment that spans a pause is skipped, so no distance is credited
    /// for the stretch where nothing was tracked.
    static func length(of points: [BreadcrumbPoint], excluding pauses: [DrivePause] = []) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            if pauses.contains(where: { $0.start >= a.t && $0.start < b.t }) { continue }
            total += a.geo.distance(to: b.geo)
        }
        return total
    }
}
