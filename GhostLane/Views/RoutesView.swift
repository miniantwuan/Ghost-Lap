import SwiftUI
import SwiftData

/// Routes tab: list, add, edit, delete and "create return trip".
struct RoutesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var editing: SavedRoute?
    @State private var showingNew = false
    /// A drive started while an editor was open: the editor was closed and its unsaved edits were not kept.
    @State private var editorClosedByDrive = false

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
                        guard !locked else { return }
                        editing = route
                    } label: {
                        routeRow(route)
                    }
                    .accessibilityHint("Opens the editor for this route")
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(route)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(locked)
                        Button {
                            editing = route
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(Theme.ghost)
                        .disabled(locked)
                    }
                    .contextMenu {
                        Button { selectedRouteID = route.id.uuidString } label: {
                            Label("Use this route", systemImage: "checkmark.circle")
                        }
                        Button { editing = route } label: { Label("Edit", systemImage: "pencil") }
                            .disabled(locked)
                        Button { createReturn(of: route) } label: {
                            Label("Create return trip", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(locked)
                        Button(role: .destructive) { delete(route) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(locked)
                    }
                }
            }
            .onChange(of: locked) { _, nowLocked in
                if nowLocked {
                    if showingNew || editing != nil { editorClosedByDrive = true }
                    showingNew = false
                    editing = nil
                } else {
                    editorClosedByDrive = false
                }
            }
            .listStyle(.insetGrouped)
            .ghostScreen()
            .navigationTitle("Routes")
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
            .safeAreaInset(edge: .top, spacing: 0) {
                if locked {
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
            .safeAreaInset(edge: .bottom) {
                Text("Tip: long-press a route to create the return trip, so your evening commute gets its own ghost.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
        }
    }

    private func routeRow(_ route: SavedRoute) -> some View {
        HStack(spacing: 12) {
            Image(systemName: route.id.uuidString == (routes.selected(selectedRouteID)?.id.uuidString ?? "")
                  ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(route.name)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("\(route.startLabel.isEmpty ? "Start" : route.startLabel) → \(route.endLabel.isEmpty ? "Destination" : route.endLabel)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 10) {
                    Text("\(route.drives.count) drive\(route.drives.count == 1 ? "" : "s")")
                    if let best = route.stats?.best {
                        Text("Ghost \(TimeUtils.durationString(best))")
                    }
                    Text(String(format: "%.0f mi straight-line", route.start.distance(to: route.end) / 1609.344))
                }
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if route.autoDetect {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(Theme.ghost)
            }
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
        let reverse = SavedRoute(name: "\(route.name) (return)",
                                 startLabel: route.endLabel,
                                 endLabel: route.startLabel,
                                 start: route.end,
                                 end: route.start,
                                 geofenceRadius: route.geofenceRadius,
                                 autoDetect: route.autoDetect)
        modelContext.insert(reverse)
        try? modelContext.save()
        coordinator.syncGeofences()
    }
}
