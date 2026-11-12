import Foundation
import SwiftUI
import MapKit
import CoreLocation
import UIKit

/// A request to programmatically fit the map to a bounding box. The `id` is what
/// triggers a camera update — the same bounds with the same id are not reapplied,
/// so a SwiftUI refresh does not blink or fight a pan.
struct HeatmapCameraRequest: Equatable {
    var id: Int
    var bounds: GeoBounds?

    static let none = HeatmapCameraRequest(id: 0, bounds: nil)

    static func fitting(points: [GeoPoint],
                        id: Int,
                        paddingFraction: Double = 0.16,
                        minSpanMeters: Double = 600) -> HeatmapCameraRequest {
        let bounds = GeoBounds.fitting(points)?.padded(fraction: paddingFraction,
                                                       minSpanMeters: minSpanMeters)
        return HeatmapCameraRequest(id: id, bounds: bounds)
    }
}

struct HeatmapMapPin: Equatable, Identifiable {
    var id: String
    var title: String
    var systemImage: String
    var latitude: Double
    var longitude: Double
    var tintR: Double
    var tintG: Double
    var tintB: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var tintColor: UIColor {
        UIColor(red: CGFloat(tintR), green: CGFloat(tintG), blue: CGFloat(tintB), alpha: 1)
    }
}

/// Summary map: one true-gradient polyline per speed run (MKGradientPolylineRenderer),
/// a stable MKMapView identity, and a "Whole drive" control overlaid when a stretch is focused.
struct HeatmapRouteMap: View {
    var runs: [HeatmapRun]
    var pins: [HeatmapMapPin]
    var highlight: [HeatmapVertex]
    var dimBase: Bool
    var cameraRequest: HeatmapCameraRequest
    var tapsEnabled: Bool
    var showWholeDrive: Bool
    var onTap: (GeoPoint) -> Void
    var onCameraChange: (GeoPoint) -> Void
    var onWholeDrive: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            HeatmapMapRepresentable(
                runs: runs,
                pins: pins,
                highlight: highlight,
                dimBase: dimBase,
                cameraRequest: cameraRequest,
                tapsEnabled: tapsEnabled,
                onTap: onTap,
                onCameraChange: onCameraChange)
            Button(action: onWholeDrive) {
                Text("Whole drive")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.card.opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(Theme.cardStroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(10)
            .opacity(showWholeDrive ? 1 : 0)
            .allowsHitTesting(showWholeDrive)
            .accessibilityHidden(!showWholeDrive)
            .accessibilityLabel("Whole drive")
            .accessibilityHint("Zooms the map back out to the full drive")
        }
    }
}

private final class HeatmapMKMapView: MKMapView {
    var onLayout: (() -> Void)?
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        if size != lastSize {
            lastSize = size
            onLayout?()
        }
    }
}

private final class HeatmapPinAnnotation: NSObject, MKAnnotation {
    let pinID: String
    let systemImage: String
    let tint: UIColor
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String?

    init(pin: HeatmapMapPin) {
        self.pinID = pin.id
        self.systemImage = pin.systemImage
        self.tint = pin.tintColor
        self.coordinate = pin.coordinate
        self.title = pin.title
        super.init()
    }
}

