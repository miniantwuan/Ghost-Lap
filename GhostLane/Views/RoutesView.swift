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
    /// A drive started while an editor was open: the editor was closed and its unsaved edits were not kept.
    @State private var editorClosedByDrive = false
    @State private var pendingDelete: SavedRoute?

    /// No adding, editing, deleting or copying routes while a drive is being timed (typing while driving).
    private var locked: Bool { !DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) }

    var body: some View {
        NavigationStack {
            List {
                if routes.isEmpty {
                    EmptyStateView(systemImage: "point.3.connected.trianglepath.dotted",
                                   title: "Add your commute",
                                   message: "Pick a start and destination. Ghost Lap times every run between them.",
                                   actionTitle: "Add your commute",
                                   actionEnabled: !locked) {
                        showingNew = true
                    }
                        .listRowBackground(Color.clear)
                }
                ForEach(routes, id: \.id) { route in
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
                        Button { createReturn(of: route) } label: {
                            Label("Add return trip", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(locked)
                        Button(role: .destructive) { pendingDelete = route } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(locked)
                    }
                }
                if !segments.isEmpty {
                    Section("Segments") {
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
            }
            .onChange(of: locked) { _, nowLocked in
                if nowLocked {
                    if showingNew || editing != nil { editorClosedByDrive = true }
                    showingNew = false
                    editing = nil
                    pendingDelete = nil
                } else {
                    editorClosedByDrive = false
                }
            }
            .ghostList()
            .ghostChrome(title: "Routes")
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingNew = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(locked)
                    .accessibilityLabel("Add route")
                }
            }
            .sheet(isPresented: $showingNew) {
                RouteEditorView(route: nil)
            }
            .sheet(isPresented: Binding(
                get: { editing != nil },
                set: { if !$0 { editing = nil } }
            )) {
                RouteEditorView(route: editing)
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
                Text("\(route.startLabel.isEmpty ? "Start" : route.startLabel) → \(route.endLabel.isEmpty ? "Destination" : route.endLabel)")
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
        let ranks = SegmentMatching.rankings(
            start: segment.start,
            end: segment.end,
            drives: drives.map { ($0.id, $0.route?.name ?? "Route", $0.departure, $0.breadcrumbs) }
        )
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(segment.name)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let best = ranks.first {
                    Text("Best \(TimeUtils.durationString(best.duration)) · \(best.routeName) · \(best.departure.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No drive has passed this stretch yet")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segmentAccessibility(segment, ranks: ranks))
    }

    private func segmentAccessibility(_ segment: SavedSegment, ranks: [SegmentRanking]) -> String {
        if let best = ranks.first {
            return "\(segment.name), best \(TimeUtils.durationString(best.duration)), from \(best.routeName), \(best.departure.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))"
        }
        return "\(segment.name), no drive has passed this stretch yet"
    }

    @ViewBuilder
    private func routeMeta(_ route: SavedRoute) -> some View {
        Text("\(route.drives.count) drive\(route.drives.count == 1 ? "" : "s")")
        if let best = route.stats?.best {
            Text("Ghost \(TimeUtils.durationString(best))")
        }
        if let meters = RouteDistance.medianMeters(route.drives.filter { $0.ghostEligible }.map(\.distanceMeters)) {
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
