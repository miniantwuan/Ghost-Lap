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
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
        }
    }

    @ViewBuilder
    private func historyContent(_ route: SavedRoute) -> some View {
        let drives = route.drives.sorted { $0.departure > $1.departure }
        let stats = route.stats
        let pathSummaries = AlternateRoutes.pathSummaries(drives.map {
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
            List {
            if let stats {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            historyTiles(stats)
                        }
                        VStack(spacing: 8) {
                            historyTiles(stats)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    Text("\(stats.count) drive\(stats.count == 1 ? "" : "s") counted"
                         + (NotCountedReason.summary(stoppedEarly: drives.filter { $0.savedAnyway }.count,
                                                     paused: drives.filter { !$0.ghostEligible && !$0.savedAnyway }.count)
                            .map { " " + $0 } ?? ""))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    Picker("Chart", selection: $chartMode) {
                        ForEach(ChartMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))

                    DurationChart(drives: drives.filter {
                                    AlternateRoutes.countsTowardGhost(eligible: $0.ghostEligible,
                                                                      groupId: $0.alternateGroupId)
                                }, mode: chartMode, bestID: stats.bestID)
                        .listRowBackground(Color.clear)
                }
            }
            if pathSummaries.contains(where: { $0.groupId != nil }) {
                Section {
                    ForEach(pathSummaries) { summary in
                        SegmentListRow(name: summary.title,
                                       bestDuration: summary.bestDuration,
                                       timedCount: summary.driveCount)
                            .listRowBackground(Theme.card)
                    }
                } header: {
                    SectionTitle("Paths")
                }
            }
            Section {
                if drives.isEmpty {
                    Text("No drives yet. Start one from the Drive tab, or leave your start area with auto-detect on.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(drives, id: \.id) { drive in
                    NavigationLink {
                        DriveDetailView(drive: drive)
                    } label: {
                        DriveRow(drive: drive, isBest: drive.id == stats?.bestID)
                    }
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = drive
                        }
                    }
                }
            } header: {
                SectionTitle("All drives")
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

    @ViewBuilder
    private func historyTiles(_ stats: RouteStats) -> some View {
        StatTile(title: "Ghost", value: TimeUtils.durationString(stats.best), color: Theme.good)
        StatTile(title: "Average", value: TimeUtils.durationString(stats.average))
        StatTile(title: "Worst", value: TimeUtils.durationString(stats.worst), color: Theme.behind)
    }
}

struct DriveRow: View {
    let drive: Drive
    let isBest: Bool

    var body: some View {
        HStack {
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
