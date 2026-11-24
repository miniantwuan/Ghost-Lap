import SwiftUI
import SwiftData
import MapKit

/// Markers tab: the user's own tagged map markers, plus recurring weekday/time patterns that can filter by tag.
struct MarkersView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \PoliceSighting.timestamp, order: .reverse) private var sightings: [PoliceSighting]
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var pendingDelete: PoliceSighting?
    @State private var editing: MarkerEditItem?
    @State private var filter: MarkerFilter = .all
    @State private var mapCenter: GeoPoint?
    @State private var customDraft = ""

    private let analyzer = SightingAnalyzer()
    /// Captured on appear and once a minute, never as a `let Date()` on the View
    /// (that would be a new instant every time the struct is recreated).
    @State private var now = Date()
    @State private var catalog = MarkerCatalog.empty
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var visibleSightings: [PoliceSighting] {
        let ids = Set(resolvedCatalog.visibleIDs)
        return sightings.filter { ids.contains($0.id) }
    }

    // Patterns use every stored marker, including ones hidden after 90 days.
    private var patterns: [SightingPattern] { resolvedCatalog.patterns }

    /// First frame can run before onAppear has written `catalog`; use the stable
    /// @State `now` without writing @State from the body.
    private var resolvedCatalog: MarkerCatalog {
        if catalog == .empty {
            return MarkerCatalog.make(records: sightings.map(\.record), filter: filter, now: now,
                                      analyzer: analyzer)
        }
        return catalog
    }

    /// Fingerprint of stored rows that affect visibility or patterns. Used to
    /// refresh the catalog only when the data actually changed.
    private var sightingSignature: String {
        sightings.map {
            "\($0.id.uuidString)|\($0.timestamp.timeIntervalSince1970)|\($0.isPinned)|"
            + "\($0.markerTag.storageRaw)|\($0.markerTag.customLabel ?? "")"
        }.joined(separator: ";")
    }

    private func refreshCatalog(at date: Date) {
        let snapped = MarkerCatalog.coarseNow(date)
        if now != snapped { now = snapped }
        let next = MarkerCatalog.make(records: sightings.map(\.record), filter: filter, now: snapped,
                                      analyzer: analyzer)
        if catalog != next { catalog = next }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    map(height: CGFloat(MarkersMapLayout.height(containerHeight: Double(geo.size.height))))
                    // Outside the List, so the row runs edge to edge with the 16 pt content margin.
                    filterChips
                        .padding(.vertical, 6)
                    list
                }
            }
            .ghostChrome(title: "Markers")
            .settingsGearToolbar()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Drop at center") { dropAtCenter() }
                        .disabled(mapCenter == nil)
                        .accessibilityLabel("Drop a marker at the map center")
                        .accessibilityHint("Places a marker using your last-used tag. You can change the tag after.")
                }
            }
            .confirmationDialog("Delete this marker?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible,
                                presenting: pendingDelete) { sighting in
                Button("Delete marker", role: .destructive) {
                    modelContext.delete(sighting)
                    try? modelContext.save()
                    coordinator.refreshPatterns()
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This marker will be removed from this phone.")
            }
            .sheet(item: $editing) { item in
                if let sighting = sightings.first(where: { $0.id == item.id }) {
                    MarkerEditSheet(sighting: sighting) {
                        try? modelContext.save()
                        coordinator.refreshPatterns()
                    }
                }
            }
            .onAppear {
                refreshCatalog(at: Date())
                #if DEBUG
                if UITestLaunch.appStoreScene == .markers {
                    let mid = UITestAppStoreDemo.drivePoint(elapsed: 300, speed: UITestAppStoreDemo.driveLiveSpeed)
                    camera = .region(MKCoordinateRegion(
                        center: mid.coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.04)))
                }
                #endif
            }
            .onReceive(clock) { refreshCatalog(at: $0) }
            .onChange(of: filter) { _, _ in refreshCatalog(at: now) }
            .onChange(of: sightingSignature) { _, _ in refreshCatalog(at: now) }
        }
    }

    private func map(height: CGFloat) -> some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                UserAnnotation()
                ForEach(visibleSightings.prefix(50), id: \.id) { sighting in
                    Marker(sighting.markerTag.displayName,
                           systemImage: sighting.markerTag.systemImage,
                           coordinate: sighting.location.coordinate)
                        .tint(sighting.markerTag.color.opacity(
                            MarkerExpiry.opacity(pinned: sighting.isPinned,
                                                 timestamp: sighting.timestamp,
                                                 now: now)))
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            // Frequency is explicit so this cannot silently fire every frame. A following
            // userLocation camera still jitters; only record a center that moved at least 5 m
            // so the presenting tree is not re-rendered on every tick (21cb384, test15).
            .onMapCameraChange(frequency: .continuous) { context in
                let point = GeoPoint(context.camera.centerCoordinate)
                if LiveMapCamera.shouldRecordCenter(previous: mapCenter, new: point) {
                    mapCenter = point
                }
            }
            .simultaneousGesture(dropPinGesture(proxy))
            .frame(height: height)
            .accessibilityLabel("Markers map")
        }
    }

    /// Certain iOS 17 path: `LongPressGesture` has no location, so it is sequenced
    /// before a zero-distance `DragGesture` whose location is converted with
    /// `MapProxy.convert(_:from:)`, the same path as the route editor. There is no
    /// certain iOS 17 API that gives a long-press location on SwiftUI `Map` directly.
    /// "Drop at center" is the fallback if a press cannot be converted.
    private func dropPinGesture(_ proxy: MapProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.5)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag) = value,
                      let location = drag?.location,
                      let coordinate = proxy.convert(location, from: .local) else { return }
                coordinator.dropMarker(at: GeoPoint(coordinate))
            }
    }

    private func dropAtCenter() {
        guard let mapCenter else { return }
        coordinator.dropMarker(at: mapCenter)
    }

    private var list: some View {
        List {
            Section {
                noteCard
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section {
                if patterns.isEmpty {
                    Text("No patterns yet. A spot counts after 2 of the last 4 markers on the same weekday and around the same time, for the same tag.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(patterns) { pattern in
                    Button {
                        camera = .region(MKCoordinateRegion(
                            center: pattern.center.coordinate,
                            span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("\(pattern.tag.displayName) · \(analyzer.weekdayName(pattern.weekday)) · \(pattern.hits)/\(pattern.outOf)",
                                  systemImage: pattern.tag.systemImage)
                                .font(.headline)
                                .foregroundStyle(pattern.tag.color)
                            Text(analyzer.summary(for: pattern, nearHere: false))
                                .font(.subheadline)
                                .foregroundStyle(Theme.textPrimary)
                            Text("\(pattern.totalReports) marker\(pattern.totalReports == 1 ? "" : "s") at this spot in total")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(pattern.tag.displayName), \(analyzer.weekdayName(pattern.weekday)), \(pattern.hits) of \(pattern.outOf)")
                    .accessibilityHint("Shows this pattern on the map")
                    .listRowBackground(Theme.card)
                }
            } header: {
                SectionTitle("Recurring patterns")
            }

            Section {
                if visibleSightings.isEmpty {
                    Text(emptyListCopy)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(visibleSightings.prefix(50), id: \.id) { s in
                    let tag = s.markerTag
                    Button {
                        camera = .region(MKCoordinateRegion(
                            center: s.location.coordinate,
                            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: tag.systemImage)
                                .foregroundStyle(tag.color)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tag.displayName)
                                    .foregroundStyle(Theme.textPrimary)
                                Text(s.isPinned ? "Pinned" : MarkerExpiry.ageLabel(timestamp: s.timestamp, now: now))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Button {
                                s.isPinned.toggle()
                                try? modelContext.save()
                                coordinator.refreshPatterns()
                            } label: {
                                Image(systemName: s.isPinned ? "pin.fill" : "pin")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(s.isPinned ? Theme.accent : Theme.textSecondary)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(s.isPinned ? "Unpin" : "Pin")
                            .accessibilityHint(s.isPinned
                                               ? "Pinned markers stay on the map past 90 days."
                                               : "Pin this marker so it stays on the map past 90 days.")
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(MarkerExpiry.accessibilityLabel(tag: tag, pinned: s.isPinned,
                                                                        timestamp: s.timestamp, now: now))
                    .accessibilityHint("Shows this marker on the map")
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = s
                        }
                        Button("Edit", systemImage: "pencil") {
                            editing = MarkerEditItem(id: s.id)
                        }
                        .tint(Theme.ghost)
                    }
                }
            } header: {
                SectionTitle("Recent markers")
            } footer: {
                if !visibleSightings.isEmpty {
                    Text("Swipe a marker to edit or delete it. Pin a marker so it stays on the map past 90 days. Unpinned markers older than 90 days are hidden from the map and list, but they stay on this phone and still count in recurring patterns.")
                }
            }
        }
        .ghostList()
        .tabRootScrollMargin()
    }

    private var emptyListCopy: String {
        if sightings.isEmpty {
            return "Drop a marker during a session, touch and hold this map, or use Drop at center."
        }
        if filter == .all {
            return "Every unpinned one-off marker is older than 90 days and is hidden. Pin a new one to keep it on the map, or drop a new marker."
        }
        return "No \(filter.title.lowercased()) markers are visible. Try All, or drop a new marker."
    }

    private var filterChips: some View {
        // Two ChipRows so every chip, including Construction, is fully visible at rest
        // on a 6.9" phone. A single row mid-cut the last visible chip.
        let filters = Array(MarkerFilter.allCases)
        let split = (filters.count + 1) / 2
        return VStack(alignment: .leading, spacing: 8) {
            chipRow(Array(filters.prefix(split)))
            chipRow(Array(filters.suffix(from: split)))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter markers by tag")
    }

    private func chipRow(_ items: [MarkerFilter]) -> some View {
        ChipRow {
            ForEach(items) { item in
                let selected = filter == item
                Button {
                    filter = item
                } label: {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(selected ? Theme.accent : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.cardStroke, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
            }
        }
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.ghost)
            Text("Based only on your own markers. Ghost Lap has no shared or live data, so no warning does not mean no police. Obey posted limits and local laws, and don't use the app in ways that distract you.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .ghostCard(tint: Theme.ghost.opacity(0.35))
    }
}

/// Plain `Identifiable` handle for the edit sheet, so presentation does not
/// depend on SwiftData `@Model` Identifiable conformance.
private struct MarkerEditItem: Identifiable, Hashable {
    let id: UUID
}

/// Tag and pin editor. Shown from the Markers tab, never as a modal on Drive.
private struct MarkerEditSheet: View {
    @Bindable var sighting: PoliceSighting
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var customDraft: String = ""
    @State private var picked: MarkerTag = .police

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(MarkerTag.presets, id: \.storageRaw) { tag in
                        Button {
                            picked = tag
                            sighting.markerTag = tag
                        } label: {
                            HStack {
                                Label(tag.displayName, systemImage: tag.systemImage)
                                    .foregroundStyle(tag.color)
                                Spacer()
                                if picked == tag {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .listRowBackground(Theme.card)
                        .accessibilityAddTraits(picked == tag ? [.isSelected, .isButton] : [.isButton])
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Custom")
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        TextField("Label", text: $customDraft)
                            .foregroundStyle(Theme.textPrimary)
                            .submitLabel(.done)
                            .onSubmit { applyCustom() }
                            .accessibilityLabel("Custom marker label")
                        Button("Use this label") { applyCustom() }
                            .disabled(customDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .frame(minHeight: 44)
                    }
                    .listRowBackground(Theme.card)
                } header: {
                    SectionTitle("Tag")
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { sighting.isPinned },
                        set: { sighting.isPinned = $0 }
                    )) {
                        Label(sighting.isPinned ? "Pinned, stays on the map" : "Pin this marker",
                              systemImage: sighting.isPinned ? "pin.fill" : "pin")
                    }
                    .listRowBackground(Theme.card)
                    .tint(Theme.accent)
                    Text(sighting.isPinned
                         ? "Pinned markers stay on the map and still count in patterns. They never fade."
                         : "Unpinned markers older than 90 days are hidden from the map and list. They stay on this phone and still count in recurring patterns.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
            }
            .ghostList()
            .ghostChrome(title: "Edit marker")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave()
                        dismiss()
                    }
                }
            }
            .onAppear {
                picked = sighting.markerTag
                if picked.isCustom { customDraft = picked.displayName }
            }
            .onDisappear { onSave() }
        }
    }

    private func applyCustom() {
        let tag = MarkerTag.custom(MarkerTag.sanitizeLabel(customDraft))
        picked = tag
        sighting.markerTag = tag
    }
}
