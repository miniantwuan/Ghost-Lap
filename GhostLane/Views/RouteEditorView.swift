import SwiftUI
import SwiftData
import MapKit
import CoreLocation

/// Create or edit a route: name, start, destination (search, long-press or tap the map, or use
/// current location), then drag the map under the pin to fine-tune. The pin's coordinate is saved.
struct RouteEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator

    let route: SavedRoute?

    enum Target: String, CaseIterable, Identifiable {
        case start = "Start"
        case end = "Destination"
        var id: String { rawValue }
    }

    private enum EditorField: Hashable {
        case name, search
    }

    @State private var name: String
    @State private var startLabel: String
    @State private var endLabel: String
    @State private var start: GeoPoint?
    @State private var end: GeoPoint?
    @State private var radius: Double
    @State private var autoDetect: Bool
    @State private var target: Target = .start
    @State private var camera: MapCameraPosition = .automatic
    /// The active point is being fine-tuned: the map moves under a fixed center pin.
    @State private var adjustingPin = false
    /// Consume the next camera-idle callback after we move the camera ourselves.
    @State private var ignoreCameraUpdates = false

    @State private var query = ""
    @State private var results: [PlaceResult] = []
    @State private var searching = false
    @State private var searchError: String?
    @FocusState private var focusedField: EditorField?

    struct PlaceResult: Identifiable {
        let id = UUID()
        let name: String
        let subtitle: String
        let point: GeoPoint
    }

    init(route: SavedRoute?) {
        self.route = route
        _name = State(initialValue: route?.name ?? "")
        _startLabel = State(initialValue: route?.startLabel ?? "")
        _endLabel = State(initialValue: route?.endLabel ?? "")
        _start = State(initialValue: route?.start)
        _end = State(initialValue: route?.end)
        _radius = State(initialValue: route?.geofenceRadius ?? 250)
        _autoDetect = State(initialValue: route?.autoDetect ?? true)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && start != nil && end != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Home to work", text: $name)
                        .focused($focusedField, equals: .name)
                }

                Section("Set which point?") {
                    Picker("Editing", selection: $target) {
                        ForEach(Target.allCases) { t in Text(t.rawValue).tag(t) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Editing start or destination")

                    HStack {
                        TextField("Search an address or place", text: $query)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.search)
                            .focused($focusedField, equals: .search)
                            .onSubmit { Task { await search() } }
                        if searching {
                            ProgressView()
                        } else {
                            Button("Search") { Task { await search() } }
                                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    Text(SearchPrivacy.note)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    if let searchError {
                        Text(searchError).font(.caption).foregroundStyle(Theme.warning)
                    }
                    ForEach(results) { r in
                        Button {
                            apply(point: r.point, label: r.name)
                            results = []
                            query = ""
                            focusedField = nil
                        } label: {
                            VStack(alignment: .leading) {
                                Text(r.name).foregroundStyle(Theme.textPrimary)
                                if !r.subtitle.isEmpty {
                                    Text(r.subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                    Button {
                        if let loc = coordinator.lastLocation {
                            apply(point: GeoPoint(loc.coordinate), label: "Current location")
                        } else {
                            coordinator.requestPermissions()
                            searchError = "No GPS fix yet. Allow location access and try again."
                        }
                    } label: {
                        Label("Use my current location", systemImage: "location.fill")
                    }
                }

                Section("Map") {
                    ZStack {
                        MapReader { proxy in
                            Map(position: $camera) {
                                if let start, !(adjustingPin && target == .start) {
                                    Marker("Start", systemImage: "flag.fill", coordinate: start.coordinate)
                                        .tint(Theme.accent)
                                    MapCircle(center: start.coordinate, radius: radius)
                                        .foregroundStyle(Theme.accent.opacity(0.15))
                                }
                                if let end, !(adjustingPin && target == .end) {
                                    Marker("Destination", systemImage: "flag.checkered", coordinate: end.coordinate)
                                        .tint(Theme.good)
                                    MapCircle(center: end.coordinate, radius: radius)
                                        .foregroundStyle(Theme.good.opacity(0.15))
                                }
                            }
                            .mapStyle(.standard(elevation: .flat))
                            .onMapCameraChange(frequency: .onEnd) { context in
                                handleCameraCenter(context.region.center)
                            }
                            .onTapGesture { screenPoint in
                                if let coordinate = proxy.convert(screenPoint, from: .local) {
                                    apply(point: GeoPoint(coordinate), label: "Dropped pin")
                                    focusedField = nil
                                }
                            }
                            .simultaneousGesture(dropPinGesture(proxy))
                        }
                        if adjustingPin {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title)
                                .foregroundStyle(target == .start ? Theme.accent : Theme.good)
                                .shadow(color: .black.opacity(0.4), radius: 3)
                                .allowsHitTesting(false)
                                .accessibilityLabel(target == .start
                                                    ? "Start pin. Drag the map to adjust."
                                                    : "Destination pin. Drag the map to adjust.")
                        }
                    }
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .contain)

                    Text(adjustingPin
                         ? "Drag the map to fine-tune the pin. The pin's position is what gets saved."
                         : "Search, use your location, or touch and hold the map to drop a pin. Then drag the map to adjust it.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)

                    LabeledContent("Start", value: describe(start, label: startLabel))
                    LabeledContent("Destination", value: describe(end, label: endLabel))
                }

                if route != nil {
                    Section {
                        Text(RouteEditPolicy.historyNote)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Section("Auto-detect") {
                    Toggle("Detect drive start and end", isOn: $autoDetect)
                    Stepper(value: $radius, in: 100...600, step: 50) {
                        Text("Geofence radius: \(Int(radius)) m")
                    }
                    Text("A drive starts when you leave the start circle and ends when you enter the destination circle. Works only while Ghost Lap is open on screen. A smaller radius gives more precise times.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            // Routes are locked while a drive is timed (typing while driving): close the editor if a drive starts.
            .onAppear { if !DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) { dismiss() } }
            .onChange(of: coordinator.active != nil) { _, driving in
                if !DriveSafety.canEditRoutes(driveActive: driving) { dismiss() }
            }
            .onChange(of: target) { _, newTarget in
                if let point = (newTarget == .start ? start : end) {
                    beginAdjusting(at: point)
                } else {
                    adjustingPin = false
                    ignoreCameraUpdates = true
                    refitCamera()
                }
            }
            .navigationTitle(route == nil ? "New route" : "Edit route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityLabel("Dismiss keyboard")
                }
            }
            .onAppear { refitCamera() }
        }
    }

    // MARK: Actions

    private func describe(_ point: GeoPoint?, label: String) -> String {
        guard let point else { return "Not set" }
        let coords = String(format: "%.4f, %.4f", point.latitude, point.longitude)
        return label.isEmpty ? coords : label
    }

    /// Place or replace the active point. Stays on that point so the pin can be dragged into place.
    private func apply(point: GeoPoint, label: String) {
        switch target {
        case .start:
            start = point
            startLabel = label
        case .end:
            end = point
            endLabel = label
        }
        beginAdjusting(at: point)
    }

    private func beginAdjusting(at point: GeoPoint) {
        adjustingPin = true
        ignoreCameraUpdates = true
        camera = .region(MKCoordinateRegion(center: point.coordinate,
                                            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)))
    }

    private func handleCameraCenter(_ coordinate: CLLocationCoordinate2D) {
        if ignoreCameraUpdates {
            ignoreCameraUpdates = false
            return
        }
        guard adjustingPin else { return }
        let point = GeoPoint(coordinate)
        switch target {
        case .start: start = point
        case .end: end = point
        }
    }

    private func dropPinGesture(_ proxy: MapProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag) = value,
                      let location = drag?.location,
                      let coordinate = proxy.convert(location, from: .local) else { return }
                apply(point: GeoPoint(coordinate), label: "Dropped pin")
                focusedField = nil
            }
    }

    private func refitCamera() {
        let pts = [start, end].compactMap { $0 }
        if pts.count == 1, let p = pts.first {
            camera = .region(MKCoordinateRegion(center: p.coordinate,
                                                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)))
        } else if let region = MapRegions.fitting(pts) {
            camera = .region(region)
        } else if let loc = coordinator.lastLocation {
            camera = .region(MKCoordinateRegion(center: loc.coordinate,
                                                span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)))
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        searchError = nil
        defer { searching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let loc = coordinator.lastLocation {
            // Only a rough area goes to Apple Maps, never the exact position (`SearchPrivacy`).
            let rough = SearchPrivacy.coarsened(GeoPoint(loc.coordinate))
            request.region = MKCoordinateRegion(center: rough.coordinate,
                                                latitudinalMeters: SearchPrivacy.regionMeters,
                                                longitudinalMeters: SearchPrivacy.regionMeters)
        }
        do {
            let response = try await MKLocalSearch(request: request).start()
            results = response.mapItems.prefix(5).map { item in
                let placemark = item.placemark
                let subtitle = [placemark.thoroughfare, placemark.locality, placemark.administrativeArea]
                    .compactMap { $0 }
                    .joined(separator: ", ")
                return PlaceResult(name: item.name ?? text, subtitle: subtitle,
                                   point: GeoPoint(placemark.coordinate))
            }
            if results.isEmpty { searchError = "No matches." }
        } catch {
            searchError = "Search failed: \(error.localizedDescription)"
        }
    }

    private func save() {
        guard let start, let end else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let route {
            route.name = trimmed
            route.startLabel = startLabel
            route.endLabel = endLabel
            route.start = start
            route.end = end
            route.geofenceRadius = radius
            route.autoDetect = autoDetect
        } else {
            let new = SavedRoute(name: trimmed, startLabel: startLabel, endLabel: endLabel,
                                 start: start, end: end, geofenceRadius: radius, autoDetect: autoDetect)
            modelContext.insert(new)
            UserDefaults.standard.set(new.id.uuidString, forKey: "selectedRouteID")
        }
        try? modelContext.save()
        coordinator.requestPermissions()
        coordinator.syncGeofences()
        dismiss()
    }
}
