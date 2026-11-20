import SwiftData
import SwiftUI

/// History and the after-drive summary: the edit menu on a saved run (not a track session).
/// - Move to another route: refiled there and checked again (`DriveFiling.file`): it counts only if it started and
///   ended at that route's start and destination; the alternate group and best times follow from the new route.
/// - Make a new route from this drive: a bottom sheet with a name (start/end from the first/last fix).
/// - Mark as alternate of its route / Mark as usual path.
/// Every choice confirms in a sheet that slides up from the bottom (the confirmationDialog pattern used elsewhere).
@MainActor
struct DriveEditing: ViewModifier {
    let drive: Drive
    /// Called after a change, so the screen reloads its comparisons.
    var onChanged: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @State private var confirmMove = false
    @State private var confirmAlternate = false
    @State private var showingNewRoute = false
    @State private var message: String?

    private var mode: ActivityMode { drive.activity }
    private var noun: String { mode.noun(count: 1) }
    /// Other routes a run can move to (tracks hold lap sessions only).
    private var moveTargets: [SavedRoute] { routes.filter { !$0.isTrack && $0.id != drive.route?.id } }
    private var canEdit: Bool { !mode.isTrack && DriveSafety.canEditRoutes(driveActive: coordinator.active != nil) }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(Theme.card)
                        .task(id: message) {
                            AccessibilityNotification.Announcement(message).post()
                            try? await Task.sleep(nanoseconds: UInt64(StatusNoticePolicy.visibleSeconds * 1_000_000_000))
                            if !Task.isCancelled { self.message = nil }
                        }
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if !mode.isTrack { menu }
                }
            }
            .confirmationDialog("Move this \(noun) to another route?", isPresented: $confirmMove, titleVisibility: .visible) {
                ForEach(moveTargets, id: \.id) { route in
                    Button("Move to \(route.name)") { move(to: route) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It is checked again there: it counts toward that route's ghost only if it started and ended at that route's start and destination.")
            }
            .confirmationDialog(alternateTitle, isPresented: $confirmAlternate, titleVisibility: .visible) {
                if drive.alternateGroupId == nil {
                    Button("Mark as alternate") { markAlternate() }
                } else {
                    Button("Mark as usual path") { markUsual() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(drive.alternateGroupId == nil
                     ? "An alternate is timed against its own best and never replaces the usual path's ghost."
                     : "It is compared with the usual path again and can become your ghost if it counts and is fastest.")
            }
            .sheet(isPresented: $showingNewRoute) {
                NewRouteSheet(suggestedName: RouteFiling.suggestedName(mode: mode, date: drive.departure),
                              noun: noun,
                              declineTitle: "Cancel",
                              intro: "The new route starts where this \(noun) began and ends where it finished, and this \(noun) moves to it as its first run.",
                              onSave: { name in
                                  showingNewRoute = false
                                  makeRoute(named: name)
                              },
                              onDecline: { showingNewRoute = false })
            }
    }

    private var alternateTitle: String {
        drive.alternateGroupId == nil
            ? "Mark as an alternate of \(drive.route?.name ?? "its route")?"
            : "Mark as the usual path of \(drive.route?.name ?? "its route")?"
    }

    private var menu: some View {
        Menu {
            Button {
                confirmMove = true
            } label: {
                Label("Move to another route", systemImage: "arrow.triangle.swap")
            }
            .disabled(moveTargets.isEmpty)
            Button {
                showingNewRoute = true
            } label: {
                Label("Make a new route from this \(noun)", systemImage: "plus.circle")
            }
            .disabled(drive.breadcrumbs.count < 2)
            if drive.route != nil {
                Button {
                    confirmAlternate = true
                } label: {
                    if drive.alternateGroupId == nil {
                        Label("Mark as alternate of its route", systemImage: "arrow.triangle.branch")
                    } else {
                        Label("Mark as usual path", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                }
            }
        } label: {
            // Same 44 pt circle frame and contentShape as every round icon (`ToolbarCircleIcon`), so the glyph is
            // centered in the toolbar circle instead of riding high and right.
            ToolbarCircleIcon(systemName: "square.and.pencil")
        }
        .disabled(!canEdit)
        .accessibilityLabel("Edit this \(noun)")
        .accessibilityHint("Move it to another route, make a new route from it, or mark it as an alternate")
    }

    private func move(to route: SavedRoute) {
        guard canEdit else { return }
        DriveFiling.file(drive, under: route, context: modelContext)
        message = drive.countsTowardGhost(in: mode)
            ? "Moved to \(route.name). It counts there."
            : "Moved to \(route.name). It doesn't count there: it didn't start and end at that route's start and destination."
        onChanged()
    }

    private func markAlternate() {
        guard canEdit, let route = drive.route else { return }
        DriveFiling.file(drive, under: route, context: modelContext, forceAlternate: true)
        message = "Marked as an alternate of \(route.name)."
        onChanged()
    }

    private func markUsual() {
        guard canEdit else { return }
        DriveFiling.markUsualPath(drive, context: modelContext)
        message = "Marked as the usual path."
        onChanged()
    }

    private func makeRoute(named name: String) {
        guard canEdit else { return }
        let fallback = RouteFiling.suggestedName(mode: mode, date: drive.departure)
        guard let route = DriveFiling.makeRoute(from: drive, name: RouteFiling.cleanName(name, fallback: fallback),
                                                context: modelContext) else { return }
        coordinator.syncGeofences()
        message = "Saved \u{201C}\(route.name)\u{201D} with this \(noun) as its first run."
        onChanged()
    }
}
