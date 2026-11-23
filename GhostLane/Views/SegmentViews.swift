import SwiftUI
import SwiftData

/// Shared row for the Segments sheet and the Routes tab: name, best time, how many drives were timed.
struct SegmentListRow: View {
    let name: String
    let bestDuration: TimeInterval?
    let timedCount: Int
    /// Wording only ("drives" / "walks" / "runs"); the caller already ranked runs of this mode.
    var mode: ActivityMode = .drive

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var subtitle: String {
        if let bestDuration {
            return "Best \(TimeUtils.durationString(bestDuration)) · \(drivesTimed)"
        }
        return "No \(mode.noun(count: 2)) timed yet"
    }

    private var accessibilityText: String {
        if let bestDuration {
            return "\(name), best \(TimeUtils.durationString(bestDuration)), \(drivesTimed)"
        }
        return "\(name), no \(mode.noun(count: 2)) timed yet"
    }

    private var drivesTimed: String {
        "\(timedCount) \(mode.noun(count: timedCount)) timed"
    }
}

/// Times for every saved segment, opened from the compact Segments row on the summary.
struct DriveSegmentsSheet: View {
    let drive: Drive
    let points: [BreadcrumbPoint]
    @Query(sort: \SavedSegment.createdAt) private var allSegments: [SavedSegment]
    @Query(sort: \Drive.departure, order: .reverse) private var drives: [Drive]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DriveCoordinator.self) private var coordinator
    @State private var pendingDelete: SavedSegment?

    private var locked: Bool { coordinator.active != nil }

    /// Splits and segment times compare this run only with runs of its own mode.
    private var mode: ActivityMode { drive.activity }

    private var ghostPoints: [BreadcrumbPoint] {
        drive.route?.drives
            .filter { $0.countsTowardGhost(in: mode) && $0.id != drive.id }
            .min(by: { $0.duration < $1.duration })?
            .breadcrumbs ?? []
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
                    Text(SegmentCopy.explanation(for: mode))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)

                    ForEach(allSegments, id: \.id) { segment in
                        NavigationLink {
                            SegmentDetailView(segment: segment, locked: locked)
                        } label: {
                            segmentRow(segment)
                        }
                        .listRowBackground(Theme.card)
                        .accessibilityHint("Opens ranked times for this stretch")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = segment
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
            .onAppear { SegmentCleanup.run(in: modelContext) }
            .confirmationDialog("Delete this segment?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible,
                                presenting: pendingDelete) { segment in
                Button("Delete segment", role: .destructive) { delete(segment) }
                Button("Cancel", role: .cancel) {}
            } message: { segment in
                Text(SessionNoun.removedFromEvery(mode, name: segment.name))
            }
        }
    }

    @ViewBuilder
    private func segmentRow(_ segment: SavedSegment) -> some View {
        let ranks: [SegmentRanking] = rankings(for: segment)
        SegmentListRow(name: segment.name,
                       bestDuration: ranks.first?.duration,
                       timedCount: ranks.count,
                       mode: mode)
    }

    private func rankings(for segment: SavedSegment) -> [SegmentRanking] {
        SegmentMatching.rankings(
            start: segment.start,
            end: segment.end,
            drives: drives.filter { $0.alternateGroupId == nil && ActivityMode.matches($0.activityRaw, mode) }.map { ($0.id, $0.route?.name ?? "Route", $0.departure, $0.breadcrumbs) }
        )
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

/// Ranked times for one segment, opened from the Segments list or the Routes tab.
struct SegmentDetailView: View {
    @Bindable var segment: SavedSegment
    let locked: Bool
    @Query(sort: \Drive.departure, order: .reverse) private var drives: [Drive]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    /// Rankings are for the selected mode (the start button's), never mixed.
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""

    private var mode: ActivityMode {
        AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey)).activity
    }

    private var rankings: [SegmentRanking] {
        SegmentMatching.rankings(
            start: segment.start,
            end: segment.end,
            drives: drives.filter { $0.alternateGroupId == nil && ActivityMode.matches($0.activityRaw, mode) }.map { ($0.id, $0.route?.name ?? "Route", $0.departure, $0.breadcrumbs) }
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
            Section("Best \(mode.noun(count: 1))") {
                if let best = rankings.first {
                    LabeledContent("Time", value: TimeUtils.durationString(best.duration))
                        .ghostFormRow()
                    LabeledContent("From", value: best.routeName)
                        .ghostFormRow()
                    LabeledContent("Date", value: best.departure.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .ghostFormRow()
                    LabeledContent("\(mode.title)s timed", value: "\(rankings.count)")
                        .ghostFormRow()
                    LabeledContent(SpeedDisplay.averageTitle(mode),
                                   value: SpeedDisplay.string(metersPerSecond: best.averageSpeedMps, mode: mode))
                        .ghostFormRow()
                } else {
                    Text("No saved \(mode.noun(count: 1)) has passed this stretch yet.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                }
            }
            if !rankings.isEmpty {
                Section("Times") {
                    ForEach(Array(rankings.enumerated()), id: \.element.driveID) { index, row in
                        rankingRow(index: index, row: row)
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
            Text(SessionNoun.removedFromEvery(mode, name: segment.name))
        }
    }

    private func rankingRow(index: Int, row: SegmentRanking) -> some View {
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
