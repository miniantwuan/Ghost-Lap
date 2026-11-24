import Foundation
import SwiftUI
import MapKit
import CoreLocation
import UIKit
import QuartzCore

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
    /// 1 for route pins and fresh or pinned markers; unpinned markers fade as they age. Default keeps existing call sites compiling.
    var opacity: Double = 1

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var tintColor: UIColor {
        UIColor(red: CGFloat(tintR), green: CGFloat(tintG), blue: CGFloat(tintB), alpha: CGFloat(opacity))
    }
}

/// Summary map: the heat line is drawn in a UIView over a stable MKMapView, so
/// pinch/pan keep a sharp constant-width stroke instead of scaled MapKit tiles.
/// A "Whole drive" control is overlaid when a stretch is focused.
struct HeatmapRouteMap: View {
    var runs: [HeatmapRun]
    var pins: [HeatmapMapPin]
    var highlight: [HeatmapVertex]
    var dimBase: Bool
    var cameraRequest: HeatmapCameraRequest
    var tapsEnabled: Bool
    var showWholeDrive: Bool
    var activity: ActivityMode = .drive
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
                Text(SessionNoun.whole(activity))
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
            .accessibilityLabel(SessionNoun.whole(activity))
            .accessibilityHint(SessionNoun.zoomsToFull(activity))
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
    let opacity: Double
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String?

    init(pin: HeatmapMapPin) {
        self.pinID = pin.id
        self.systemImage = pin.systemImage
        self.tint = pin.tintColor
        self.opacity = pin.opacity
        self.coordinate = pin.coordinate
        self.title = pin.title
        super.init()
    }
}

/// Weak proxy so CADisplayLink does not retain the coordinator or the stroke view.
/// The link is added to the main run loop (`.common`, so it also fires during a
/// pinch/pan tracking run loop). The @objc tick therefore runs on the main thread.
/// The project compiles with Swift 5 / minimal concurrency; this proxy also
/// avoids a Swift 6 MainActor isolation error on the selector.
private final class HeatmapDisplayLinkProxy: NSObject {
    weak var strokeView: HeatmapStrokeView?

    @objc func tick(_ link: CADisplayLink) {
        strokeView?.setNeedsDisplay()
    }
}

/// Non-interactive overlay that projects each run into view coordinates and
/// strokes the casing plus heat line at the native screen scale. Redrawn every
/// frame while the camera moves, so the line stays locked to the road.
private final class HeatmapStrokeView: UIView {
    weak var mapView: MKMapView?
    var pathStops: [HeatmapGradientStops] = []
    var highlightStops: HeatmapGradientStops?
    var dimBase = false

    static let lineWidth: CGFloat = 3
    static let highlightWidth: CGFloat = 4
    static let casingExtra: CGFloat = 2
    static let dimAlpha: CGFloat = 0.38
    /// Opaque near-black. A translucent casing blended at the edges, which
    /// is part of what made the overlay look fuzzy.
    static let casingColor = UIColor(red: 11.0 / 255.0, green: 15.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
    static let highlightHaloColor = UIColor(white: 1, alpha: 0.42)
    static let cullPadding: CGFloat = 64

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        clearsContextBeforeDrawing = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let scale = window?.screen.scale, scale > 0 {
            contentScaleFactor = scale
            layer.contentsScale = scale
        }
    }

