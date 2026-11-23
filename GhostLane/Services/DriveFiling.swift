import Foundation
import SwiftData

/// Applies `RouteFiling` to saved runs: move a run to another route, make a new route from it, mark it as an
/// alternate (or back to the usual path). Everything is recomputed from the run's own track: eligibility, the
/// alternate group and, through the route's queries, best times and the ghost. No schema change: it only sets
/// existing `Drive` fields and the `route` relationship.
@MainActor
enum DriveFiling {
    static func candidates(_ routes: [SavedRoute]) -> [RouteFiling.Candidate] {
        routes.map { RouteFiling.Candidate(id: $0.id, name: $0.name, geometry: $0.geometry, isTrack: $0.isTrack) }
    }

    /// Puts `drive` under `route` and recomputes it there. `forceAlternate` marks it as an alternate even when no
    /// branch is detected. Saves the context.
    static func file(_ drive: Drive, under route: SavedRoute, context: ModelContext, forceAlternate: Bool = false,
                     sessionHadDestination: Bool = true) {
        let mode = drive.activity
        let points = drive.breadcrumbs
        let hadHole = RouteFiling.trackHadHole(ghostEligible: drive.ghostEligible, savedAnyway: drive.savedAnyway,
                                               countOverride: drive.countOverride)
        // The route's usual path and branches, never including this run itself.
        let others = route.drives(for: mode).filter { $0.id != drive.id }
        let usual = ModeFiltering.ghost(others, mode: mode)?.breadcrumbs ?? []
        var prototypes: [UUID: (points: [BreadcrumbPoint], duration: Double)] = [:]
        for prior in others {
            guard let g = prior.alternateGroupId else { continue }
            if prototypes[g].map({ prior.duration < $0.duration }) ?? true {
                prototypes[g] = (prior.breadcrumbs, prior.duration)
            }
        }
        let existing = prototypes.map { AlternateRoutes.ExistingBranch(groupId: $0.key, points: $0.value.points) }
        let typical = DrivePolicy.typicalDuration(of: ModeFiltering.records(others, mode: mode).map(\.duration))
        let filed = RouteFiling.refile(points: points, duration: drive.duration, trackHadHole: hadHole,
                                       countOverride: drive.countOverride, route: route.geometry,
                                       typicalDuration: typical, usual: usual, existing: existing,
                                       forceAlternate: forceAlternate, policy: mode.policy,
                                       sessionHadDestination: sessionHadDestination)
        drive.route = route
        drive.ghostEligible = filed.ghostEligible
        drive.savedAnyway = filed.savedAnyway
        drive.alternateGroupId = filed.alternateGroupId
        drive.splitMeters = filed.splitMeters
        drive.rejoinMeters = filed.rejoinMeters
        try? context.save()
    }

    /// A new route from the run's first and last fix (default circle size, auto-detect on, like a new route), with
    /// this run as its first run (the ghost if it counts). Returns the route, or nil for a run with no track.
    @discardableResult
    static func makeRoute(from drive: Drive, name: String, context: ModelContext) -> SavedRoute? {
        let points = drive.breadcrumbs
        guard let first = points.first?.geo, let last = points.last?.geo else { return nil }
        let route = SavedRoute(name: name, start: first, end: last)
        context.insert(route)
        // The route is made from this run's own start and end, so this run cannot have "stopped early".
        file(drive, under: route, context: context, sessionHadDestination: false)
        return route
    }

    /// "Mark as usual path": clears the alternate group (the run may become the ghost again if it counts).
    static func markUsualPath(_ drive: Drive, context: ModelContext) {
        drive.alternateGroupId = nil
        drive.splitMeters = nil
        drive.rejoinMeters = nil
        try? context.save()
    }
}
