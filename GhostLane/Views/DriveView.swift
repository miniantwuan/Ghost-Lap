import SwiftUI
import SwiftData
import CoreLocation
import UIKit

/// Home tab: start/stop a drive, see the live ghost delta, and report police with one tap.
struct DriveView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var showReportToast = false
    @State private var now = Date()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var route: SavedRoute? { routes.selected(selectedRouteID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    Text(LocationAccessPolicy.openAppNote)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !coordinator.isAuthorized {
                        permissionCard
                    }
                    ForEach(coordinator.issues, id: \.self) { issue in
                        issueCard(issue)
                    }
                    if routes.isEmpty {
                        EmptyStateView(
                            systemImage: "map",
                            title: "No route yet",
                            message: "Add your commute on the Routes tab. Ghost Lane will time every run and race your best one.")
                            .ghostCard()
                    } else {
                        RoutePickerBar(routes: routes, selectedID: $selectedRouteID)
                        if let active = coordinator.active {
                            activeCard(active)
                        } else if let route {
                            idleCard(route)
                        }
                    }
                    if let result = coordinator.lastResult {
                        resultCard(result)
                    }
                    ForEach(coordinator.warnings) { warning in
                        warningCard(warning)
                    }
                    reportButton
                    if let msg = coordinator.statusMessage {
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(16)
            }
            .ghostScreen()
            .navigationTitle("Ghost Lane")
            .onReceive(clock) { now = $0 }
            .overlay(alignment: .top) {
                if showReportToast {
                    Text("Police report logged")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, 8)
                }
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            GhostShape()
                .fill(Theme.accent)
                .frame(width: 24, height: 28)
            Text("Race your best run.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Location access")
            Text(LocationAccessPolicy.permissionMessage(coordinator.authState))
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
            Button(LocationAccessPolicy.buttonTitle(coordinator.authState)) { coordinator.allowLocationTapped() }
                .buttonStyle(.borderedProminent)
        }
        .ghostCard(tint: Theme.warning.opacity(0.5))
    }

    private func issueCard(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ghostCard(tint: Theme.warning.opacity(0.5))
    }

    private func idleCard(_ route: SavedRoute) -> some View {
        let engine = PredictionEngine(drives: route.records)
        let prediction = engine.predictDuration(departingAt: now)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Ready")
            if let prediction {
                Text("If you leave now it usually takes \(TimeUtils.durationString(prediction.duration)).")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let best = route.stats?.best {
                    Text("Your ghost (best run): \(TimeUtils.durationString(best))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ghost)
                }
            } else {
                Text("No drives on this route yet. Start one and Ghost Lane will learn your commute.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            Button {
                coordinator.requestPermissions()
                coordinator.startDrive(route: route, auto: false)
            } label: {
                Label("Start drive", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            if route.autoDetect {
                Text("Auto-detect is on: timing starts when you leave \(route.startLabel.isEmpty ? "the start area" : route.startLabel), as long as Ghost Lane is open.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .ghostCard()
    }

    private func activeCard(_ state: ActiveDriveState) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(state.autoStarted ? "Driving (auto-started)" : "Driving")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(TimeUtils.stopwatchString(context.date.timeIntervalSince(state.startedAt)))
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
            }
            HStack {
                Label(String(format: "%.1f mi", state.distanceMeters / 1609.344), systemImage: "mappin.and.ellipse")
                Spacer()
                if let delta = coordinator.ghostDelta {
                    Label(
                        "\(TimeUtils.signedDeltaString(delta)) vs ghost",
                        systemImage: "timer")
                        .foregroundStyle(delta <= 0 ? Theme.good : Theme.warning)
                } else if let total = coordinator.ghostTotalDuration {
                    Label("Ghost: \(TimeUtils.durationString(total))", systemImage: "timer")
                        .foregroundStyle(Theme.ghost)
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.textSecondary)

            HStack {
                Button(role: .destructive) {
                    coordinator.cancelDrive()
                } label: {
                    Text("Discard").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                Button {
                    coordinator.finishDrive()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .ghostCard(tint: Theme.accent.opacity(0.5))
    }

    private func resultCard(_ result: DriveResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(result.wasBest ? "New personal best" : "Drive saved")
                Spacer()
                Button {
                    coordinator.dismissResult()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                }
            }
            Text(TimeUtils.durationString(result.duration))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(result.wasBest ? Theme.good : Theme.textPrimary)
            if let best = result.previousBest {
                Text("Previous best \(TimeUtils.durationString(best))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let avg = result.average {
                Text("Average before this run \(TimeUtils.durationString(avg))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .ghostCard(tint: (result.wasBest ? Theme.good : Theme.ghost).opacity(0.5))
    }

    private func warningCard(_ warning: PatternWarning) -> some View {
        let analyzer = SightingAnalyzer()
        return VStack(alignment: .leading, spacing: 6) {
            Label("Heads up: ~\(Int(warning.distanceMeters / 100) * 100) m ahead", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Theme.warning)
            Text(analyzer.summary(for: warning.pattern))
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
            Text("Based only on your own reports.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .ghostCard(tint: Theme.warning.opacity(0.6))
    }

    private var reportButton: some View {
        Button {
            // Logged reports (immediate, or after a fresh GPS fix arrives) show the toast via onChange below.
            if coordinator.reportPolice() == .refused {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 34))
                Text("Report police")
                    .font(.title3.weight(.bold))
                Text("Logs your location and the time")
                    .font(.caption)
                    .opacity(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(
                LinearGradient(colors: [Theme.warning, Theme.warning.opacity(0.65)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.isAuthorized)
        .opacity(coordinator.isAuthorized ? 1 : 0.4)
        .onChange(of: coordinator.lastReportAt) { _, newValue in
            guard newValue != nil else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation { showReportToast = true }
            Task {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation { showReportToast = false }
            }
        }
    }
}
