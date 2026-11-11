import SwiftUI
import SwiftData
import CoreLocation
import UIKit

/// Home tab: start/stop a drive, see the live ghost delta, and report police with one tap.
struct DriveView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var confirmDiscard = false
    @State private var showingNewRoute = false
    @State private var now = Date()
    /// Refreshed by a timer so the Discard menu is not rebuilt inside a TimelineView (it could close while open).
    @State private var moving = false
    private let movingClock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = GhostDeltaStyle.heroPointSize
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var route: SavedRoute? { routes.selected(selectedRouteID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // While a drive is being timed the idle clutter is hidden so Stop is visible without scrolling.
                    if coordinator.active == nil {
                        header
                        Text(LocationAccessPolicy.openAppNote)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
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
                            message: "Add your commute. Every drive gets timed, and your fastest becomes the ghost to beat.",
                            actionTitle: "Add your commute") {
                                showingNewRoute = true
                            }
                            .ghostCard()
                    } else {
                        if coordinator.active == nil {
                            RoutePickerBar(routes: routes, selectedID: $selectedRouteID)
                        }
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
                    if let msg = coordinator.statusMessage {
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(16)
            }
            .ghostScreen()
            .navigationTitle("Ghost Lap")
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
            .navigationBarTitleDisplayMode(coordinator.active == nil ? .large : .inline)
            .onReceive(clock) { now = $0 }
            // The moving flag is only for a drive in progress: no timer work otherwise (R4-L6), and it is reset when the drive
            // ends. It starts from the real state when the tab appears, not from false (R4-M2).
            .onAppear { refreshMoving() }
            .onReceive(movingClock) { _ in refreshMoving() }
            .onChange(of: coordinator.active == nil) { _, ended in
                if ended { refreshMoving() }
            }
            // The car started moving: close an open Discard or "Save anyway?" dialog right away. (The coordinator also
            // refuses the discard itself, in case a tap lands before this runs.)
            .onChange(of: moving) { _, isMoving in
                if isMoving {
                    confirmDiscard = false
                    coordinator.dismissStopOffer()
                }
            }
            // The report button never moves: it is pinned above the tab bar, with its snackbar right above it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let notice = coordinator.reportNotice {
                        reportSnackbar(notice)
                    }
                    reportButton
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Theme.background)
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            GhostShape()
                .fill(Theme.accent)
                .frame(width: 24, height: 28)
            Text("Beat your best.")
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
                    Text("Your ghost: \(TimeUtils.durationString(best))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ghost)
                }
            } else {
                Text("No drives yet. Start one to set your first ghost.")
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
            .controlSize(.large)
            .foregroundStyle(Theme.onAccent)
            if route.autoDetect {
                Text("Auto-detect is on: timing starts when you leave \(route.startLabel.isEmpty ? "the start area" : route.startLabel), as long as Ghost Lap is open.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .ghostCard()
    }

    private func activeCard(_ state: ActiveDriveState) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle("Driving")
                if state.autoStarted {
                    Text("Auto")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.2), in: Capsule())
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Started automatically")
                }
                Spacer()
                discardMenu
            }
            .confirmationDialog("Discard this drive?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard drive", role: .destructive) { coordinator.cancelDrive(byUser: true) }
                Button("Keep driving", role: .cancel) {}
            } message: {
                Text("Nothing will be saved.")
            }
            if let delta = coordinator.ghostDelta {
                // The ghost delta is the hero: biggest type, sign and caption, not color alone.
                VStack(alignment: .leading, spacing: 2) {
                    Text(TimeUtils.signedDeltaString(delta))
                        .font(.system(size: heroSize, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(deltaColor(delta))
                    Text(GhostDeltaStyle.caption(delta))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(deltaColor(delta))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(GhostDeltaStyle.spoken(delta))
                stopwatch(state, size: .title)
            } else {
                // No ghost yet (first run on this route): the stopwatch stays the big number.
                stopwatch(state, size: nil)
                if let total = coordinator.ghostTotalDuration {
                    Label("Ghost: \(TimeUtils.durationString(total))", systemImage: "timer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ghost)
                }
            }
            Label(String(format: "%.1f mi", state.distanceMeters / 1609.344), systemImage: "mappin.and.ellipse")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)

            Button {
                coordinator.requestStop()
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.title2.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .confirmationDialog(
                coordinator.stopOffer?.reason.offerTitle ?? "",
                isPresented: Binding(get: { coordinator.stopOffer != nil },
                                     set: { if !$0 { coordinator.dismissStopOffer() } }),
                titleVisibility: .visible,
                presenting: coordinator.stopOffer
            ) { offer in
                Button("Save anyway (not a ghost)") { coordinator.saveStopOfferAnyway(offer) }
                Button("Discard drive", role: .destructive) { coordinator.cancelDrive(byUser: true) }
                Button("Keep driving", role: .cancel) {}
            } message: { _ in
                Text("A run saved anyway is kept in History but never counts toward your ghost, average or predictions.")
            }
        }
        .ghostCard(tint: Theme.accent.opacity(0.5))
    }

    /// Updates `moving` from the latest fix, only while a drive is in progress.
    private func refreshMoving() {
        let value = coordinator.active != nil && coordinator.isMovingNow
        if value != moving { moving = value }
    }

    /// Discard lives in a small menu away from Stop, needs a confirmation, and is disabled while the car is moving.
    /// `moving` is refreshed every 2 s by a timer outside the menu (a `Menu` rebuilt by a TimelineView could close while open).
    private var discardMenu: some View {
        Menu {
            Button("Discard drive...", role: .destructive) { confirmDiscard = true }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("More")
        .disabled(moving)
    }

    private func deltaColor(_ delta: TimeInterval) -> Color {
        switch GhostDeltaStyle.state(delta) {
        case .ahead: return Theme.good
        case .even: return Theme.textPrimary
        case .behind: return Theme.warning
        }
    }

    @ViewBuilder
    private func stopwatch(_ state: ActiveDriveState, size: Font?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = TimeUtils.stopwatchString(context.date.timeIntervalSince(state.startedAt))
            if let size {
                Text(text)
                    .font(size.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            } else {
                Text(text)
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private func resultCard(_ result: DriveResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(result.wasBest ? "New ghost" : "Drive saved")
                Spacer()
                Button {
                    coordinator.dismissResult()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            Text(TimeUtils.durationString(result.duration))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(result.wasBest ? Theme.good : Theme.textPrimary)
            if let note = result.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
            if let best = result.previousBest {
                Text("Previous ghost \(TimeUtils.durationString(best))")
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
            Label(WarningCue.headline(distanceMeters: warning.distanceMeters), systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Theme.warning)
            // Two short lines while driving. The "based only on your own reports" note lives on the Police tab.
            Text(analyzer.shortSummary(for: warning.pattern))
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
        }
        .ghostCard(tint: Theme.warning.opacity(0.6))
    }

    private var reportButton: some View {
        Button {
            // The result (logged, or why not) shows in the snackbar; haptics come from onChange below.
            coordinator.reportPolice()
        } label: {
            // Compact on purpose (about 68 pt tall): this is pinned on every Drive screen, so Stop stays above the fold.
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 30))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Report police")
                        .font(.title3.weight(.bold))
                    Text("Saves spot + time")
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 68)
            // Larger accessibility text sizes would make the pinned area eat the screen: cap it here.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .background(
                Theme.reportFill,
                in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.isAuthorized)
        .opacity(coordinator.isAuthorized ? 1 : 0.4)
        .onChange(of: coordinator.reportNotice) { _, notice in
            guard let notice else { return }
            switch notice.kind {
            case .working:
                break
            case .logged:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                AccessibilityNotification.Announcement(ReportNotice.loggedAnnouncement).post()
            case .refused:
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                AccessibilityNotification.Announcement(notice.message).post()
            case .info:
                break   // "Already logged": quiet, no haptic and no announcement
            }
        }
    }

    /// Bottom snackbar above the report button: a big Undo after a report, or why nothing was logged.
    private func reportSnackbar(_ notice: ReportNotice) -> some View {
        HStack(spacing: 12) {
            Text(notice.message)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notice.canUndo {
                Button {
                    coordinator.undoLastReport()
                } label: {
                    Text("Undo")
                        .font(.title3.weight(.bold))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 60)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.warning.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .contain)
        // Cancellable timer: a new notice restarts it, so a second report cannot hide its own snackbar early.
        .task(id: notice.id) {
            guard let seconds = notice.visibleSeconds else { return }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { return }
            coordinator.clearReportNotice(id: notice.id)
        }
    }
}
