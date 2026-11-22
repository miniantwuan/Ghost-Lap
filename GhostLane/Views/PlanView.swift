import SwiftUI
import SwiftData
import Charts

/// "Plan" tab (internal type still PlanView): how long it usually takes if you leave now, whether waiting helps,
/// and a timeline of predicted arrival by departure minute.
struct PlanView: View {
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    /// Predictions use only runs of the selected mode (the start button's): a walk never predicts a drive.
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""
    @State private var now = Date()
    @State private var showingNewRoute = false
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 220
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    private var appMode: AppMode {
        AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }
    /// Leave-time predictions are for commutes of the current mode: tracks are not offered here.
    private var commuteRoutes: [SavedRoute] { routes.filter { appMode != .track && $0.isVisible(in: appMode) } }
    private var route: SavedRoute? { commuteRoutes.selected(selectedRouteID) }
    private var mode: ActivityMode { appMode.activity }
    private let calendar = Calendar.current

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    if mode == .track {
                        EmptyStateView(systemImage: ActivityMode.track.systemImage,
                                       title: "No leave times on a track",
                                       message: "Track sessions are timed by lap. See them in History, or hold the center tab and switch to Drive or Walk/Run for leave-time predictions.")
                            .ghostCard()
                    } else {
                        RoutePickerBar(routes: commuteRoutes, selectedID: $selectedRouteID)
                    }
                    if mode == .track {
                        EmptyView()
                    } else if let route {
                        content(for: route)
                    } else {
                        EmptyStateView(systemImage: "clock.arrow.circlepath",
                                       title: "No route yet",
                                       message: "Add a route and log a few \(appMode.noun(count: 2)) to get leave-time predictions.",
                                       actionTitle: appMode == .drive ? "Add your commute" : "Add a route") {
                            showingNewRoute = true
                        }
                            .ghostCard()
                    }
                }
                .padding(16)
            }
            .tabRootScrollMargin()
            .ghostChrome(title: "Plan")
            .settingsGearToolbar()
            .adBanner(.plan)
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
            .onReceive(clock) { now = $0 }
            .onAppear { now = Date() }
        }
    }

    @ViewBuilder
    private func content(for route: SavedRoute) -> some View {
        let engine = PredictionEngine(drives: route.records(for: mode), calendar: calendar)
        if let prediction = engine.predictDuration(departingAt: now) {
            let arrival = now.addingTimeInterval(prediction.duration)
            nowCard(prediction: prediction, arrival: arrival)
            let advice = engine.leaveLaterAdvice(from: now)
            adviceCard(advice)
            let line = engine.timeline(from: now)
            if line.count > 1 {
                timelineCard(line: line, advice: advice)
            }
        } else {
            EmptyStateView(systemImage: "chart.xyaxis.line",
                           title: "Not enough data",
                           message: "No \(DayType.of(now, calendar: calendar).label) \(appMode.noun(count: 2)) on this route yet. Log a few and predictions will show up here.")
                .ghostCard()
        }
    }

    private func nowCard(prediction: DurationPrediction, arrival: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(appMode == .drive ? "If you leave now" : "If you leave now · \(appMode.title)")
            Text("It usually takes \(TimeUtils.durationString(prediction.duration))")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
            Text("Arrive around \(arrival.formatted(date: .omitted, time: .shortened))")
                .font(.headline)
                .foregroundStyle(Theme.accent)
            Text(detail(prediction))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .ghostCard()
    }

    private func detail(_ p: DurationPrediction) -> String {
        let type = DayType.of(now, calendar: calendar).label
        let noun = appMode.noun(count: p.sampleCount)
        if p.isLowConfidence {
            return "Rough guess: average of \(p.sampleCount) \(type) \(noun), none near this time."
        }
        return "Usually ±\(TimeUtils.durationString(p.spread)). From \(p.sampleCount) \(type) \(noun) near this time."
    }

    private func adviceCard(_ advice: LeaveAdvice?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Wait or go?")
            if let advice {
                Text("Leave in \(advice.minutesFromNow) min and you'll typically arrive at about the same time.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Leave \(advice.departure.formatted(date: .omitted, time: .shortened)), arrive \(advice.arrival.formatted(date: .omitted, time: .shortened)). Now: \(advice.arrivalIfLeaveNow.formatted(date: .omitted, time: .shortened)).")
                    .font(.subheadline)
                    .foregroundStyle(Theme.ghost)
            } else {
                Text("Go now. Waiting won't help for the next hour.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        .ghostCard(tint: Theme.ghost.opacity(0.4))
    }

    private func timelineCard(line: [TimelinePoint], advice: LeaveAdvice?) -> some View {
        let dayStart = calendar.startOfDay(for: now)
        func arrivalMinutes(_ p: TimelinePoint) -> Double {
            p.arrival.timeIntervalSince(dayStart) / 60
        }
        let values = line.map { arrivalMinutes($0) }
        let lo = (values.min() ?? 0) - 5
        let hi = (values.max() ?? 0) + 5
        let baseline = arrivalMinutes(line[0])
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Predicted arrival by departure")
            Chart {
                ForEach(line) { p in
                    LineMark(x: .value("Leave in (min)", Double(p.minutesFromNow)),
                             y: .value("Arrive", arrivalMinutes(p)))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Arrive if you leave now", baseline))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Theme.ghost)
                if let advice {
                    PointMark(x: .value("Leave in (min)", Double(advice.minutesFromNow)),
                              y: .value("Arrive", arrivalMinutes(line[min(advice.minutesFromNow, line.count - 1)])))
                        .symbolSize(110)
                        .foregroundStyle(Theme.good)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXScale(domain: 0...Double(line.count - 1))
            .chartXAxis {
                AxisMarks(values: .stride(by: 10)) { value in
                    AxisGridLine().foregroundStyle(Theme.chartGrid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("+\(Int(v))m").foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Theme.chartGrid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(TimeUtils.clockString(minuteOfDay: v)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .frame(height: chartHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(leaveChartLabel(line: line, advice: advice))
            Text("Dashed line = arrival if you leave now. Green dot = the latest departure that still arrives no later.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .ghostCard()
    }

    private func leaveChartLabel(line: [TimelinePoint], advice: LeaveAdvice?) -> String {
        if line.isEmpty { return "Predicted arrival chart. No data yet." }
        if let advice {
            return "Predicted arrival by departure, \(line.count) points. Best leave time is in \(advice.minutesFromNow) minutes."
        }
        return "Predicted arrival by departure time, \(line.count) points."
    }
}
