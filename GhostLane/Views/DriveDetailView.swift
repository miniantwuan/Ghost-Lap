import SwiftUI
import SwiftData
import MapKit

/// After-drive summary and History detail: speed heatmap, time, distance, speeds, vs ghost.
struct DriveDetailView: View {
    let drive: Drive
    @State private var points: [BreadcrumbPoint] = []
    @State private var strokes: [HeatmapStroke] = []
    @State private var trackStats: DriveTrackStats?
    @State private var camera: MapCameraPosition = .automatic

    private var isBest: Bool {
        drive.route?.stats?.bestID == drive.id
    }

    private var otherBest: TimeInterval? {
        drive.route?.drives.filter { $0.ghostEligible && $0.id != drive.id }.map(\.duration).min()
    }

    private var standing: GhostStanding {
        DriveTrack.standing(duration: drive.duration,
                            ghostEligible: drive.ghostEligible,
                            thisIsBest: isBest,
                            otherBest: otherBest)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Map(position: $camera, interactionModes: [.pan, .zoom]) {
                    ForEach(strokes) { stroke in
                        MapPolyline(coordinates: stroke.points.map(\.coordinate))
                            .stroke(speedColor(stroke.bucket), lineWidth: 5)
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
                .mapControls {
                    MapCompass()
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityLabel("Route map, path colored by speed from slow to fast")

                speedLegend

                if points.isEmpty {
                    Text("No GPS breadcrumb was recorded for this drive.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(title: "Time", value: TimeUtils.durationString(drive.duration),
                             color: isBest ? Theme.good : Theme.textPrimary)
                    StatTile(title: "Distance", value: RouteDistance.milesString(drive.distanceMeters))
                    StatTile(title: "Average", value: DriveTrack.speedString(metersPerSecond: trackStats?.averageSpeedMps))
                    StatTile(title: "Top speed", value: DriveTrack.speedString(metersPerSecond: trackStats?.topSpeedMps))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(DriveTrack.standingTitle(standing).uppercased())
                        .font(.caption.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(Theme.textSecondary)
                    Text(DriveTrack.standingDetail(standing))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(standingColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .ghostCard(tint: (isBest ? Theme.good : Theme.ghost).opacity(0.45))

                Text("Left \(drive.departure.formatted(date: .omitted, time: .shortened)) · arrived \(drive.arrival.formatted(date: .omitted, time: .shortened)) · \(drive.departure.formatted(.dateTime.weekday(.wide)))")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)

                Text(drive.wasAutoStarted ? "Started automatically by the start geofence." : "Started manually.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if let reason = drive.notCountedReason {
                    Text(reason.label + ". " + reason.detail)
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
            strokes = DriveTrack.heatmapStrokes(points: points)
            trackStats = DriveTrack.stats(points: points,
                                          duration: drive.duration,
                                          distanceMeters: drive.distanceMeters)
            if let region = MapRegions.fitting(points.map(\.geo)) {
                camera = .region(region)
            }
        }
    }

    private var speedLegend: some View {
        HStack(spacing: 8) {
            Text("Slow")
            HStack(spacing: 0) {
                ForEach(SpeedBucket.allCases, id: \.self) { bucket in
                    Rectangle().fill(speedColor(bucket))
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            Text("Fast")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed colors, slow to fast")
    }

    private var standingColor: Color {
        switch standing {
        case .firstGhost, .newGhost: return Theme.good
        case .versusGhost(let delta):
            switch GhostDeltaStyle.state(delta) {
            case .ahead: return Theme.good
            case .even: return Theme.textPrimary
            case .behind: return Theme.warning
            }
        case .notCounted: return Theme.warning
        case .none: return Theme.textPrimary
        }
    }

    private func speedColor(_ bucket: SpeedBucket) -> Color {
        let rgb = bucket.rgb
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// Sheet shown when a drive ends on the Drive tab.
struct DriveSummarySheet: View {
    let result: DriveResult
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var drive: Drive?

    var body: some View {
        NavigationStack {
            Group {
                if let drive {
                    DriveDetailView(drive: drive)
                } else {
                    fallback
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { load() }
    }

    private var fallback: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result.wasBest ? "New ghost" : "Drive saved")
                .font(.title2.weight(.bold))
                .foregroundStyle(result.wasBest ? Theme.good : Theme.textPrimary)
            Text(TimeUtils.durationString(result.duration))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            if let note = result.note {
                Text(note).font(.footnote).foregroundStyle(Theme.warning)
            }
            if let best = result.previousBest {
                Text("Previous ghost \(TimeUtils.durationString(best))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ghostScreen()
        .navigationTitle(result.routeName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load() {
        guard let id = result.driveID else { return }
        let descriptor = FetchDescriptor<Drive>(predicate: #Predicate<Drive> { $0.id == id })
        drive = try? modelContext.fetch(descriptor).first
    }
}
