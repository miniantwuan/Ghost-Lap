import SwiftUI
import SwiftData

/// Times and splits for one drive, opened from the compact Segments row on the summary.
struct DriveSegmentsSheet: View {
    let drive: Drive
    let points: [BreadcrumbPoint]
    @Query(sort: \SavedSegment.createdAt) private var allSegments: [SavedSegment]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @State private var pendingDelete: SavedSegment?

    private var locked: Bool { coordinator.active != nil }

    private var ghostPoints: [BreadcrumbPoint] {
        drive.route?.drives
            .filter { $0.ghostEligible && $0.id != drive.id }
            .min(by: { $0.duration < $1.duration })?
            .breadcrumbs ?? []
    }

    private var matches: [(segment: SavedSegment, pass: SegmentPass)] {
        allSegments.compactMap { segment in
            guard let pass = SegmentMatching.match(points: points, start: segment.start, end: segment.end) else {
                return nil
            }
            return (segment, pass)
        }
    }

    private var splits: [CheckpointSplit] {
        (drive.route?.checkpoints ?? []).map { pin in
            SegmentMatching.split(id: pin.id, name: pin.name, pin: pin.geo,
                                  drive: points, ghost: ghostPoints)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if matches.isEmpty {
                        Text("Touch and hold the drive's line on the map to drop two pins. The stretch between them becomes a named segment.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(matches, id: \.segment.id) { item in
                        segmentRow(item.segment, pass: item.pass)
                            .listRowBackground(Theme.card)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDelete = item.segment
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .disabled(locked)
                            }
                    }
                } header: {
                    Text("Segments")
                }

                if !splits.isEmpty {
                    Section("Checkpoints") {
                        ForEach(splits, id: \.id) { split in
                            splitRow(split)
                                .listRowBackground(Theme.card)
                        }
                    }
                }
            }
            .ghostList()
            .ghostChrome(title: "Segments")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Delete this segment?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible,
                                presenting: pendingDelete) { segment in
                Button("Delete segment", role: .destructive) { delete(segment) }
                Button("Cancel", role: .cancel) {}
            } message: { segment in
                Text("\(segment.name) will be removed from every drive.")
            }
        }
    }

    private func segmentRow(_ segment: SavedSegment, pass: SegmentPass) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if locked {
                Text(segment.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("Name", text: Binding(
                    get: { segment.name },
                    set: { segment.name = $0; try? modelContext.save() }
                ))
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityLabel("Segment name")
            }
            HStack(spacing: 12) {
                Text(TimeUtils.durationString(pass.duration))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Text("Avg \(DriveTrack.speedString(metersPerSecond: pass.averageSpeedMps))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(segment.name), \(TimeUtils.durationString(pass.duration)), average \(DriveTrack.speedString(metersPerSecond: pass.averageSpeedMps))")
    }

    private func splitRow(_ split: CheckpointSplit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(split.name)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Text(split.elapsed.map { TimeUtils.durationString($0) } ?? "Missed")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                if let delta = split.delta {
                    Text(TimeUtils.signedDeltaString(delta) + " " + GhostDeltaStyle.caption(delta))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(splitColor(delta))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if split.ghostElapsed == nil, split.elapsed != nil {
                    Text("No ghost split")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(splitAccessibility(split))
    }

    private func splitColor(_ delta: TimeInterval) -> Color {
        switch GhostDeltaStyle.state(delta) {
        case .ahead: return Theme.good
        case .even: return Theme.textPrimary
        case .behind: return Theme.behind
        }
    }

    private func splitAccessibility(_ split: CheckpointSplit) -> String {
        var label = split.name
        if let elapsed = split.elapsed {
            label += ", split \(TimeUtils.durationString(elapsed))"
        } else {
            label += ", missed"
        }
        if let delta = split.delta {
            label += ", \(GhostDeltaStyle.spoken(delta))"
        }
        return label
    }

    private func delete(_ segment: SavedSegment) {
        modelContext.delete(segment)
        try? modelContext.save()
        pendingDelete = nil
    }
}

/// Ranked times for one segment, opened from the Routes tab.
struct SegmentDetailView: View {
    @Bindable var segment: SavedSegment
    let locked: Bool
    @Query(sort: \Drive.departure, order: .reverse) private var drives: [Drive]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var rankings: [SegmentRanking] {
        SegmentMatching.rankings(
            start: segment.start,
            end: segment.end,
            drives: drives.map { ($0.id, $0.route?.name ?? "Route", $0.departure, $0.breadcrumbs) }
        )
    }

    var body: some View {
        List {
            Section("Name") {
                TextField("Name", text: $segment.name)
                    .disabled(locked)
                    .onChange(of: segment.name) { _, _ in try? modelContext.save() }
                    .ghostFormRow()
            }
            Section("Best") {
                if let best = rankings.first {
                    LabeledContent("Time", value: TimeUtils.durationString(best.duration))
                        .ghostFormRow()
                    LabeledContent("From", value: best.routeName)
                        .ghostFormRow()
                    LabeledContent("Date", value: best.departure.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .ghostFormRow()
                    LabeledContent("Average", value: DriveTrack.speedString(metersPerSecond: best.averageSpeedMps))
                        .ghostFormRow()
                } else {
                    Text("No saved drive has passed this stretch yet.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                }
            }
            if !rankings.isEmpty {
                Section("Times") {
                    ForEach(Array(rankings.enumerated()), id: \.element.driveID) { index, row in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.body.weight(.bold).monospacedDigit())
                                .foregroundStyle(index == 0 ? Theme.good : Theme.textSecondary)
                                .frame(width: 28, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.routeName)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(row.departure.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 8)
                            Text(TimeUtils.durationString(row.duration))
                                .font(.body.weight(.bold).monospacedDigit())
                                .foregroundStyle(index == 0 ? Theme.good : Theme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .listRowBackground(Theme.card)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(index + 1), \(row.routeName), \(row.departure.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())), \(TimeUtils.durationString(row.duration))")
                    }
                }
            }
        }
        .ghostList()
        .ghostChrome(title: segment.name)
        .toolbar {
            if !locked {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .confirmationDialog("Delete this segment?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete segment", role: .destructive) {
                modelContext.delete(segment)
                try? modelContext.save()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(segment.name) will be removed from every drive.")
        }
    }
}
