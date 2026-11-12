import SwiftUI
import SwiftData
import MapKit

/// Reports tab (internal type still SightingsView): the user's own reports on a map, plus recurring weekday/time patterns.
struct SightingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \PoliceSighting.timestamp, order: .reverse) private var sightings: [PoliceSighting]
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var pendingDelete: PoliceSighting?

    private let analyzer = SightingAnalyzer()

    var body: some View {
        NavigationStack {
            let records = sightings.map { $0.record }
            let patterns = analyzer.patterns(for: records, now: Date())

            GeometryReader { geo in
                VStack(spacing: 0) {
                    Map(position: $camera, interactionModes: [.pan, .zoom]) {
                        UserAnnotation()
                        ForEach(sightings.prefix(50), id: \.id) { sighting in
                            Marker(sighting.timestamp.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
                                   systemImage: "exclamationmark.shield.fill",
                                   coordinate: sighting.location.coordinate)
                                .tint(Theme.warning)
                        }
                    }
                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                    .mapControls {
                        MapUserLocationButton()
                        MapCompass()
                    }
                    .frame(height: max(420, geo.size.height * 0.48))
                    .accessibilityLabel("Reports map")

                    List {
                        Section {
                            noteCard
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        }

                        Section {
                            if patterns.isEmpty {
                                Text("No patterns yet. A spot counts after 2 of the last 4 reports on the same weekday and around the same time.")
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
                                        Text("\(analyzer.weekdayName(pattern.weekday)) · \(pattern.hits)/\(pattern.outOf)")
                                            .font(.headline)
                                            .foregroundStyle(Theme.warning)
                                        Text(analyzer.summary(for: pattern, nearHere: false))
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.textPrimary)
                                        Text("\(pattern.totalReports) report\(pattern.totalReports == 1 ? "" : "s") at this spot in total")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows this pattern on the map")
                                .listRowBackground(Theme.card)
                            }
                        } header: {
                            SectionTitle("Recurring patterns")
                        }

                        Section {
                            if sightings.isEmpty {
                                Text("Tap \"Report police\" on the Drive tab whenever you spot one.")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSecondary)
                                    .listRowBackground(Color.clear)
                            }
                            ForEach(sightings.prefix(50), id: \.id) { s in
                                Button {
                                    camera = .region(MKCoordinateRegion(
                                        center: s.location.coordinate,
                                        span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
                                } label: {
                                    HStack {
                                        Text(s.timestamp.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                                            .foregroundStyle(Theme.textPrimary)
                                        Spacer()
                                        Text(String(format: "%.4f, %.4f", s.latitude, s.longitude))
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows this report on the map")
                                .listRowBackground(Theme.card)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        pendingDelete = s
                                    }
                                }
                            }
                        } header: {
                            SectionTitle("Recent reports")
                        } footer: {
                            if !sightings.isEmpty {
                                Text("Swipe a report to delete it.")
                            }
                        }
                    }
                    .ghostList()
                    .confirmationDialog("Delete this report?",
                                        isPresented: Binding(get: { pendingDelete != nil },
                                                             set: { if !$0 { pendingDelete = nil } }),
                                        titleVisibility: .visible,
                                        presenting: pendingDelete) { sighting in
                        Button("Delete report", role: .destructive) {
                            modelContext.delete(sighting)
                            try? modelContext.save()
                            coordinator.refreshPatterns()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: { _ in
                        Text("This report will be removed from this phone.")
                    }
                }
            }
            .ghostChrome(title: "Reports")
        }
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.ghost)
            Text("Based only on your own reports. Ghost Lap has no shared or live data, so no warning does not mean no police. Obey posted limits and local laws, and don't use the app in ways that distract you while driving.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .ghostCard(tint: Theme.ghost.opacity(0.35))
    }
}
