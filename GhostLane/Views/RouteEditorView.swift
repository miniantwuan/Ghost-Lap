import SwiftUI
import SwiftData
import MapKit
import CoreLocation

/// Create or edit a route: name, then tappable Start and Destination rows. Each row opens a
/// focused sheet (search, current location, map with a center pin). The pin's coordinate is saved.
struct RouteEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""
    @SceneStorage("ghostlane.userPickedRoute") private var userPickedRoute = false

    let route: SavedRoute?

    /// Session noun for editor copy: the route's kind when known, otherwise the current app mode.
    private var nounMode: ActivityMode {
        if route?.isTrack == true { return .track }
        if route?.walkLapLayout != nil { return .walk }
        return AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey)).activity
    }

    enum Target: String, CaseIterable, Identifiable {
        case start = "Start"
        case end = "Destination"
        var id: String { rawValue }
    }

    @State private var name: String
    @State private var startLabel: String
    @State private var endLabel: String
    @State private var start: GeoPoint?
    @State private var end: GeoPoint?
    @State private var radius: Double
    @State private var autoDetect: Bool
    @State private var picking: Target?
    @State private var wantsReturnTrip = false
    @State private var checkpoints: [CheckpointPin]
    @State private var addingCheckpoint = false
    @State private var checkpointDraft: GeoPoint?
    @State private var checkpointLabel = ""
    @State private var editingCheckpointID: UUID?
    @FocusState private var nameFocused: Bool

    init(route: SavedRoute?) {
        self.route = route
        _name = State(initialValue: route?.name ?? "")
        _startLabel = State(initialValue: route?.startLabel ?? "")
        _endLabel = State(initialValue: route?.endLabel ?? "")
        _start = State(initialValue: route?.start)
        _end = State(initialValue: route?.end)
        _radius = State(initialValue: route?.geofenceRadius ?? 250)
        _autoDetect = State(initialValue: route?.autoDetect ?? true)
        _checkpoints = State(initialValue: route?.checkpoints ?? [])
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && start != nil && end != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Route name", text: $name, prompt: Text("Home to work"))
                        .focused($nameFocused)
                        .ghostFormRow()
                }

                Section("Places") {
                    Button {
                        picking = .start
                    } label: {
                        LabeledContent("Start", value: describe(start, label: startLabel))
                    }
                    .accessibilityLabel("Start, \(describe(start, label: startLabel))")
                    .accessibilityHint("Opens the map to set the start")
                    .ghostFormRow()

                    Button {
                        picking = .end
                    } label: {
                        LabeledContent("Destination", value: describe(end, label: endLabel))
                    }
                    .accessibilityLabel("Destination, \(describe(end, label: endLabel))")
                    .accessibilityHint("Opens the map to set the destination")
                    .ghostFormRow()
                }

                if route != nil {
                    Section {
                        Button {
                            wantsReturnTrip = true
                        } label: {
                            Label(wantsReturnTrip ? "Return trip will be added on Save" : "Add return trip",
                                  systemImage: "arrow.uturn.backward")
                        }
                        .disabled(start == nil || end == nil || wantsReturnTrip)
                        .accessibilityLabel(wantsReturnTrip
                                            ? "Return trip will be added when you save"
                                            : "Add return trip")
                        .ghostFormRow()
                        Text(RouteEditPolicy.historyNote(for: nounMode))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .ghostFormRow()
                    }
                }

                Section {
                    ForEach(checkpoints) { pin in
                        Button {
                            editingCheckpointID = pin.id
                            checkpointDraft = pin.geo
                            checkpointLabel = pin.name
                            addingCheckpoint = true
                        } label: {
                            LabeledContent(pin.name, value: describe(pin.geo, label: ""))
                        }
                        .accessibilityLabel("Checkpoint \(pin.name)")
                        .accessibilityHint("Opens the map to move this checkpoint")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                checkpoints.removeAll { $0.id == pin.id }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .ghostFormRow()
                    }
                    Button {
                        editingCheckpointID = nil
                        checkpointDraft = nil
                        checkpointLabel = CheckpointList.nextName(existing: checkpoints.map(\.name))
                        addingCheckpoint = true
                    } label: {
                        Label("Add checkpoint", systemImage: "flag")
                    }
                    .accessibilityHint("Opens the map to drop a checkpoint")
                    .ghostFormRow()
                } header: {
                    Text("Checkpoints")
                } footer: {
                    Text(SessionNoun.splitsOnSummary(nounMode))
                }

                Section {
                    Toggle(SessionNoun.detectStartAndEnd(nounMode), isOn: $autoDetect)
                        .ghostFormRow()
                    Stepper(value: $radius, in: 100...600, step: 50) {
                        Text("Start circle: \(Int(radius)) m")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .ghostFormRow()
                    // The timed finish is a tighter circle than the start one (`DrivePolicy.arrivalRadius`).
                    Text("Finish line: \(Int(min(radius, DrivePolicy().maxArrivalRadius))) m from the destination")
                        .fixedSize(horizontal: false, vertical: true)
                        .ghostFormRow()
                    Text(SessionNoun.autoDetectFooter(nounMode))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .ghostFormRow()
                } header: {
                    Text("Auto-detect")
                }
            }
            .ghostList()
            .scrollDismissesKeyboard(.interactively)
            .onAppear { if !DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) { dismiss() } }
            .onChange(of: coordinator.active != nil) { _, driving in
                if !DriveSafety.canEditRoutes(driveActive: driving) { dismiss() }
            }
            .ghostChrome(title: route == nil ? "New route" : "Edit route")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { nameFocused = false }
                        .accessibilityLabel("Dismiss keyboard")
                }
            }
            .sheet(item: $picking) { target in
                switch target {
                case .start:
                    RoutePointEditor(title: "Start", accent: Theme.accent, point: $start, label: $startLabel)
                case .end:
                    RoutePointEditor(title: "Destination", accent: Theme.good, point: $end, label: $endLabel)
                }
            }
            .sheet(isPresented: $addingCheckpoint, onDismiss: {
                checkpointDraft = nil
                checkpointLabel = ""
                editingCheckpointID = nil
            }) {
                RoutePointEditor(title: "Checkpoint", accent: Theme.accent,
                                 point: $checkpointDraft, label: $checkpointLabel,
                                 onFinish: commitCheckpoint)
            }
        }
    }

    private func commitCheckpoint(point: GeoPoint, label: String) {
        let name = label.trimmingCharacters(in: .whitespaces)
        let resolved = name.isEmpty ? CheckpointList.nextName(existing: checkpoints.map(\.name)) : name
        if let id = editingCheckpointID, let i = checkpoints.firstIndex(where: { $0.id == id }) {
            checkpoints[i].name = resolved
            checkpoints[i].latitude = point.latitude
            checkpoints[i].longitude = point.longitude
        } else {
            checkpoints.append(CheckpointPin(name: resolved, point: point))
        }
    }

    private func describe(_ point: GeoPoint?, label: String) -> String {
        guard let point else { return "Not set" }
        if label.isEmpty {
            return String(format: "%.4f, %.4f", point.latitude, point.longitude)
        }
        return label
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
            route.checkpoints = checkpoints
        } else {
            let new = SavedRoute(name: trimmed, startLabel: startLabel, endLabel: endLabel,
                                 start: start, end: end, geofenceRadius: radius, autoDetect: autoDetect)
            new.checkpoints = checkpoints
            modelContext.insert(new)
            UserDefaults.standard.set(new.id.uuidString, forKey: "selectedRouteID")
            userPickedRoute = true
        }
        if wantsReturnTrip {
            let draft = RouteEditPolicy.returnTrip(name: trimmed,
                                                   startLabel: startLabel,
                                                   endLabel: endLabel,
                                                   start: start,
                                                   end: end,
                                                   geofenceRadius: radius,
                                                   autoDetect: autoDetect)
            modelContext.insert(SavedRoute(name: draft.name,
                                           startLabel: draft.startLabel,
                                           endLabel: draft.endLabel,
                                           start: draft.start,
                                           end: draft.end,
                                           geofenceRadius: draft.geofenceRadius,
                                           autoDetect: draft.autoDetect))
        }
        try? modelContext.save()
        coordinator.requestPermissions()
        coordinator.syncGeofences()
        dismiss()
    }
}

