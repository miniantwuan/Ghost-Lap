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

    /// Meters east and north from this point to `other` on a local tangent plane (fine under a few km).
    func eastNorth(to other: GeoPoint) -> (east: Double, north: Double) {
        let midLat = (latitude + other.latitude) / 2 * .pi / 180
        let metersPerDegLat = 111_320.0
        let metersPerDegLon = 111_320.0 * cos(midLat)
        return ((other.longitude - longitude) * metersPerDegLon,
                (other.latitude - latitude) * metersPerDegLat)
    }

    /// A point `east` meters east and `north` meters north of this one.
    func offset(east: Double, north: Double) -> GeoPoint {
        let latRad = latitude * .pi / 180
        let metersPerDegLat = 111_320.0
        let metersPerDegLon = max(1e-9, 111_320.0 * cos(latRad))
        return GeoPoint(latitude: latitude + north / metersPerDegLat,
                        longitude: longitude + east / metersPerDegLon)
    }

    /// Closest point on the segment from `a` to `b` (inclusive ends) to `target`.
    static func closestPoint(onSegmentFrom a: GeoPoint, to b: GeoPoint, target: GeoPoint)
        -> (point: GeoPoint, fraction: Double, distance: Double) {
        let ab = a.eastNorth(to: b)
        let at = a.eastNorth(to: target)
        let len2 = ab.east * ab.east + ab.north * ab.north
        let u: Double
        if len2 < 1e-6 {
            u = 0
        } else {
            u = max(0, min(1, (at.east * ab.east + at.north * ab.north) / len2))
        }
        let point = a.offset(east: ab.east * u, north: ab.north * u)
        return (point, u, point.distance(to: target))
    }

    /// First intersection of the directed segment `a` → `b` with the circle at `center` (the entry,
    /// or `a` itself if it is already inside). Nil if the segment misses the circle.
    static func firstIntersection(from a: GeoPoint, to b: GeoPoint, center: GeoPoint, radius: Double)
        -> (point: GeoPoint, fraction: Double)? {
        let r = max(0, radius)
        if a.distance(to: center) <= r { return (a, 0) }
        let ab = a.eastNorth(to: b)
        let ac = a.eastNorth(to: center)
        let qa = ab.east * ab.east + ab.north * ab.north
        if qa < 1e-9 { return nil }
        let qb = -2 * (ab.east * ac.east + ab.north * ac.north)
        let qc = ac.east * ac.east + ac.north * ac.north - r * r
        let disc = qb * qb - 4 * qa * qc
        guard disc >= 0 else { return nil }
        let root = sqrt(disc)
        let u1 = (-qb - root) / (2 * qa)
        let u2 = (-qb + root) / (2 * qa)
        let u = [u1, u2].filter { $0 >= -1e-9 && $0 <= 1 + 1e-9 }.sorted().first
        guard let u else { return nil }
        let clamped = min(1, max(0, u))
        return (a.offset(east: ab.east * clamped, north: ab.north * clamped), clamped)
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
