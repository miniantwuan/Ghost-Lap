import SwiftUI

/// The live screen of a track session (docs/track-mode.md), built for a phone mounted in a kart or car: current lap
/// time, the live delta to the best lap (measured at the same distance into the lap, like the ghost), last lap, best
/// lap and lap count in big type, the current lap's sector splits, and the normal Stop button. No map, no markers.
/// One non-scrolling column that fits a 6.1" screen above the tab bar; numbers shrink to fit rather than clip.
struct TrackLiveView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @AppStorage(TrackPreferences.speakLapsKey) private var speakLaps = TrackPreferences.speakLapsDefault
    @State private var confirmDiscard = false

    let state: ActiveDriveState
    let trackName: String

    private var status: TrackLiveStatus? { coordinator.trackStatus }

    var body: some View {
        VStack(spacing: 12) {
            header
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                currentLap(now: context.date)
            }
            deltaBlock
            HStack(spacing: 10) {
                tile(title: "Last", value: LapFormat.time(status?.lastLap), color: Theme.textPrimary,
                     spoken: status?.lastLap.map { "Last lap, \(LapFormat.spokenTime($0))" } ?? "Last lap, none yet")
                tile(title: "Best", value: LapFormat.time(status?.bestLap), color: Theme.good,
                     spoken: status?.bestLap.map { "Best lap, \(LapFormat.spokenTime($0))" } ?? "Best lap, none yet")
                tile(title: "Laps", value: "\(status?.completedLaps ?? 0)", color: Theme.textPrimary,
                     spoken: "\(status?.completedLaps ?? 0) laps")
            }
            if let status, status.sectorCount > 1 {
                sectorRow(status)
            }
            Spacer(minLength: 8)
            Button {
                coordinator.requestStop()
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.title2.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .foregroundStyle(Theme.onAccent)
            .accessibilityHint("Ends the session and saves its laps")
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .confirmationDialog("Discard this session?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard session", role: .destructive) { coordinator.cancelDrive(byUser: true) }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("No laps will be saved.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label(trackName, systemImage: ActivityMode.track.systemImage)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Button {
                speakLaps.toggle()
            } label: {
                Image(systemName: speakLaps ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(speakLaps ? Theme.accent : Theme.textSecondary)
            .accessibilityLabel(speakLaps ? "Lap times spoken" : "Lap times not spoken")
            .accessibilityHint("Turns the spoken lap time and gap to your best lap on or off")
            Menu {
                Button("Discard session", role: .destructive) { confirmDiscard = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(Theme.textSecondary)
            .accessibilityLabel("More")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder
    private func currentLap(now: Date) -> some View {
        if let lapStart = status?.lapStart {
            let elapsed = max(0, now.timeIntervalSince(state.startedAt) - lapStart)
            VStack(spacing: 0) {
                Text("LAP \((status?.completedLaps ?? 0) + 1)")
                    .font(.caption.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(Theme.textSecondary)
                Text(LapFormat.time(elapsed))
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lap \((status?.completedLaps ?? 0) + 1), \(LapFormat.spokenTime(elapsed))")
        } else {
            VStack(spacing: 4) {
                Text("Out lap")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Theme.textPrimary)
                Text("Lap 1 starts when you cross the start/finish line.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    /// Green ahead of the best lap, amber behind (never police red).
    private var deltaBlock: some View {
        let delta = status?.delta
        let color: Color = {
            guard let delta else { return Theme.textSecondary }
            switch LapFormat.state(delta) {
            case .ahead: return Theme.good
            case .behind: return Theme.behind
            case .even: return Theme.textPrimary
            }
        }()
        return VStack(spacing: 0) {
            Text(delta.map { LapFormat.delta($0) } ?? "—")
                .font(.system(size: 60, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(color)
            Text(deltaCaption(delta))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(delta.map { "Gap to best lap, " + LapFormat.spokenDelta($0) } ?? deltaCaption(nil))
    }

    private func deltaCaption(_ delta: Double?) -> String {
        if delta != nil { return "vs best lap, same distance into the lap" }
        if status?.bestLap == nil { return "First timed lap sets your best" }
        return status?.lapStart == nil ? "Gap to best lap starts with lap 1" : "Past your best lap's distance"
    }

    private func tile(title: String, value: String, color: Color, spoken: String) -> some View {
        VStack(spacing: 2) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func sectorRow(_ status: TrackLiveStatus) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<status.sectorCount, id: \.self) { i in
                VStack(spacing: 1) {
                    Text("S\(i + 1)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(i < status.splits.count ? LapFormat.time(status.splits[i]) : "—")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(i < status.splits.count
                                    ? "Sector \(i + 1), \(LapFormat.spokenTime(status.splits[i]))"
                                    : "Sector \(i + 1), not yet")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
