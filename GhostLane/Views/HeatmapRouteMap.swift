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
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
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
        var pathCasings: [MKPolyline] = []
        var pathColors: [[UIColor]] = []
        var pathLocations: [[CGFloat]] = []
        var pathRenderers: [ObjectIdentifier: MKGradientPolylineRenderer] = [:]
        var casingRenderers: [ObjectIdentifier: MKPolylineRenderer] = [:]
        var pathSignature = ""
        var highlightOverlay: MKPolyline?
        var highlightCasing: MKPolyline?
        var highlightColors: [UIColor] = []
        var highlightLocations: [CGFloat] = []
        var highlightRenderer: MKGradientPolylineRenderer?
        var highlightCasingRenderer: MKPolylineRenderer?
        var highlightSignature = ""
        var pinSignature = ""
        var appliedCameraID = -1
        var pendingRequest = HeatmapCameraRequest.none
        var programmaticCamera = false
        var dimBase = false

        static let lineWidth: CGFloat = 3
        static let highlightWidth: CGFloat = 4
        static let casingExtra: CGFloat = 2
        static let dimAlpha: CGFloat = 0.38
        static let casingColor = UIColor(white: 0, alpha: 0.70)
        static let highlightHaloColor = UIColor(white: 1, alpha: 0.42)
        static let casingDimAlpha: CGFloat = 0.55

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
            let heatAlpha: CGFloat = dimBase ? Self.dimAlpha : 1
            let caseAlpha: CGFloat = dimBase ? Self.casingDimAlpha : 1
            for renderer in pathRenderers.values where renderer.alpha != heatAlpha {
                renderer.alpha = heatAlpha
                renderer.setNeedsDisplay()
            }
            for renderer in casingRenderers.values where renderer.alpha != caseAlpha {
                renderer.alpha = caseAlpha
                renderer.setNeedsDisplay()
            }
        }

        func updatePath(_ runs: [HeatmapRun], on map: MKMapView) {
            let sig = Self.signature(runs)
            if sig == pathSignature { return }
            pathSignature = sig
            var stale: [MKOverlay] = []
            stale.append(contentsOf: pathCasings)
            stale.append(contentsOf: pathOverlays)
            if !stale.isEmpty { map.removeOverlays(stale) }
            pathOverlays = []
            pathCasings = []
            pathColors = []
            pathLocations = []
            pathRenderers = [:]
            casingRenderers = [:]
            // One casing + one gradient polyline per continuous run. Casings first so
            // the heat stroke paints on top. Broken only on real GPS holes (separate runs).
            for run in runs {
                guard let painted = Self.paint(run.vertices),
                      let casing = Self.polyline(painted.points),
                      let heat = Self.polyline(painted.points) else { continue }
                pathCasings.append(casing)
                pathOverlays.append(heat)
                pathColors.append(painted.colors)
                pathLocations.append(painted.locations)
            }
            if !pathCasings.isEmpty {
                map.addOverlays(pathCasings, level: .aboveRoads)
            }
            if !pathOverlays.isEmpty {
                map.addOverlays(pathOverlays, level: .aboveRoads)
            }
            restackHighlight(on: map)
        }

        func restackHighlight(on map: MKMapView) {
            if let casing = highlightCasing {
                map.removeOverlay(casing)
                map.addOverlay(casing, level: .aboveLabels)
            }
            if let heat = highlightOverlay {
                map.removeOverlay(heat)
                map.addOverlay(heat, level: .aboveLabels)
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
            var stale: [MKOverlay] = []
            if let existing = highlightCasing { stale.append(existing) }
            if let existing = highlightOverlay { stale.append(existing) }
            if !stale.isEmpty { map.removeOverlays(stale) }
            highlightOverlay = nil
            highlightCasing = nil
            highlightRenderer = nil
            highlightCasingRenderer = nil
            highlightColors = []
            highlightLocations = []
            // Locations are recomputed from THIS stretch's own path (gradientStops),
            // so the heat colors run the full length instead of flattening after 0.12.
            guard let painted = Self.paint(vertices),
                  let casing = Self.polyline(painted.points),
                  let heat = Self.polyline(painted.points) else { return }
            highlightCasing = casing
            highlightOverlay = heat
            highlightColors = painted.colors
            highlightLocations = painted.locations
            map.addOverlay(casing, level: .aboveLabels)
            map.addOverlay(heat, level: .aboveLabels)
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
                if pathCasings.contains(where: { $0 === poly }) {
                    if let existing = casingRenderers[ObjectIdentifier(poly)] { return existing }
                    let renderer = Self.makeCasingRenderer(poly,
                                                           width: Self.lineWidth + Self.casingExtra,
                                                           color: Self.casingColor,
                                                           cap: .round)
                    renderer.alpha = dimBase ? Self.casingDimAlpha : 1
                    casingRenderers[ObjectIdentifier(poly)] = renderer
                    return renderer
                }
                if let idx = pathOverlays.firstIndex(where: { $0 === poly }) {
                    if let existing = pathRenderers[ObjectIdentifier(poly)] { return existing }
                    let fallback: [CGFloat] = (idx < pathLocations.count) ? pathLocations[idx] : []
                    let colors: [UIColor] = (idx < pathColors.count) ? pathColors[idx] : []
                    let renderer = Self.makeHeatRenderer(poly,
                                                         colors: colors,
                                                         fallbackLocations: fallback,
                                                         width: Self.lineWidth,
                                                         cap: .round)
                    renderer.alpha = dimBase ? Self.dimAlpha : 1
                    pathRenderers[ObjectIdentifier(poly)] = renderer
                    return renderer
                }
                if let casing = highlightCasing, casing === poly {
                    if let existing = highlightCasingRenderer { return existing }
                    // Soft white halo, butt caps so the stretch ends are not blobs.
                    let renderer = Self.makeCasingRenderer(poly,
                                                           width: Self.highlightWidth + Self.casingExtra,
                                                           color: Self.highlightHaloColor,
                                                           cap: .butt)
                    renderer.alpha = 1
                    highlightCasingRenderer = renderer
                    return renderer
                }
                if let highlight = highlightOverlay, highlight === poly {
                    if let existing = highlightRenderer { return existing }
                    let renderer = Self.makeHeatRenderer(poly,
                                                         colors: highlightColors,
                                                         fallbackLocations: highlightLocations,
                                                         width: Self.highlightWidth,
                                                         cap: .butt)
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

        struct PaintedPath {
            var points: [GeoPoint]
            var colors: [UIColor]
            var locations: [CGFloat]
        }

        static func paint(_ vertices: [HeatmapVertex]) -> PaintedPath? {
            let stops = SpeedHeatmap.gradientStops(for: vertices)
            guard stops.isUsable else { return nil }
            let colors = stops.colors.map {
                UIColor(red: CGFloat($0.r), green: CGFloat($0.g), blue: CGFloat($0.b), alpha: 1)
            }
            let locations = stops.locations.map { CGFloat($0) }
            return PaintedPath(points: stops.points, colors: colors, locations: locations)
        }

        static func polyline(_ points: [GeoPoint]) -> MKPolyline? {
            guard points.count >= 2 else { return nil }
            var coords = points.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
            return coords.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return nil }
                return MKPolyline(coordinates: base, count: buffer.count)
            }
        }

        static func makeCasingRenderer(_ poly: MKPolyline,
                                       width: CGFloat,
                                       color: UIColor,
                                       cap: CGLineCap) -> MKPolylineRenderer {
            let renderer = MKPolylineRenderer(polyline: poly)
            renderer.strokeColor = color
            renderer.fillColor = .clear
            renderer.lineWidth = width
            renderer.lineCap = cap
            renderer.lineJoin = .round
            return renderer
        }

        static func makeHeatRenderer(_ poly: MKPolyline,
                                     colors: [UIColor],
                                     fallbackLocations: [CGFloat],
                                     width: CGFloat,
                                     cap: CGLineCap) -> MKGradientPolylineRenderer {
            let renderer = MKGradientPolylineRenderer(polyline: poly)
            var locations = unitLocations(for: poly, renderer: renderer, fallback: fallbackLocations)
            // A count mismatch would skip setColors and leave MapKit's default
            // system-blue stroke — the flat periwinkle band on Anthony's phone.
            if colors.count >= 2, locations.count != colors.count {
                let last = CGFloat(colors.count - 1)
                locations = colors.indices.map { last > 0 ? CGFloat($0) / last : 0 }
            }
            if colors.count >= 2, colors.count == locations.count {
                renderer.setColors(colors, locations: locations)
            }
            renderer.lineWidth = width
            renderer.lineCap = cap
            renderer.lineJoin = .round
            return renderer
        }

        /// Prefer the renderer's own unit distances so stops line up with the polyline;
        /// fall back to our cumulative-distance locations if the API returns junk.
        static func unitLocations(for polyline: MKPolyline,
                                  renderer: MKGradientPolylineRenderer,
                                  fallback: [CGFloat]) -> [CGFloat] {
            let count = polyline.pointCount
            var measured: [CGFloat] = []
            measured.reserveCapacity(count)
            if count >= 2 {
                for index in 0..<count {
                    measured.append(renderer.location(atPointIndex: index))
                }
            }
            let chosen: [CGFloat]
            if measured.count == count,
               count >= 2,
               (measured.first ?? 1) < 0.1,
               (measured.last ?? 0) > 0.5 {
                chosen = measured
            } else if fallback.count == count {
                chosen = fallback
            } else {
                chosen = fallback
            }
            return SpeedHeatmap.sanitizeLocations(chosen.map { Double($0) }).map { CGFloat($0) }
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
