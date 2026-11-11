import SwiftUI
import SwiftData
import Charts

/// "Leave" tab: how long it usually takes if you leave now, whether waiting helps,
/// and a timeline of predicted arrival by departure minute.
struct PlanView: View {
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var now = Date()
    @State private var showingNewRoute = false
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 220
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    private var route: SavedRoute? { routes.selected(selectedRouteID) }
    private let calendar = Calendar.current

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    RoutePickerBar(routes: routes, selectedID: $selectedRouteID)
                    if let route {
                        content(for: route)
                    } else {
                        EmptyStateView(systemImage: "clock.arrow.circlepath",
                                       title: "No route yet",
                                       message: "Add a route and log a few drives to get leave-time predictions.",
                                       actionTitle: "Add your commute") {
                            showingNewRoute = true
                        }
                            .ghostCard()
                    }
                }
                .padding(16)
            }
            .ghostChrome(title: "Leave")
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
            .onReceive(clock) { now = $0 }
            .onAppear { now = Date() }
        }
    }

    @ViewBuilder
    private func content(for route: SavedRoute) -> some View {
        let engine = PredictionEngine(drives: route.records, calendar: calendar)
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
                           message: "No \(DayType.of(now, calendar: calendar).label) drives on this route yet. Log a few and predictions will show up here.")
                .ghostCard()
        }
    }

    private func nowCard(prediction: DurationPrediction, arrival: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("If you leave now")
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
        if p.isLowConfidence {
            return "Low confidence: no \(type) drives close to this time of day, so this is a plain average of \(p.sampleCount) \(type) drives."
        }
        return "Typically within ±\(TimeUtils.durationString(p.spread)). Based on \(p.sampleCount) \(type) drives, weighted toward this time of day and the same weekday."
    }

    private func adviceCard(_ advice: LeaveAdvice?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Wait or go?")
            if let advice {
                Text("Leave in \(advice.minutesFromNow) min and you'll typically arrive at about the same time.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Depart \(advice.departure.formatted(date: .omitted, time: .shortened)) → arrive \(advice.arrival.formatted(date: .omitted, time: .shortened)) (leaving now: \(advice.arrivalIfLeaveNow.formatted(date: .omitted, time: .shortened)))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.ghost)
            } else {
                Text("Leaving now is as good as it gets for the next hour. Waiting won't get you there any earlier.")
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
