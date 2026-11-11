import Foundation
import CoreLocation
import MapKit

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

extension Array where Element == BreadcrumbPoint {
    var coordinates: [CLLocationCoordinate2D] {
        map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }
}

enum MapRegions {
    /// A region that fits all the given points with some padding.
    static func fitting(_ points: [GeoPoint], paddingFactor: Double = 1.35) -> MKCoordinateRegion? {
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * paddingFactor, 0.01),
            longitudeDelta: max((maxLon - minLon) * paddingFactor, 0.01))
        return MKCoordinateRegion(center: center, span: span)
    }

    /// Bounding map rect of the path, expanded so the whole polyline stays on-screen
    /// (SwiftUI `MapCameraPosition.rect` fits this rect to the view's aspect ratio).
    /// Extra padding covers rounded clip corners and keeps start/end off the edges.
    static func paddedMapRect(_ points: [GeoPoint], paddingFraction: Double = 0.28) -> MKMapRect? {
        guard !points.isEmpty else { return nil }
        var rect = MKMapRect.null
        for p in points {
            let mp = MKMapPoint(p.coordinate)
            rect = rect.union(MKMapRect(x: mp.x, y: mp.y, width: 0, height: 0))
        }
        if rect.isNull { return nil }
        let minSize: Double = 2_000
        if rect.isEmpty || rect.size.width < minSize || rect.size.height < minSize {
            let cx = rect.isEmpty ? MKMapPoint(points[0].coordinate).x : rect.midX
            let cy = rect.isEmpty ? MKMapPoint(points[0].coordinate).y : rect.midY
            let w = max(rect.size.width, minSize)
            let h = max(rect.size.height, minSize)
            rect = MKMapRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
        }
        let padX = max(rect.size.width * paddingFraction, 400)
        let padY = max(rect.size.height * paddingFraction, 400)
        return rect.insetBy(dx: -padX, dy: -padY)
    }
}