    override func draw(_ rect: CGRect) {
        guard let map = mapView, let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        let cull = bounds.insetBy(dx: -Self.cullPadding, dy: -Self.cullPadding)

        if dimBase {
            // Composite the whole dimmed path as one layer so overlapping
            // round caps do not accumulate opacity at the joints.
            ctx.saveGState()
            ctx.setAlpha(Self.dimAlpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            drawPathStops(ctx, map: map, width: Self.lineWidth, cull: cull)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else {
            drawPathStops(ctx, map: map, width: Self.lineWidth, cull: cull)
        }

        if let highlight = highlightStops, highlight.isUsable {
            let projected = projectAndThin(highlight, map: map)
            strokeSolid(ctx,
                        points: projected.map(\.point),
                        width: Self.highlightWidth + Self.casingExtra,
                        color: Self.highlightHaloColor.cgColor)
            strokeHeat(ctx, vertices: projected, width: Self.highlightWidth, cull: cull)
        }
    }

    private func drawPathStops(_ ctx: CGContext, map: MKMapView, width: CGFloat, cull: CGRect) {
        for stops in pathStops where stops.isUsable {
            let projected = projectAndThin(stops, map: map)
            strokeSolid(ctx,
                        points: projected.map(\.point),
                        width: width + Self.casingExtra,
                        color: Self.casingColor.cgColor)
            strokeHeat(ctx, vertices: projected, width: width, cull: cull)
        }
    }

    private struct ProjectedVertex {
        var point: CGPoint
        var color: RGBColor
    }

    private func projectAndThin(_ stops: HeatmapGradientStops, map: MKMapView) -> [ProjectedVertex] {
        let count = stops.points.count
        guard count >= 2, count == stops.colors.count else { return [] }
        var raw: [HeatmapScreenPoint] = []
        raw.reserveCapacity(count)
        for point in stops.points {
            let coord = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
            let screen = map.convert(coord, toPointTo: self)
            raw.append(HeatmapScreenPoint(x: Double(screen.x), y: Double(screen.y)))
        }
        let indices = HeatmapStrokeGeometry.thinScreenPoints(
            raw, minSpacing: HeatmapStrokeGeometry.defaultMinPixelSpacing)
        return indices.map { i in
            let p = raw[i]
            let color: RGBColor
            if stops.locations.count == stops.colors.count, i < stops.locations.count {
                color = HeatmapStrokeGeometry.color(at: stops.locations[i],
                                                    colors: stops.colors,
                                                    locations: stops.locations)
            } else {
                color = stops.colors[i]
            }
            return ProjectedVertex(point: CGPoint(x: p.x, y: p.y), color: color)
        }
    }

    private func strokeSolid(_ ctx: CGContext, points: [CGPoint], width: CGFloat, color: CGColor) {
        guard points.count >= 2 else { return }
        let path = CGMutablePath()
        path.move(to: points[0])
        for i in 1..<points.count {
            path.addLine(to: points[i])
        }
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func strokeHeat(_ ctx: CGContext, vertices: [ProjectedVertex], width: CGFloat, cull: CGRect) {
        guard vertices.count >= 2 else { return }
        ctx.saveGState()
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let minX = Double(cull.minX)
        let minY = Double(cull.minY)
        let maxX = Double(cull.maxX)
        let maxY = Double(cull.maxY)
        for i in 0..<(vertices.count - 1) {
            let a = vertices[i]
            let b = vertices[i + 1]
            guard HeatmapStrokeGeometry.segmentMayBeVisible(
                x0: Double(a.point.x), y0: Double(a.point.y),
                x1: Double(b.point.x), y1: Double(b.point.y),
                minX: minX, minY: minY, maxX: maxX, maxY: maxY) else { continue }
            let c = a.color
            let ui = UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
            ctx.setStrokeColor(ui.cgColor)
            ctx.move(to: a.point)
            ctx.addLine(to: b.point)
            ctx.strokePath()
        }
        ctx.restoreGState()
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

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear

        let map = HeatmapMKMapView()
        map.frame = container.bounds
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.isMultipleTouchEnabled = true
        map.showsCompass = false
        map.showsUserLocation = false
        map.overrideUserInterfaceStyle = .dark
        // Muted keeps the heat line readable in the product. The 6.9" App Store
        // summary still uses default emphasis (same as the live Drive map) so I-70
        // is visible under the trace; muted at a 32 km fit looked like an empty grid.
        let emphasis: MKStandardMapConfiguration.EmphasisStyle
        #if DEBUG
        emphasis = UITestLaunch.appStoreScene == .summary ? .default : .muted
        #else
        emphasis = .muted
        #endif
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: emphasis)
        config.pointOfInterestFilter = .excludingAll
        config.showsTraffic = false
        map.preferredConfiguration = config

        let stroke = HeatmapStrokeView(frame: container.bounds)
        stroke.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stroke.mapView = map

        container.addSubview(map)
        container.addSubview(stroke)

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.didTap(_:)))
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        context.coordinator.tapRecognizer = tap
        context.coordinator.map = map
        context.coordinator.strokeView = stroke
        map.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.applyCameraIfNeeded()
            coordinator?.strokeView?.setNeedsDisplay()
        }
        context.coordinator.apply(self)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.apply(self)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.invalidateDisplayLink()
        coordinator.map?.delegate = nil
        coordinator.map?.onLayout = nil
        coordinator.strokeView?.mapView = nil
        coordinator.map = nil
        coordinator.strokeView = nil
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var map: HeatmapMKMapView?
        weak var strokeView: HeatmapStrokeView?
        weak var tapRecognizer: UITapGestureRecognizer?
        var onTap: ((GeoPoint) -> Void)?
        var onCameraChange: ((GeoPoint) -> Void)?
        var tapsEnabled = false
        var pathSignature = ""
        var highlightSignature = ""
        var pinSignature = ""
        var appliedCameraID = -1
        var pendingRequest = HeatmapCameraRequest.none
        var programmaticCamera = false
        var dimBase = false
        /// True between regionWillChange and regionDidChange, so a trailing
        /// `mapViewDidChangeVisibleRegion` after "did" does not restart the link.
        var cameraMoving = false
        var displayLink: CADisplayLink?
        var displayLinkProxy: HeatmapDisplayLinkProxy?

