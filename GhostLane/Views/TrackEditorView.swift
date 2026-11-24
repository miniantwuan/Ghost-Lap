import MapKit
import SwiftData
import SwiftUI

/// Set up or edit a track (docs/track-mode.md): a closed loop timed at a start/finish LINE, with up to 3 sector
/// lines. A line is placed on the map with two taps (its two ends) or one tap plus the course heading (a line about
/// 20 m wide, perpendicular to the course). Tap or long-press both work: the long press uses the same
/// `LongPressGesture` → `DragGesture` → `MapProxy.convert` path as the route editor and the Markers map.
/// Saved as a `SavedRoute` with `trackData` (schema V6), auto-detect off, start = end = the line's center.
struct TrackEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @SceneStorage("ghostlane.userPickedRoute") private var userPickedRoute = false

    let route: SavedRoute?
    var onSaved: ((SavedRoute) -> Void)? = nil

    enum Target: Hashable {
        case startFinish
        case sector(Int)
        case newSector
    }

    enum Method: String, CaseIterable, Identifiable {
        case twoTaps = "Two taps"
        case pointHeading = "Point + heading"
        var id: String { rawValue }
    }

    @State private var name: String
    @State private var startFinish: TrackLine?
    @State private var sectors: [TrackLine]
    @State private var target: Target = .startFinish
    @State private var method: Method = .twoTaps
    @State private var pendingFirst: GeoPoint?
    @State private var heading: Double
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @FocusState private var nameFocused: Bool

    init(route: SavedRoute?, onSaved: ((SavedRoute) -> Void)? = nil) {
        self.route = route
        self.onSaved = onSaved
        let layout = route?.trackLayout
        _name = State(initialValue: route?.name ?? "")
        _startFinish = State(initialValue: layout?.startFinish)
        _sectors = State(initialValue: layout?.sectors ?? [])
        _heading = State(initialValue: layout?.startFinish.headingDegrees ?? 0)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && startFinish != nil
    }

    private var currentLine: TrackLine? {
        switch target {
        case .startFinish: return startFinish
        case .sector(let i): return sectors.indices.contains(i) ? sectors[i] : nil
        case .newSector: return nil
        }
    }

    private var targetTitle: String {
        switch target {
        case .startFinish: return "start/finish line"
        case .sector(let i): return "sector line \(i + 1)"
        case .newSector: return "new sector line"
        }
    }

    private var instruction: String {
        switch method {
        case .twoTaps:
            return pendingFirst == nil
                ? "Tap one edge of the track where the \(targetTitle) goes."
                : "Now tap the other edge."
        case .pointHeading:
            return "Tap the middle of the track for the \(targetTitle), then set the course heading. The line is 20 m wide."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Track name", text: $name, prompt: Text("Club circuit"))
                        .focused($nameFocused)
                        .ghostFormRow()
                }

                Section {
                    Picker("Line", selection: $target) {
                        Text("Start/finish").tag(Target.startFinish)
                        ForEach(sectors.indices, id: \.self) { i in
                            Text("S\(i + 1)").tag(Target.sector(i))
                        }
                        if sectors.count < TrackLayout.maxSectors && startFinish != nil {
                            Text("+ Sector").tag(Target.newSector)
                        }
                    }
                    .pickerStyle(.segmented)
                    .ghostFormRow()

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
                            flipCurrent()
                        } label: {
                            Label("Flip direction", systemImage: "arrow.up.arrow.down")
                        }
                        .disabled(currentLine == nil)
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
                    Text("Lines")
                } footer: {
                    Text("The arrow points the direction a lap counts. A crossing the other way never counts.")
                }

                if !sectors.isEmpty {
                    Section {
                        ForEach(sectors.indices, id: \.self) { i in
                            HStack {
                                Label("Sector line \(i + 1)", systemImage: "flag.2.crossed")
                                Spacer()
                                Button(role: .destructive) {
                                    removeSector(i)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Delete sector line \(i + 1)")
                            }
                            .ghostFormRow()
                        }
                    } header: {
                        Text("Sectors")
                    } footer: {
                        Text("Cross them in order. \(sectors.count) line\(sectors.count == 1 ? "" : "s") make\(sectors.count == 1 ? "s" : "") \(sectors.count + 1) sectors.")
                    }
                }

                Section {
                    Text(TrackCopy.accuracyNote)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .ghostFormRow()
                    if route != nil {
                        Text("Saved sessions keep the lap times they were timed with.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .ghostFormRow()
                    }
                } header: {
                    Text("Accuracy")
                }
            }
            .ghostList()
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                setupCamera()
                if !DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) { dismiss() }
            }
            .onChange(of: coordinator.active != nil) { _, driving in
                if !DriveSafety.canEditRoutes(driveActive: driving) { dismiss() }
            }
            .onChange(of: target) { _, _ in
                pendingFirst = nil
                if let line = currentLine { heading = line.headingDegrees }
            }
            .onChange(of: method) { _, _ in
                pendingFirst = nil
            }
            .ghostChrome(title: route == nil ? "New track" : "Edit track")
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
                    Annotation("Start/finish", coordinate: sf.center.coordinate, anchor: .center) {
                        directionArrow(sf.headingDegrees, color: Theme.accent)
                    }
                }
                ForEach(Array(sectors.enumerated()), id: \.offset) { item in
                    MapPolyline(coordinates: [item.element.a.coordinate, item.element.b.coordinate])
                        .stroke(Theme.ghost, lineWidth: 4)
                    Annotation("S\(item.offset + 1)", coordinate: item.element.center.coordinate, anchor: .center) {
                        directionArrow(item.element.headingDegrees, color: Theme.ghost)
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
            .accessibilityLabel(mapAccessibilityLabel)
        }
    }

    private var mapAccessibilityLabel: String {
        var parts = ["Track map, satellite view"]
        parts.append(startFinish == nil ? "no start/finish line yet" : "start/finish line set")
        if !sectors.isEmpty { parts.append("\(sectors.count) sector line\(sectors.count == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }

    private func directionArrow(_ degrees: Double, color: Color) -> some View {
        Image(systemName: "arrow.up.circle.fill")
            .font(.title2)
            .foregroundStyle(color, Theme.background)
            .rotationEffect(.degrees(degrees))
            .accessibilityHidden(true)
    }

    /// Same certain iOS 17 path as `MarkersView` / `RouteEditorView`.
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

    // MARK: Editing

    private var headingBinding: Binding<Double> {
        Binding(get: { heading }, set: { newValue in
            heading = newValue
            if method == .pointHeading, let line = currentLine {
                commit(TrackLine.across(center: line.center, headingDegrees: newValue))
            }
        })
    }

    private func place(_ point: GeoPoint) {
        nameFocused = false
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
            commit(TrackLine.across(center: point, headingDegrees: heading))
        }
    }

    private func placeAtMyLocation() {
        guard let loc = coordinator.lastLocation else { return }
        let here = GeoPoint(loc.coordinate)
        if method == .twoTaps, pendingFirst == nil {
            // One point only: a 20 m line across the current heading (or the slider's).
            let course = loc.course >= 0 ? loc.course : heading
            commit(TrackLine.across(center: here, headingDegrees: course))
        } else {
            place(here)
        }
    }

    private func commit(_ line: TrackLine) {
        switch target {
        case .startFinish:
            startFinish = line
        case .sector(let i):
            if sectors.indices.contains(i) { sectors[i] = line }
        case .newSector:
            guard sectors.count < TrackLayout.maxSectors else { return }
            sectors.append(line)
            target = .sector(sectors.count - 1)
        }
        heading = line.headingDegrees
    }

    private func flipCurrent() {
        guard let line = currentLine else { return }
        commit(line.flipped())
    }

    private func removeSector(_ index: Int) {
        guard sectors.indices.contains(index) else { return }
        sectors.remove(at: index)
        target = .startFinish
    }

    private func setupCamera() {
        if let center = startFinish?.center {
            camera = .camera(MapCamera(centerCoordinate: center.coordinate, distance: 900))
        } else if let loc = coordinator.lastLocation {
            camera = .camera(MapCamera(centerCoordinate: loc.coordinate, distance: 900))
        }
    }

    private func save() {
        guard let startFinish else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let layout = TrackLayout(startFinish: startFinish, sectors: sectors)
        let center = startFinish.center
        let saved: SavedRoute
        if let route {
            route.name = trimmed
            route.start = center
            route.end = center
            route.autoDetect = false
            route.trackLayout = layout
            saved = route
        } else {
            let new = SavedRoute(name: trimmed, startLabel: "Start/finish", endLabel: "Start/finish",
                                 start: center, end: center, geofenceRadius: 100, autoDetect: false)
            new.trackLayout = layout
            modelContext.insert(new)
            UserDefaults.standard.set(new.id.uuidString, forKey: "selectedRouteID")
            userPickedRoute = true
            saved = new
        }
        try? modelContext.save()
        coordinator.requestPermissions()
        coordinator.syncGeofences()
        onSaved?(saved)
        dismiss()
    }
}

/// Shared track-mode copy.
enum TrackCopy {
    static let accuracyNote = "Phone GPS updates about once a second and is accurate to about 3–5 m. Lap times are "
        + "interpolated between fixes, so they are good to roughly a tenth of a second; where exactly the line sits "
        + "on the ground is approximate."
}
