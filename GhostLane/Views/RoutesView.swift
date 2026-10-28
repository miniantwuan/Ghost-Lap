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

    var body: some View {
        NavigationStack {
            List {
                if routes.isEmpty {
                    EmptyStateView(systemImage: "point.3.connected.trianglepath.dotted",
                                   title: "Add your commute",
                                   message: "Pick a start and destination. Ghost Lane times every run between them.")
                        .listRowBackground(Color.clear)
                }
                ForEach(routes, id: \.id) { route in
                    Button {
                        selectedRouteID = route.id.uuidString
                    } label: {
                        routeRow(route)
                    }
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(route)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button {
                            editing = route
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(Theme.ghost)
                    }
                    .contextMenu {
                        Button { editing = route } label: { Label("Edit", systemImage: "pencil") }
                        Button { createReturn(of: route) } label: {
                            Label("Create return trip", systemImage: "arrow.uturn.backward")
                        }
                        Button(role: .destructive) { delete(route) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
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
                        Text("Best \(TimeUtils.durationString(best))")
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
        if coordinator.active?.routeID == route.id { coordinator.cancelDrive() }
        modelContext.delete(route)
        try? modelContext.save()
        coordinator.syncGeofences()
    }

    private func createReturn(of route: SavedRoute) {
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