        func apply(_ parent: HeatmapMapRepresentable) {
            onTap = parent.onTap
            onCameraChange = parent.onCameraChange
            tapsEnabled = parent.tapsEnabled
            tapRecognizer?.isEnabled = parent.tapsEnabled
            dimBase = parent.dimBase
            pendingRequest = parent.cameraRequest
            strokeView?.dimBase = parent.dimBase
            updatePath(parent.runs)
            updateHighlight(parent.highlight)
            if let map {
                updatePins(parent.pins, on: map)
            }
            strokeView?.setNeedsDisplay()
            applyCameraIfNeeded()
        }

        func updatePath(_ runs: [HeatmapRun]) {
            let sig = Self.signature(runs)
            if sig == pathSignature, strokeView?.pathStops.isEmpty == false { return }
            pathSignature = sig
            let stops = runs.compactMap { run -> HeatmapGradientStops? in
                let painted = SpeedHeatmap.gradientStops(for: run.vertices)
                return painted.isUsable ? painted : nil
            }
            strokeView?.pathStops = stops
        }

        func updateHighlight(_ vertices: [HeatmapVertex]) {
            let sig: String
            if vertices.count >= 2, let first = vertices.first, let last = vertices.last {
                sig = String(format: "%d:%.2f:%.2f:%.3f:%.3f",
                             vertices.count, first.distanceMeters, last.distanceMeters,
                             first.rgb.r, last.rgb.b)
            } else {
                sig = "empty"
            }
            if sig == highlightSignature { return }
            highlightSignature = sig
            // Locations are recomputed from THIS stretch's own path (gradientStops).
            if vertices.count >= 2 {
                let painted = SpeedHeatmap.gradientStops(for: vertices)
                strokeView?.highlightStops = painted.isUsable ? painted : nil
            } else {
                strokeView?.highlightStops = nil
            }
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

        func startDisplayLink() {
            cameraMoving = true
            guard displayLink == nil else { return }
            let proxy = HeatmapDisplayLinkProxy()
            proxy.strokeView = strokeView
            // CADisplayLink(target:selector:) and add(to:forMode:) are iOS 3+.
            // Do not use a closure-based initializer (not available on iOS 17).
            let link = CADisplayLink(target: proxy, selector: #selector(HeatmapDisplayLinkProxy.tick(_:)))
            link.add(to: RunLoop.main, forMode: .common)
            displayLink = link
            displayLinkProxy = proxy
        }

        func stopDisplayLink(finalRedraw: Bool) {
            displayLink?.invalidate()
            displayLink = nil
            displayLinkProxy = nil
            if finalRedraw {
                strokeView?.setNeedsDisplay()
            }
        }

        func invalidateDisplayLink() {
            cameraMoving = false
            stopDisplayLink(finalRedraw: false)
        }

        @objc func didTap(_ gesture: UITapGestureRecognizer) {
            guard tapsEnabled, gesture.state == .ended, let map else { return }
            let point = gesture.location(in: map)
            let coord = map.convert(point, toCoordinateFrom: map)
            onTap?(GeoPoint(latitude: coord.latitude, longitude: coord.longitude))
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            startDisplayLink()
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            // Start only while a region change is in flight. Starting after
            // regionDidChange would leave the link running with no matching stop.
            if cameraMoving {
                startDisplayLink()
            }
            strokeView?.setNeedsDisplay()
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            cameraMoving = false
            stopDisplayLink(finalRedraw: true)
            if programmaticCamera {
                programmaticCamera = false
                return
            }
            let center = mapView.centerCoordinate
            onCameraChange?(GeoPoint(latitude: center.latitude, longitude: center.longitude))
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
                view.alpha = CGFloat(pin.opacity)
            } else {
                view.alpha = 1
            }
            view.canShowCallout = false
            view.displayPriority = .required
            return view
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
