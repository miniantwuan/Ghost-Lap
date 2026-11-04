import SwiftUI
import SwiftData
import MapKit

/// One drive: the breadcrumb on a map, timing facts, and an optional overlay of the best run (the ghost).
struct DriveDetailView: View {
    let drive: Drive
    @State private var points: [BreadcrumbPoint] = []
    @State private var ghostPoints: [BreadcrumbPoint] = []
    @State private var showGhost = true
    @State private var camera: MapCameraPosition = .automatic

    private var isBest: Bool {
        guard let route = drive.route, let stats = route.stats else { return false }
        return stats.bestID == drive.id
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Map(position: $camera) {
                    if showGhost && !ghostPoints.isEmpty {
                        MapPolyline(coordinates: ghostPoints.coordinates)
                            .stroke(Theme.ghost.opacity(0.8), lineWidth: 3)
                    }
                    if points.count > 1 {
                        MapPolyline(coordinates: points.coordinates)
                            .stroke(Theme.accent, lineWidth: 4)
                    }
                    if let first = points.first {
                        Marker("Start", systemImage: "flag.fill", coordinate: first.geo.coordinate)
                            .tint(Theme.accent)
                    }
                    if let last = points.last, points.count > 1 {
                        Marker("End", systemImage: "flag.checkered", coordinate: last.geo.coordinate)
                            .tint(Theme.good)
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                if points.isEmpty {
                    Text("No GPS breadcrumb was recorded for this drive.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                if (drive.route?.drives.count ?? 0) > 1 && !isBest {
                    Toggle("Show ghost (best run) on map", isOn: $showGhost)
                        .tint(Theme.ghost)
                        .ghostCard()
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(title: "Duration", value: TimeUtils.durationString(drive.duration),
                             color: isBest ? Theme.good : Theme.textPrimary)
                    StatTile(title: "Distance", value: String(format: "%.1f mi", drive.distanceMeters / 1609.344))
                    StatTile(title: "Departed", value: drive.departure.formatted(date: .omitted, time: .shortened))
                    StatTile(title: "Arrived", value: drive.arrival.formatted(date: .omitted, time: .shortened))
                    StatTile(title: "Day", value: drive.departure.formatted(.dateTime.weekday(.wide)))
                    StatTile(title: "Avg speed", value: avgSpeed)
                }
                Text(drive.wasAutoStarted ? "Started automatically by the start geofence." : "Started manually.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if !drive.ghostEligible {
                    Text("Ghost Lane was away during this run, so it can't be your ghost or best run.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(16)
        }
        .ghostScreen()
        .navigationTitle(drive.departure.formatted(.dateTime.month(.abbreviated).day()))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            points = drive.breadcrumbs
            if let route = drive.route,
               let best = route.ghostDrive,
               best.id != drive.id {
                ghostPoints = best.breadcrumbs
            }
            let all = (points + ghostPoints).map { $0.geo }
            if let region = MapRegions.fitting(all) {
                camera = .region(region)
            }
        }
    }

    private var avgSpeed: String {
        guard drive.duration > 0 else { return "–" }
        let mph = (drive.distanceMeters / 1609.344) / (drive.duration / 3600)
        return String(format: "%.0f mph", mph)
    }
}
