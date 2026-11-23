import MapKit
import SwiftData
import SwiftUI

/// Place an optional start/finish line for Walk/Run laps. Reuses `TrackLine` / the same two-tap and
/// point-plus-heading gestures as the track editor, but never turns the route into a track (the layout is
/// stored with `isTrackCircuit == false`, so the walk stays in Walk/Run history). Default line width is
/// 40 m, with a few meters of GPS tolerance at the ends, so a building loop still counts.
struct WalkLapEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator

    /// When set, the line is saved on this Walk/Run route. When nil, it is used on the next free walk.
    let route: SavedRoute?

    enum Method: String, CaseIterable, Identifiable {
        case twoTaps = "Two taps"
        case pointHeading = "Point + heading"
        var id: String { rawValue }
    }

    @State private var startFinish: TrackLine?
    @State private var method: Method = .twoTaps
    @State private var pendingFirst: GeoPoint?
    @State private var heading: Double
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    init(route: SavedRoute?) {
        self.route = route
        let line = route?.walkLapLayout?.startFinish
        _startFinish = State(initialValue: line)
        _heading = State(initialValue: line?.headingDegrees ?? 0)
    }

    private var canSave: Bool { startFinish != nil }

    private var instruction: String {
        switch method {
        case .twoTaps:
            return pendingFirst == nil
                ? "Tap one edge of the path where the lap line goes."
                : "Now tap the other edge."
        case .pointHeading:
            return "Tap the middle of the path for the lap line, then set the course heading. The line is 40 m wide."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Place by", selection: $method) {
                        ForEach(Method.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .ghostFormRow()

                    map
                        .frame(height: 300)
                        .listRowInsets(EdgeInsets())

                    Text(instruction)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .ghostFormRow()

                    if method == .pointHeading {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Course heading \(Int(heading.rounded()))°")
                                .font(.subheadline)
                                .monospacedDigit()
                            Slider(value: headingBinding, in: 0...359, step: 1)
                                .accessibilityLabel("Course heading")
                                .accessibilityValue("\(Int(heading.rounded())) degrees")
                        }
                        .ghostFormRow()
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let line = startFinish { commit(line.flipped()) }
                        } label: {
                            Label("Flip direction", systemImage: "arrow.up.arrow.down")
                        }
                        .disabled(startFinish == nil)
                        Spacer(minLength: 8)
                        Button {
                            placeAtMyLocation()
                        } label: {
                            Label("My spot", systemImage: "location.fill")
                        }
                        .disabled(coordinator.lastLocation == nil)
                        .accessibilityLabel("Place at my location")
                    }
                    .buttonStyle(.borderless)
                    .ghostFormRow()
                } header: {
                    Text("Lap line")
                } footer: {
                    Text("The arrow is the way a lap is walked. A crossing the other way never counts.")
                }

                Section {
                    Text(WalkLapFormat.placeLineNote)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .ghostFormRow()
                } header: {
                    Text("Where to put it")
                }

                if startFinish != nil, route?.walkLapLayout != nil || coordinator.pendingWalkLapLayout != nil {
                    Section {
                        Button("Remove lap line", role: .destructive) { removeLine() }
                            .frame(minHeight: 44)
                            .ghostFormRow()
                    }
                }
            }
            .ghostList()
            .onAppear { setupCamera() }
            .onChange(of: method) { _, _ in pendingFirst = nil }
            .ghostChrome(title: route == nil ? "Free walk lap line" : "Walk lap line")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
        }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                UserAnnotation()
                if let sf = startFinish {
                    MapPolyline(coordinates: [sf.a.coordinate, sf.b.coordinate])
                        .stroke(Theme.accent, lineWidth: 5)
                    Annotation("Lap line", coordinate: sf.center.coordinate, anchor: .center) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.accent, Theme.background)
                            .rotationEffect(.degrees(sf.headingDegrees))
                            .accessibilityHidden(true)
                    }
                }
                if let first = pendingFirst {
                    Annotation("First edge", coordinate: first.coordinate, anchor: .center) {
                        Circle()
                            .fill(Theme.textPrimary)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                    }
                }
            }
            .mapStyle(.hybrid(elevation: .flat))
            .onTapGesture { screenPoint in
                if let coordinate = proxy.convert(screenPoint, from: .local) {
                    place(GeoPoint(coordinate))
                }
            }
            .simultaneousGesture(placeGesture(proxy))
            .accessibilityLabel(startFinish == nil ? "Map, no lap line yet" : "Map, lap line set")
        }
    }

    /// Same certain iOS 17 path as the track editor and the Markers map.
    private func placeGesture(_ proxy: MapProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag) = value,
                      let location = drag?.location,
                      let coordinate = proxy.convert(location, from: .local) else { return }
                place(GeoPoint(coordinate))
            }
    }

    private var headingBinding: Binding<Double> {
        Binding(get: { heading }, set: { newValue in
            heading = newValue
            if method == .pointHeading, let line = startFinish {
                commit(TrackLine.across(center: line.center, headingDegrees: newValue,
                                        width: LineCrossingPolicy.walkLineWidth))
            }
        })
    }

    private func place(_ point: GeoPoint) {
        switch method {
        case .twoTaps:
            if let first = pendingFirst {
                guard first.distance(to: point) >= 3 else { return }
                commit(TrackLine.between(first, point))
                pendingFirst = nil
            } else {
                pendingFirst = point
            }
        case .pointHeading:
            commit(TrackLine.across(center: point, headingDegrees: heading,
                                    width: LineCrossingPolicy.walkLineWidth))
        }
    }

    private func placeAtMyLocation() {
        guard let loc = coordinator.lastLocation else { return }
        let here = GeoPoint(loc.coordinate)
        if method == .twoTaps, pendingFirst == nil {
            let course = loc.course >= 0 ? loc.course : heading
            commit(TrackLine.across(center: here, headingDegrees: course,
                                    width: LineCrossingPolicy.walkLineWidth))
        } else {
            place(here)
        }
    }

    private func commit(_ line: TrackLine) {
        startFinish = line
        heading = line.headingDegrees
    }

    private func setupCamera() {
        if let center = startFinish?.center {
            camera = .camera(MapCamera(centerCoordinate: center.coordinate, distance: 400))
        } else if let loc = coordinator.lastLocation {
            camera = .camera(MapCamera(centerCoordinate: loc.coordinate, distance: 400))
        }
    }

    private func save() {
        guard let startFinish else { return }
        let layout = TrackLayout(startFinish: startFinish, sectors: [], isTrackCircuit: false)
        if let route {
            route.walkLapLayout = layout
            try? modelContext.save()
        }
        coordinator.setWalkLapLayout(layout)
        dismiss()
    }

    private func removeLine() {
        if let route {
            route.walkLapLayout = nil
            try? modelContext.save()
        }
        coordinator.setWalkLapLayout(nil)
        dismiss()
    }
}