private struct HeatmapMapRepresentable: UIViewRepresentable {
    var runs: [HeatmapRun]
    var pins: [HeatmapMapPin]
    var highlight: [HeatmapVertex]
    var dimBase: Bool
    var cameraRequest: HeatmapCameraRequest
    var tapsEnabled: Bool
    var onTap: (GeoPoint) -> Void
    var onCameraChange: (GeoPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> HeatmapMKMapView {
        let map = HeatmapMKMapView()
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.isMultipleTouchEnabled = true
        map.showsCompass = false
        map.showsUserLocation = false
        map.overrideUserInterfaceStyle = .dark
        let config = MKStandardMapConfiguration(elevationStyle: .flat)
        config.pointOfInterestFilter = .excludingAll
        config.showsTraffic = false
        map.preferredConfiguration = config
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.didTap(_:)))
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        context.coordinator.tapRecognizer = tap
        context.coordinator.map = map
        map.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.applyCameraIfNeeded()
        }
        context.coordinator.apply(self, to: map)
        return map
    }

    func updateUIView(_ map: HeatmapMKMapView, context: Context) {
        context.coordinator.apply(self, to: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var map: MKMapView?
        weak var tapRecognizer: UITapGestureRecognizer?
        var onTap: ((GeoPoint) -> Void)?
        var onCameraChange: ((GeoPoint) -> Void)?
        var tapsEnabled = false
        var pathOverlays: [MKPolyline] = []
        var pathColors: [[UIColor]] = []
        var pathLocations: [[CGFloat]] = []
        var pathRenderers: [ObjectIdentifier: MKGradientPolylineRenderer] = [:]
        var pathSignature = ""
        var highlightOverlay: MKPolyline?
        var highlightColors: [UIColor] = []
        var highlightLocations: [CGFloat] = []
        var highlightRenderer: MKGradientPolylineRenderer?
        var highlightSignature = ""
        var pinSignature = ""
        var appliedCameraID = -1
        var pendingRequest = HeatmapCameraRequest.none
        var programmaticCamera = false
        var dimBase = false

        static let lineWidth: CGFloat = 3
        static let highlightWidth: CGFloat = 4.5
        static let dimAlpha: CGFloat = 0.34

        func apply(_ parent: HeatmapMapRepresentable, to map: MKMapView) {
            self.map = map
            onTap = parent.onTap
            onCameraChange = parent.onCameraChange
            tapsEnabled = parent.tapsEnabled
            tapRecognizer?.isEnabled = parent.tapsEnabled
            dimBase = parent.dimBase
            pendingRequest = parent.cameraRequest
            updatePath(parent.runs, on: map)
            updateHighlight(parent.highlight, on: map)
            updatePins(parent.pins, on: map)
            applyDim()
            applyCameraIfNeeded()
        }

        func applyDim() {
            let alpha: CGFloat = dimBase ? Self.dimAlpha : 1
            for renderer in pathRenderers.values where renderer.alpha != alpha {
                renderer.alpha = alpha
                renderer.setNeedsDisplay()
            }
        }

        func updatePath(_ runs: [HeatmapRun], on map: MKMapView) {
            let sig = Self.signature(runs)
            if sig == pathSignature { return }
            pathSignature = sig
            if !pathOverlays.isEmpty {
                map.removeOverlays(pathOverlays)
            }
            pathOverlays = []
            pathColors = []
            pathLocations = []
            pathRenderers = [:]
            for run in runs where run.vertices.count >= 2 {
                guard let line = Self.polyline(run.vertices) else { continue }
                let painted = Self.paint(run.vertices)
                pathOverlays.append(line)
                pathColors.append(painted.colors)
                pathLocations.append(painted.locations)
            }
            if !pathOverlays.isEmpty {
                map.addOverlays(pathOverlays, level: .aboveRoads)
            }
            // Keep a focused stretch above the (possibly replaced) base path.
            if let highlight = highlightOverlay {
                map.removeOverlay(highlight)
                map.addOverlay(highlight, level: .aboveLabels)
            }
        }

        func updateHighlight(_ vertices: [HeatmapVertex], on map: MKMapView) {
            let sig: String
            if vertices.count >= 2 {
                let first = vertices.first!, last = vertices.last!
                sig = String(format: "%d:%.2f:%.2f:%.3f:%.3f",
                             vertices.count, first.distanceMeters, last.distanceMeters,
                             first.rgb.r, last.rgb.b)
            } else {
                sig = "empty"
            }
            if sig == highlightSignature { return }
            highlightSignature = sig
            if let existing = highlightOverlay {
                map.removeOverlay(existing)
            }
            highlightOverlay = nil
            highlightRenderer = nil
            highlightColors = []
            highlightLocations = []
            guard vertices.count >= 2, let line = Self.polyline(vertices) else { return }
            let painted = Self.paint(vertices)
            highlightOverlay = line
            highlightColors = painted.colors
            highlightLocations = painted.locations
            map.addOverlay(line, level: .aboveLabels)
        }

        func updatePins(_ pins: [HeatmapMapPin], on map: MKMapView) {
            let sig = pins.map {
                String(format: "%@:%@:%@:%0.6f:%0.6f", $0.id, $0.title, $0.systemImage, $0.latitude, $0.longitude)
            }.joined(separator: "|")
            if sig == pinSignature { return }
            pinSignature = sig
            let current = map.annotations.filter { $0 is HeatmapPinAnnotation }
            if !current.isEmpty {
                map.removeAnnotations(current)
            }
            let annotations: [HeatmapPinAnnotation] = pins.map { HeatmapPinAnnotation(pin: $0) }
            if !annotations.isEmpty {
                map.addAnnotations(annotations)
            }
        }

        func applyCameraIfNeeded() {
            guard let map, map.bounds.width > 1, map.bounds.height > 1 else { return }
            guard pendingRequest.id != appliedCameraID else { return }
            guard let bounds = pendingRequest.bounds else {
                appliedCameraID = pendingRequest.id
                return
            }
            let rect = Self.mapRect(from: bounds)
            guard !rect.isNull, rect.size.width > 0, rect.size.height > 0 else { return }
            appliedCameraID = pendingRequest.id
            let pad = UIEdgeInsets(top: 48, left: 36, bottom: 36, right: 36)
            programmaticCamera = true
            map.setVisibleMapRect(rect, edgePadding: pad, animated: pendingRequest.id > 1)
        }

        @objc func didTap(_ gesture: UITapGestureRecognizer) {
            guard tapsEnabled, gesture.state == .ended, let map else { return }
            let point = gesture.location(in: map)
            let coord = map.convert(point, toCoordinateFrom: map)
            onTap?(GeoPoint(latitude: coord.latitude, longitude: coord.longitude))
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let poly = overlay as? MKPolyline {
                if let idx = pathOverlays.firstIndex(where: { $0 === poly }) {
                    if let existing = pathRenderers[ObjectIdentifier(poly)] {
                        return existing
                    }
                    let renderer = MKGradientPolylineRenderer(polyline: poly)
                    if idx < pathColors.count, idx < pathLocations.count,
                       pathColors[idx].count == pathLocations[idx].count,
                       pathColors[idx].count >= 2 {
                        renderer.setColors(pathColors[idx], locations: pathLocations[idx])
                    }
                    renderer.lineWidth = Self.lineWidth
                    renderer.lineCap = .round
                    renderer.lineJoin = .round
                    renderer.alpha = dimBase ? Self.dimAlpha : 1
                    pathRenderers[ObjectIdentifier(poly)] = renderer
                    return renderer
                }
                if let highlight = highlightOverlay, highlight === poly {
                    if let existing = highlightRenderer { return existing }
                    let renderer = MKGradientPolylineRenderer(polyline: poly)
                    if highlightColors.count == highlightLocations.count, highlightColors.count >= 2 {
                        renderer.setColors(highlightColors, locations: highlightLocations)
                    }
                    renderer.lineWidth = Self.highlightWidth
                    renderer.lineCap = .round
                    renderer.lineJoin = .round
                    renderer.alpha = 1
                    highlightRenderer = renderer
                    return renderer
                }
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            let reuse = "heatmap-pin"
            let view: MKMarkerAnnotationView
            if let existing = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? MKMarkerAnnotationView {
                view = existing
                view.annotation = annotation
            } else {
                view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: reuse)
            }
            if let pin = annotation as? HeatmapPinAnnotation {
                view.markerTintColor = pin.tint
                view.glyphImage = UIImage(systemName: pin.systemImage)
            }
            view.canShowCallout = false
            view.displayPriority = .required
            return view
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if programmaticCamera {
                programmaticCamera = false
                return
            }
            let center = mapView.centerCoordinate
            onCameraChange?(GeoPoint(latitude: center.latitude, longitude: center.longitude))
        }

        static func polyline(_ vertices: [HeatmapVertex]) -> MKPolyline? {
            guard vertices.count >= 2 else { return nil }
            var coords = vertices.map {
                CLLocationCoordinate2D(latitude: $0.point.latitude, longitude: $0.point.longitude)
            }
            return coords.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return nil }
                return MKPolyline(coordinates: base, count: buffer.count)
            }
        }

        static func paint(_ vertices: [HeatmapVertex]) -> (colors: [UIColor], locations: [CGFloat]) {
            var colors: [UIColor] = []
            var locations: [CGFloat] = []
            colors.reserveCapacity(vertices.count)
            locations.reserveCapacity(vertices.count)
            var last: CGFloat = -1
            for (index, vertex) in vertices.enumerated() {
                var location = CGFloat(min(1, max(0, vertex.location)))
                if index == 0 { location = 0 }
                if index == vertices.count - 1 { location = 1 }
                if location <= last {
                    location = min(1, last + 0.00001)
                }
                last = location
                locations.append(location)
                colors.append(UIColor(red: CGFloat(vertex.rgb.r),
                                      green: CGFloat(vertex.rgb.g),
                                      blue: CGFloat(vertex.rgb.b),
                                      alpha: 1))
            }
            if locations.count >= 2 {
                locations[0] = 0
                if locations[locations.count - 1] < 1 {
                    locations[locations.count - 1] = 1
                }
                for i in 1..<locations.count where locations[i] <= locations[i - 1] {
                    locations[i] = min(1, locations[i - 1] + 0.00001)
                }
                locations[locations.count - 1] = 1
            }
            return (colors, locations)
        }

        static func signature(_ runs: [HeatmapRun]) -> String {
            var text = "\(runs.count)"
            for run in runs {
                text += ":\(run.vertices.count)"
                if let first = run.vertices.first, let last = run.vertices.last {
                    text += String(format: ":%.6f,%.6f,%.6f,%.6f,%.3f,%.3f,%.3f,%.3f",
                                   first.point.latitude, first.point.longitude,
                                   last.point.latitude, last.point.longitude,
                                   first.rgb.r, last.rgb.r, first.rgb.b, last.rgb.b)
                }
            }
            return text
        }

        static func mapRect(from bounds: GeoBounds) -> MKMapRect {
            let northWest = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.maxLatitude,
                                                              longitude: bounds.minLongitude))
            let southEast = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.minLatitude,
                                                              longitude: bounds.maxLongitude))
            let x = min(northWest.x, southEast.x)
            let y = min(northWest.y, southEast.y)
            var rect = MKMapRect(x: x, y: y,
                                 width: abs(southEast.x - northWest.x),
                                 height: abs(southEast.y - northWest.y))
            if rect.isNull { return .null }
            if rect.width < 2_000 || rect.height < 2_000 {
                let width = max(rect.width, 2_000)
                let height = max(rect.height, 2_000)
                rect = MKMapRect(x: rect.midX - width / 2,
                                 y: rect.midY - height / 2,
                                 width: width,
                                 height: height)
            }
            return rect
        }
    }
}
