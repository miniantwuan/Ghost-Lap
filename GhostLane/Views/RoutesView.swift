import SwiftUI
import SwiftData

/// Routes tab: list, add, edit, delete and "Add return trip".
struct RoutesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @Query(sort: \SavedSegment.createdAt) private var segments: [SavedSegment]
    @Query(sort: \Drive.departure, order: .reverse) private var drives: [Drive]
    @State private var editing: SavedRoute?
    @State private var showingNew = false
    @State private var showingNewTrack = false
    /// A drive started while an editor was open: the editor was closed and its unsaved edits were not kept.
    @State private var editorClosedByDrive = false
    @State private var pendingDelete: SavedRoute?
    @State private var showingSettings = false
    /// Counts, ghosts, distances and segment bests are for the selected mode (the start button's).
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""

    private var appMode: AppMode {
        AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }
    private var mode: ActivityMode { appMode.activity }
    private var modeRoutes: [SavedRoute] { routes.filter { $0.isVisible(in: appMode) } }

    /// No adding, editing, deleting or copying routes while a drive is being timed (typing while driving).
    private var locked: Bool { !DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) }

    var body: some View {
        NavigationStack {
            List {
                if modeRoutes.isEmpty {
                    EmptyStateView(systemImage: "point.3.connected.trianglepath.dotted",
                                   title: appMode == .track ? "Add a track" : "Add your commute",
                                   message: appMode == .track
                                     ? "Tap its start/finish line on a map, add up to 3 sector lines, and name it."
                                     : "Pick a start and destination. Ghost Lap times every run between them.",
                                   actionTitle: appMode == .track ? "Set up a track" : "Add your commute",
                                   actionEnabled: !locked) {
                        if appMode == .track { showingNewTrack = true } else { showingNew = true }
                    }
                        .listRowBackground(Color.clear)
                }
                ForEach(modeRoutes, id: \.id) { route in
                    Button {
                        editing = route
                    } label: {
                        routeRow(route)
                    }
                    .disabled(locked)
                    .accessibilityHint(locked
                                       ? "Routes are locked while a drive is being timed"
                                       : "Opens the editor for this route")
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = route
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(locked)
                    }
                    .contextMenu {
                        Button { editing = route } label: { Label("Edit", systemImage: "pencil") }
                            .disabled(locked)
                        if !route.isTrack {
                            Button { createReturn(of: route) } label: {
                                Label("Add return trip", systemImage: "arrow.uturn.backward")
                            }
                            .disabled(locked)
                        }
                        Button(role: .destructive) { pendingDelete = route } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(locked)
                    }
                }
                Section("Segments") {
                    Text(SegmentCopy.explanation)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)

                    ForEach(segments, id: \.id) { segment in
                        NavigationLink {
                            SegmentDetailView(segment: segment, locked: locked)
                        } label: {
                            segmentRow(segment)
                        }
                        .listRowBackground(Theme.card)
                        .accessibilityHint("Opens this segment's best time and ranked list")
                    }
                }
            }
            .onChange(of: locked) { _, nowLocked in
                if nowLocked {
                    if showingNew || showingNewTrack || editing != nil { editorClosedByDrive = true }
                    showingNew = false
                    showingNewTrack = false
                    editing = nil
                    pendingDelete = nil
                } else {
                    editorClosedByDrive = false
                }
            }
            .ghostList()
            .tabRootScrollMargin()
            .onAppear { SegmentCleanup.run(in: modelContext) }
            .ghostChrome(title: "Routes")
            .adBanner(.routes)
            .confirmationDialog("Delete this route?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible,
                                presenting: pendingDelete) { route in
                Button("Delete route", role: .destructive) { delete(route) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This also deletes the drives saved on this route.")
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Settings: defaults, the tutorial, Remove Ads, Restore Purchases and the Privacy Policy.
                    Button {
                        showingSettings = true
                    } label: {
                        ToolbarCircleIcon(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier(AccessibilityID.settingsButton)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingNew = true
                        } label: {
                            Label("New route", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        Button {
                            showingNewTrack = true
                        } label: {
                            Label("New track", systemImage: ActivityMode.track.systemImage)
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(locked)
                    .accessibilityLabel("Add route or track")
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showingNew) {
                RouteEditorView(route: nil)
            }
            .sheet(isPresented: $showingNewTrack) {
                TrackEditorView(route: nil)
            }
            .sheet(isPresented: Binding(
                get: { editing != nil },
                set: { if !$0 { editing = nil } }
            )) {
                if let editing, editing.isTrack {
                    TrackEditorView(route: editing)
                } else {
                    RouteEditorView(route: editing)
                }
            }
            .optionalTopInset(enabled: locked) {
                Text(editorClosedByDrive
                     ? DriveSafety.routesLockedMessage + " " + DriveSafety.editorClosedMessage
                     : DriveSafety.routesLockedMessage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card)
            }
        }
    }

    private func routeRow(_ route: SavedRoute) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(route.name)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(routeSubtitle(route))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { routeMeta(route) }
                    VStack(alignment: .leading, spacing: 2) { routeMeta(route) }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func segmentRow(_ segment: SavedSegment) -> some View {
        let ranks: [SegmentRanking] = SegmentMatching.rankings(
            start: segment.start,
            end: segment.end,
            drives: drives.filter { ActivityMode.matches($0.activityRaw, mode) }
                .map { ($0.id, $0.route?.name ?? "Route", $0.departure, $0.breadcrumbs) }
        )
        SegmentListRow(name: segment.name,
                       bestDuration: ranks.first?.duration,
                       timedCount: ranks.count,
                       mode: mode)
    }

    @ViewBuilder
    private func routeMeta(_ route: SavedRoute) -> some View {
        if route.isTrack {
            trackMeta(route)
        } else {
            commuteMeta(route)
        }
    }

    private func routeSubtitle(_ route: SavedRoute) -> String {
        if let layout = route.trackLayout {
            let sectors = layout.sectors.count
            return "Track · start/finish line" + (sectors == 0 ? "" : " + \(sectors) sector line\(sectors == 1 ? "" : "s")")
        }
        return "\(route.startLabel.isEmpty ? "Start" : route.startLabel) → \(route.endLabel.isEmpty ? "Destination" : route.endLabel)"
    }

    /// Track rows always show track sessions and laps, whatever mode is selected (laps compare only within track mode).
    @ViewBuilder
    private func trackMeta(_ route: SavedRoute) -> some View {
        let sessions = route.drives(for: .track).count
        Text("\(sessions) \(ActivityMode.track.noun(count: sessions))")
        if let best = ModeFiltering.bestTrackLap(route.drives(for: .track))?.lap.duration {
            Text("Best lap \(LapFormat.time(best))")
        }
    }

    @ViewBuilder
    private func commuteMeta(_ route: SavedRoute) -> some View {
        let count = route.drives(for: mode).count
        Text("\(count) \(mode.noun(count: count))")
        if let best = route.stats(for: mode)?.best {
            Text("Ghost \(TimeUtils.durationString(best))")
        }
        if let meters = RouteDistance.medianMeters(route.drives.filter { $0.countsTowardGhost(in: mode) }.map(\.distanceMeters)) {
            Text(RouteDistance.milesString(meters))
        }
    }

    private func delete(_ route: SavedRoute) {
        guard !locked else { return }
        modelContext.delete(route)
        try? modelContext.save()
        coordinator.syncGeofences()
    }

    private func createReturn(of route: SavedRoute) {
        guard !locked else { return }
        let draft = RouteEditPolicy.returnTrip(name: route.name,
                                               startLabel: route.startLabel,
                                               endLabel: route.endLabel,
                                               start: route.start,
                                               end: route.end,
                                               geofenceRadius: route.geofenceRadius,
                                               autoDetect: route.autoDetect)
        let reverse = SavedRoute(name: draft.name,
                                 startLabel: draft.startLabel,
                                 endLabel: draft.endLabel,
                                 start: draft.start,
                                 end: draft.end,
                                 geofenceRadius: draft.geofenceRadius,
                                 autoDetect: draft.autoDetect)
        modelContext.insert(reverse)
        try? modelContext.save()
        coordinator.syncGeofences()
    }
}
