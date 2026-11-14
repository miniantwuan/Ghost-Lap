import SwiftUI
import SwiftData
import Charts

/// History tab: ghost / average / worst, charts of duration vs departure time, and the list of drives.
struct HistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var chartMode: ChartMode = .timeOfDay
    @State private var showingNewRoute = false
    @State private var pendingDelete: Drive?
    /// All / Drive / Walk / Run / Track. Stats never mix modes (see `HistoryModeFilter.statsMode`).
    @State private var modeFilter: HistoryModeFilter = .all
    @AppStorage(ActivityMode.storageKey) private var modeRaw: String = ActivityMode.drive.rawValue

    enum ChartMode: String, CaseIterable, Identifiable {
        case timeOfDay = "By departure time"
        case overTime = "Over time"
        var id: String { rawValue }
    }

    private var route: SavedRoute? { routes.selected(selectedRouteID) }

    var body: some View {
        NavigationStack {
            Group {
                if let route {
                    historyContent(route)
                } else {
                    ScrollView {
                        EmptyStateView(systemImage: "chart.xyaxis.line",
                                       title: "No route yet",
                                       message: "Add a route to start building history.",
                                       actionTitle: "Add your commute") {
                            showingNewRoute = true
                        }
                            .ghostCard()
                            .padding(16)
                    }
                }
            }
            .ghostChrome(title: "History")
            .adBanner(.history)
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
        }
    }

    @ViewBuilder
    private func historyContent(_ route: SavedRoute) -> some View {
        let allDrives = route.drives.sorted { $0.departure > $1.departure }
        let drives = allDrives.filter { modeFilter.includes($0.activityRaw) }
        // A track's stats are always its laps (laps compare only within track mode on the same track).
        let statsMode: ActivityMode = route.isTrack ? ActivityMode.track : modeFilter.statsMode(selected: ActivityMode.selected(raw: modeRaw))
        let modeDrives = allDrives.filter { ActivityMode.matches($0.activityRaw, statsMode) }
        let stats = route.stats(for: statsMode)
        let bestIDs = Self.bestIDs(route)
        let pathSummaries = AlternateRoutes.pathSummaries(modeDrives.map {
            AlternateRoutes.PathDrive(id: $0.id,
                                      duration: $0.duration,
                                      ghostEligible: $0.ghostEligible,
                                      groupId: $0.alternateGroupId,
                                      splitMeters: $0.splitMeters,
                                      rejoinMeters: $0.rejoinMeters)
        })
        VStack(spacing: 0) {
            RoutePickerBar(routes: routes, selectedID: $selectedRouteID)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 8)
            Picker("Mode", selection: $modeFilter) {
                ForEach(HistoryModeFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            List {
            if let stats {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            historyTiles(stats, mode: statsMode)
                        }
                        VStack(spacing: 8) {
                            historyTiles(stats, mode: statsMode)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    Text(countedLine(stats, mode: statsMode)
                         + (NotCountedReason.summary(stoppedEarly: modeDrives.filter { $0.savedAnyway }.count,
                                                     paused: modeDrives.filter { !$0.ghostEligible && !$0.savedAnyway }.count)
                            .map { " " + $0 } ?? ""))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    // The chart plots whole runs; track stats are per lap, so a track has no chart (no blank band).
                    if !statsMode.isTrack {
                        Picker("Chart", selection: $chartMode) {
                            ForEach(ChartMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))

                        DurationChart(drives: modeDrives.filter { $0.countsTowardGhost(in: statsMode) },
                                      mode: chartMode, bestID: stats.bestID)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            if !statsMode.isTrack, pathSummaries.contains(where: { $0.groupId != nil }) {
                Section {
                    ForEach(pathSummaries) { summary in
                        SegmentListRow(name: summary.title,
                                       bestDuration: summary.bestDuration,
                                       timedCount: summary.driveCount,
                                       mode: statsMode)
                            .listRowBackground(Theme.card)
                    }
                } header: {
                    SectionTitle("Paths")
                }
            }
            Section {
                if drives.isEmpty {
                    Text(modeFilter == .all || modeFilter == .drive
                         ? "No drives yet. Start one from the Drive tab, or leave your start area with auto-detect on."
                         : "No \(statsMode.noun(count: 2)) yet. Long-press Start on the Drive tab to pick \(statsMode.title).")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(drives, id: \.id) { drive in
                    NavigationLink {
                        DriveDetailView(drive: drive)
                    } label: {
                        DriveRow(drive: drive, isBest: drive.id == bestIDs[drive.activity])
                    }
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = drive
                        }
                    }
                }
            } header: {
                SectionTitle(modeFilter == .all ? "All drives" : "All \(statsMode.noun(count: 2))")
            }
        }
        .ghostList()
        .confirmationDialog("Delete this drive?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { drive in
            Button("Delete drive", role: .destructive) {
                modelContext.delete(drive)
                try? modelContext.save()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This drive will be removed from History.")
        }
            }
    }

    /// The ghost of each mode, so every row is compared only with its own mode.
    private static func bestIDs(_ route: SavedRoute) -> [ActivityMode: UUID] {
        var result: [ActivityMode: UUID] = [:]
        for mode in ActivityMode.allCases {
            if let id = route.stats(for: mode)?.bestID { result[mode] = id }
        }
        return result
    }

    /// Track stats are per lap (best / average / worst lap, tenths); every other mode is per run.
    @ViewBuilder
    private func historyTiles(_ stats: RouteStats, mode: ActivityMode) -> some View {
        if mode.isTrack {
            StatTile(title: "Best lap", value: LapFormat.time(stats.best), color: Theme.good)
            StatTile(title: "Average lap", value: LapFormat.time(stats.average))
            StatTile(title: "Worst lap", value: LapFormat.time(stats.worst), color: Theme.behind)
        } else {
            StatTile(title: "Ghost", value: TimeUtils.durationString(stats.best), color: Theme.good)
            StatTile(title: "Average", value: TimeUtils.durationString(stats.average))
            StatTile(title: "Worst", value: TimeUtils.durationString(stats.worst), color: Theme.behind)
        }
    }

    private func countedLine(_ stats: RouteStats, mode: ActivityMode) -> String {
        if mode.isTrack {
            return "\(stats.count) lap\(stats.count == 1 ? "" : "s") counted (out-laps and in-laps are never counted)"
        }
        return "\(stats.count) \(mode.noun(count: stats.count)) counted"
    }
}

struct DriveRow: View {
    let drive: Drive
    let isBest: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: drive.activity.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24)
                .accessibilityLabel(drive.activity.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(drive.departure.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Left \(drive.departure.formatted(date: .omitted, time: .shortened)) · arrived \(drive.arrival.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if let reason = drive.notCountedReason {
                    Text(reason.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.warning)
                }
            }
            Spacer()
            if drive.activity.isTrack {
                trackTrailing
            } else {
                runTrailing
            }
        }
    }

    /// Track session: its best lap and lap count; "BEST LAP" when it holds the track's best lap.
    private var trackTrailing: some View {
        let laps = drive.laps
        return VStack(alignment: .trailing, spacing: 3) {
            Text(LapFormat.time(LapStats.best(laps)?.duration))
                .font(.system(.body, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(isBest ? Theme.good : Theme.textPrimary)
            Text(isBest ? "BEST LAP" : "\(laps.count) LAP\(laps.count == 1 ? "" : "S")")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(isBest ? Theme.good : Theme.textSecondary)
        }
    }

    private var runTrailing: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(TimeUtils.durationString(drive.duration))
                .font(.system(.body, design: .rounded).weight(.bold))
                .foregroundStyle(isBest ? Theme.good : Theme.textPrimary)
            if isBest {
                Text("GHOST")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(Theme.good)
            } else if drive.alternateGroupId != nil {
                Text("ALTERNATE")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// Scatter chart of duration (minutes) against departure time of day (hours) or date.
struct DurationChart: View {
    let drives: [Drive]
    let mode: HistoryView.ChartMode
    let bestID: UUID
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 268

    private struct Dot: Identifiable {
        let id: UUID
        let hourOfDay: Double
        let date: Date
        let minutes: Double
        let isBest: Bool
        let dayType: String

        func series(for mode: HistoryView.ChartMode) -> String {
            if isBest { return "Ghost" }
            switch mode {
            case .timeOfDay: return dayType
            case .overTime: return "Drive"
            }
        }
    }

    private var dots: [Dot] {
        let cal = Calendar.current
        return drives.map { d in
            Dot(id: d.id,
                hourOfDay: TimeUtils.minuteOfDay(d.departure, calendar: cal) / 60,
                date: d.departure,
                minutes: d.duration / 60,
                isBest: d.id == bestID,
                dayType: DayType.of(d.departure, calendar: cal).label.capitalized)
        }
    }

    var body: some View {
        let dots = self.dots
        let minY = max(0, (dots.map { $0.minutes }.min() ?? 0) - 5)
        let maxY = (dots.map { $0.minutes }.max() ?? 60) + 5
        Group {
        switch mode {
        case .timeOfDay:
            let minX = max(0, ((dots.map { $0.hourOfDay }.min() ?? 6) - 0.5).rounded(.down))
            let maxX = min(24, ((dots.map { $0.hourOfDay }.max() ?? 10) + 0.5).rounded(.up))
            Chart(dots) { dot in
                PointMark(x: .value("Departure hour", dot.hourOfDay),
                          y: .value("Duration (min)", dot.minutes))
                    .foregroundStyle(by: .value("Kind", dot.series(for: mode)))
                    .symbol(by: .value("Kind", dot.series(for: mode)))
                    .symbolSize(dot.isBest ? 140 : 60)
            }
            .chartForegroundStyleScale([
                "Ghost": Theme.good,
                "Weekday": Theme.accent,
                "Weekend": Theme.ghost
            ])
            .chartSymbolScale([
                "Ghost": BasicChartSymbolShape.plus,
                "Weekday": BasicChartSymbolShape.circle,
                "Weekend": BasicChartSymbolShape.diamond
            ])
            .chartLegend(position: .bottom, alignment: .leading)
            .chartXScale(domain: minX...max(maxX, minX + 1))
            .chartYScale(domain: minY...maxY)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine().foregroundStyle(Theme.chartGrid)
                    AxisValueLabel {
                        if let h = value.as(Double.self) {
                            Text(TimeUtils.clockString(minuteOfDay: h * 60)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .chartYAxisLabel("minutes")
        case .overTime:
            Chart(dots) { dot in
                PointMark(x: .value("Date", dot.date),
                          y: .value("Duration (min)", dot.minutes))
                    .foregroundStyle(by: .value("Kind", dot.series(for: mode)))
                    .symbol(by: .value("Kind", dot.series(for: mode)))
                    .symbolSize(dot.isBest ? 140 : 60)
                LineMark(x: .value("Date", dot.date),
                         y: .value("Duration (min)", dot.minutes))
                    .foregroundStyle(Theme.accent.opacity(0.35))
                    .interpolationMethod(.monotone)
            }
            .chartForegroundStyleScale([
                "Ghost": Theme.good,
                "Drive": Theme.accent
            ])
            .chartSymbolScale([
                "Ghost": BasicChartSymbolShape.plus,
                "Drive": BasicChartSymbolShape.circle
            ])
            .chartLegend(position: .bottom, alignment: .leading)
            .chartYScale(domain: minY...maxY)
            .chartYAxisLabel("minutes")
        }
        }
        .frame(height: chartHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    private var chartAccessibilityLabel: String {
        let n = dots.count
        if n == 0 { return "Drive duration chart. No drives yet." }
        switch mode {
        case .timeOfDay:
            return "Drive duration by departure time, \(n) drive\(n == 1 ? "" : "s"). Ghost is a plus, weekdays are circles, weekends are diamonds."
        case .overTime:
            return "Drive duration over time, \(n) drive\(n == 1 ? "" : "s"). Ghost is a plus; other drives are circles."
        }
    }
}