/// One focused sheet to set a start or destination: search, current location, and a center pin.
struct RoutePointEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DriveCoordinator.self) private var coordinator

    let title: String
    let accent: Color
    @Binding var point: GeoPoint?
    @Binding var label: String
    var onFinish: ((GeoPoint, String) -> Void)? = nil

    @State private var camera: MapCameraPosition = .automatic
    @State private var adjustingPin = false
    @State private var ignoreCameraUpdates = false
    @State private var query = ""
    @State private var results: [RouteEditorView.PlaceResult] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var showingPrivacyInfo = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Address search", text: $query, prompt: Text("Search an address or place"))
                            .textInputAutocapitalization(.words)
                            .submitLabel(.search)
                            .focused($searchFocused)
                            .onSubmit { Task { await search() } }
                        if searching {
                            ProgressView()
                        } else {
                            Button("Search") { Task { await search() } }
                                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .ghostFormRow()
                    HStack(alignment: .top, spacing: 6) {
                        Text(SearchPrivacy.shortNote)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Button {
                            showingPrivacyInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("About search privacy")
                    }
                    .ghostFormRow()
                    if let searchError {
                        Text(searchError).font(.caption).foregroundStyle(Theme.behind)
                            .ghostFormRow()
                    }
                    ForEach(results) { r in
                        Button {
                            apply(point: r.point, label: r.name)
                            results = []
                            query = ""
                            searchFocused = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(r.name).foregroundStyle(Theme.textPrimary)
                                if !r.subtitle.isEmpty {
                                    Text(r.subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                        .ghostFormRow()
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
                    .ghostFormRow()
                }

                Section {
                    ZStack {
                        MapReader { proxy in
                            Map(position: $camera) {
                                if let point, !adjustingPin {
                                    Marker(title, systemImage: "mappin.circle.fill", coordinate: point.coordinate)
                                        .tint(accent)
                                }
                            }
                            .mapStyle(.standard(elevation: .flat))
                            .onMapCameraChange(frequency: .onEnd) { context in
                                handleCameraCenter(context.region.center)
                            }
                            .onTapGesture { screenPoint in
                                if let coordinate = proxy.convert(screenPoint, from: .local) {
                                    apply(point: GeoPoint(coordinate), label: droppedLabel)
                                    searchFocused = false
                                }
                            }
                            .simultaneousGesture(dropPinGesture(proxy))
                        }
                        if adjustingPin {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title)
                                .foregroundStyle(accent)
                                .shadow(color: .black.opacity(0.4), radius: 3)
                                .allowsHitTesting(false)
                                .accessibilityLabel("\(title) pin. Drag the map to adjust.")
                        }
                    }
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .contain)

                    Text(adjustingPin
                         ? "Drag the map to fine-tune the pin. The pin's position is what gets saved."
                         : "Search, use your location, or touch and hold the map to drop a pin.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .ghostFormRow()
                }
            }
            .ghostList()
            .scrollDismissesKeyboard(.interactively)
            .ghostChrome(title: title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let point { onFinish?(point, label) }
                        dismiss()
                    }
                    .disabled(point == nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { searchFocused = false }
                        .accessibilityLabel("Dismiss keyboard")
                }
            }
            .alert("Search privacy", isPresented: $showingPrivacyInfo) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(SearchPrivacy.note)
            }
            .onAppear { setupCamera() }
        }
    }

    private var droppedLabel: String { "Dropped pin" }

    private func apply(point: GeoPoint, label: String) {
        self.point = point
        self.label = label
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
        point = GeoPoint(coordinate)
        // Keep the existing address / "Dropped pin" label while the pin is only being fine-tuned.
    }

    private func dropPinGesture(_ proxy: MapProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag) = value,
                      let location = drag?.location,
                      let coordinate = proxy.convert(location, from: .local) else { return }
                apply(point: GeoPoint(coordinate), label: droppedLabel)
                searchFocused = false
            }
    }

    private func setupCamera() {
        if let point {
            beginAdjusting(at: point)
        } else if let loc = coordinator.lastLocation {
            // GPS available: open in center-pin mode with a point already placed
            // so Done is enabled. Search and long-press still replace this pin.
            apply(point: GeoPoint(loc.coordinate), label: "Current location")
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
                return RouteEditorView.PlaceResult(name: item.name ?? text, subtitle: subtitle,
                                                   point: GeoPoint(placemark.coordinate))
            }
            if results.isEmpty { searchError = "No matches." }
        } catch {
            searchError = "Search failed: \(error.localizedDescription)"
        }
    }
}

extension RouteEditorView {
    struct PlaceResult: Identifiable {
        let id = UUID()
        let name: String
        let subtitle: String
        let point: GeoPoint
    }
}
