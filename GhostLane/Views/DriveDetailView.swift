import SwiftUI
import SwiftData
import Foundation

/// After-drive summary and History detail: speed heatmap, time, distance, speeds, vs ghost.
/// Fits on one 6.1" screen when it can: the map flexes and the times live in the nav title. When the content is
/// taller than the space above the tab band (stretch chips plus Segments), the whole screen scrolls inside the
/// band's safe area, so the last row (Segments) is always reachable and never sits under the bar.
struct DriveDetailView: View {
    let drive: Drive
    @State private var points: [BreadcrumbPoint] = []
    @State private var heatmap: DriveHeatmap = .empty
    @State private var trackStats: DriveTrackStats?
    /// Walks and runs: start-to-finish time minus auto-pauses (`AutoPause`). Nil for a drive.
    @State private var movingSeconds: Double?
    @State private var comparison = GhostComparison.empty
    @State private var selectedStretch = 0
    /// The focused stretch, or on a track session the focused lap (index into `laps`).
    @State private var focusedStretch: Int? = nil
    /// Track mode: this session's counted laps, and each lap's distance range along the track (for the heat map).
    @State private var laps: [Lap] = []
    @State private var lapRanges: [ClosedRange<Double>] = []
    @State private var cameraRequest = HeatmapCameraRequest.none
    @State private var mapPins: [HeatmapMapPin] = []
    @State private var highlightVertices: [HeatmapVertex] = []
    @State private var confirmCount = false
    @State private var confirmDontCount = false
    @State private var showingSegments = false
    @State private var draft: SegmentDraft = .idle
    @State private var lastTapAt: Date?
    @State private var draftName: String = ""
    @State private var showingNameAlert = false
    @State private var placementMessage: String?
    @State private var cameraCenter: GeoPoint?
    @Query(sort: \SavedSegment.createdAt) private var allSegments: [SavedSegment]
    @Query(sort: \PoliceSighting.timestamp, order: .reverse) private var sightings: [PoliceSighting]
    @Environment(\.modelContext) private var modelContext

    /// This run's mode: every comparison on this screen is against runs of the same mode only.
    private var mode: ActivityMode { drive.activity }

    /// Track sessions always show the lap table; a Walk/Run shows it when this run has counted laps.
    /// Stretch comparison is hidden in that case so the summary still fits a 6.1" screen.
    private var showsLaps: Bool { mode.isTrack || !drive.laps.isEmpty }

    private var isBest: Bool {
        drive.route?.stats(for: mode)?.bestID == drive.id
    }

    private var otherBest: TimeInterval? {
        drive.route?.drives.filter {
            $0.countsTowardGhost(in: mode) && $0.id != drive.id
        }.map(\.duration).min()
    }

    /// Split-to-rejoin time versus the other branch's best. Nil when this run is not an alternate,
    /// or when the other branch cannot be timed. Kept off the screen when nil (no blank band).
    private var splitComparisonValue: AlternateRoutes.SplitComparison? {
        guard drive.alternateGroupId != nil,
              let splitM = drive.splitMeters,
              let rejoinM = drive.rejoinMeters,
              let usual = drive.route?.ghostDrive(for: mode)?.breadcrumbs,
              let split = AlternateRoutes.point(along: usual, at: splitM),
              let rejoin = AlternateRoutes.point(along: usual, at: rejoinM) else { return nil }
        let others = (drive.route?.drives ?? []).filter {
            $0.countsTowardGhost(in: mode) && $0.id != drive.id
        }.map(\.breadcrumbs)
        return AlternateRoutes.comparison(thisPoints: points.isEmpty ? drive.breadcrumbs : points,
                                          split: split,
                                          rejoin: rejoin,
                                          otherDrives: others)
    }

    private var standing: GhostStanding {
        DriveTrack.standing(duration: drive.duration,
                            ghostEligible: drive.ghostEligible,
                            thisIsBest: isBest,
                            otherBest: otherBest)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical) {
                content
                    // At least the visible height, so the map still flexes to fill a tall screen; taller
                    // content scrolls. The ScrollView sits inside the tab band's safe area, so its end is
                    // the top of the band.
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .contentMargins(.bottom, CGFloat(DriveDetailLayout.scrollBottomMargin), for: .scrollContent)
        }
        .ghostChrome(title: TimeUtils.driveSummaryTitle(departure: drive.departure, arrival: drive.arrival))
        .adBanner(AdPlacementPolicy.summaryScreen(for: mode))
        .task { loadTrack(resetCamera: true) }
        .onChange(of: sightings.map(\.id)) { _, _ in
            refreshMapPins()
        }
        .sheet(isPresented: $showingSegments) {
            DriveSegmentsSheet(drive: drive, points: points)
        }
        .modifier(DriveEditing(drive: drive) { loadTrack(resetCamera: false) })
        .alert("Name this segment", isPresented: $showingNameAlert) {
            TextField("Name", text: $draftName)
            Button("Save") { saveDraft() }
            Button("Cancel", role: .cancel) { cancelDraft() }
        }
    }

    private var content: some View {
        VStack(spacing: 8) {
            summaryMap

            if heatmap.hasPath {
                speedLegend
            }

            if points.isEmpty {
                Text(SessionNoun.noRouteMap(mode))
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }

            statsScopeLabel

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.sm) {
                StatTile(title: "Time", value: displayedTimeString,
                         color: timeTileColor, compact: true)
                    .accessibilityLabel(statAccessibility("Time", displayedTimeString))
                StatTile(title: "Distance", value: RouteDistance.milesString(displayedDistance),
                         compact: true)
                    .accessibilityLabel(statAccessibility("Distance", RouteDistance.milesString(displayedDistance)))
                StatTile(title: SpeedDisplay.averageTitle(mode),
                         value: SpeedDisplay.string(metersPerSecond: displayedAverage, mode: mode),
                         compact: true)
                    .accessibilityLabel(statAccessibility(SpeedDisplay.averageTitle(mode), speedSpoken(displayedAverage)))
                StatTile(title: SpeedDisplay.topTitle(mode),
                         value: SpeedDisplay.string(metersPerSecond: displayedTop, mode: mode),
                         compact: true)
                    .accessibilityLabel(statAccessibility(SpeedDisplay.topTitle(mode), speedSpoken(displayedTop)))
            }
            .animation(.easeInOut(duration: 0.25), value: focusedStretch)

            if showsLaps {
                trackLapSection
            } else {
                standingCard

                splitComparisonRow

                stretchComparison

                segmentsRow
            }

            if let reason = drive.notCountedReason {
                Text(reason.label + ". " + reason.detail)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            overrideButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var speedLegend: some View {
        let legend = displayedLegend
        let colors = SpeedHeatmap.legendSwatchColors(count: 24).map { speedColor($0) }
        return VStack(spacing: 4) {
            LinearGradient(colors: colors,
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 6)
                .clipShape(Capsule())
            HStack {
                Text(legend.lowLabel)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                if legend.showsMid {
                    Text(legend.midLabel)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer()
                Text(legend.highLabel)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .animation(.easeInOut(duration: 0.25), value: focusedStretch)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(legendAccessibility(legend))
    }

    private var mapAccessibilityLabel: String {
        if !heatmap.hasPath {
            return "Route map"
        }
        var label = "Route map, path colored by speed from \(displayedLegend.lowLabel) to \(displayedLegend.highLabel)"
        if let focused = focusedStretch {
            label += ". Showing \(focusName(focused).lowercased())"
        } else if let worst = comparison.worstLosingStretch {
            label += ". Stretch \(worst.index + 1) lost the most time versus your ghost"
        }
        return label
    }

    @ViewBuilder
    private var splitComparisonRow: some View {
        if let comparison = splitComparisonValue {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("From the split")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(comparison.copy)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Self.splitComparisonColor(comparison.delta))
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(comparison.spoken)
        }
    }

    /// Ahead is green, behind is amber, even is secondary. Never police red.
    private static func splitComparisonColor(_ delta: TimeInterval) -> Color {
        switch GhostDeltaStyle.state(delta) {
        case .ahead: return Theme.good
        case .behind: return Theme.behind
        case .even: return Theme.textSecondary
        }
    }

    @ViewBuilder
    private var stretchComparison: some View {
        if comparison.isReady {
            VStack(alignment: .leading, spacing: 6) {
                stretchChips
                if let stretch = comparison.stretches.first(where: { $0.index == selectedStretch })
                    ?? comparison.stretches.first {
                    Text(stretchReadout(stretch))
                        .font(.footnote)
                        .foregroundStyle(stretchColor(stretch.delta))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 20, alignment: .leading)
                        .accessibilityLabel(stretchAccessibility(stretch))
                }
            }
        } else if let message = comparisonEmptyMessage {
            Text(message)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stretchChips: some View {
        HStack(spacing: 4) {
            ForEach(comparison.stretches) { stretch in
                Button {
                    toggleStretch(stretch.index)
                } label: {
                    VStack(spacing: 1) {
                        Text("\(stretch.index + 1)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Text(TimeUtils.signedDeltaString(stretch.displayDelta))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(stretchColor(stretch.delta))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .background(
                        Theme.card,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                            .stroke(focusedStretch == stretch.index ? Theme.accent : Theme.cardStroke,
                                    lineWidth: focusedStretch == stretch.index ? 2 : 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(stretchAccessibility(stretch))
                .accessibilityHint(focusedStretch == stretch.index
                                   ? SessionNoun.showsWholeAgain(mode)
                                   : "Highlights this stretch on the map, zooms to it, and shows its time, distance, speeds and ghost delta")
                .accessibilityAddTraits(focusedStretch == stretch.index ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func stretchReadout(_ stretch: StretchComparison) -> String {
        "Stretch \(stretch.index + 1) · \(TimeUtils.signedDeltaString(stretch.displayDelta)) \(GhostDeltaStyle.caption(stretch.delta))"
    }

    private func stretchAccessibility(_ stretch: StretchComparison) -> String {
        "Stretch \(stretch.index + 1) of \(comparison.stretches.count), \(GhostDeltaStyle.spoken(stretch.delta))"
    }

    private func stretchColor(_ delta: TimeInterval) -> Color {
        switch GhostDeltaStyle.state(delta) {
        case .ahead: return Theme.good
        case .even: return Theme.textPrimary
        case .behind: return Theme.behind
        }
    }

    private var comparisonEmptyMessage: String? {
        switch comparison.unavailable {
        case .none:
            return nil
        case .missingTrack:
            return points.isEmpty ? nil : "Not enough route to compare stretches."
        case .tooShort:
            return "Not enough route to compare stretches."
        case .noGhostTrack:
            // Standing already says “This is your ghost.” on a first countable run.
            if isBest, otherBest == nil { return nil }
            return "No ghost to compare yet."
        }
    }

    private func slowestLabel(_ stretch: SlowestStretch) -> String {
        mode.showsPace ? PaceFormat.string(mph: stretch.speedMph) : "\(Int(stretch.speedMph.rounded())) mph"
    }

    private var standingColor: Color {
        switch standing {
        case .firstGhost, .newGhost: return Theme.good
        case .versusGhost(let delta):
            switch GhostDeltaStyle.state(delta) {
            case .ahead: return Theme.good
            case .even: return Theme.textPrimary
            case .behind: return Theme.behind
            }
        case .notCounted: return Theme.behind
        case .none: return Theme.textPrimary
        }
    }

    /// Reserved-height scope line so switching stretch / whole drive does not jump the layout.
    /// "Whole drive" / "Stretch N" on the left; "GPS ±N m" on the right of the same row, only when the
    /// drive's median GPS accuracy was worse than 10 m (`GPSQuality`), so no new band is added.
    private var statsScopeLabel: some View {
        HStack(spacing: 8) {
            Text(focusedStretch.map { focusName($0) } ?? scopeTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityLabel(focusedStretch.map { "Showing \(focusName($0))" } ?? scopeSpoken)
            Spacer(minLength: 8)
            if let gps = gpsQualityLabel {
                Text(gps)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(GPSQuality.spokenLabel(points) ?? gps)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
    }

    private var gpsQualityLabel: String? { GPSQuality.summaryLabel(points) }

    private var focusedStats: StretchStats? {
        if showsLaps {
            guard let index = focusedStretch, lapRanges.indices.contains(index) else { return nil }
            let range = lapRanges[index]
            let verts = heatmap.vertices(from: range.lowerBound, to: range.upperBound)
            return StretchSummary.stats(points: points,
                                        startMeters: range.lowerBound,
                                        endMeters: range.upperBound,
                                        ghostSeconds: nil,
                                        mphValues: verts.map(\.mph))
        }
        guard let index = focusedStretch,
              let stretch = comparison.stretches.first(where: { $0.index == index }) else { return nil }
        let verts = heatmap.vertices(from: stretch.startMeters, to: stretch.endMeters)
        return StretchSummary.stats(points: points,
                                    startMeters: stretch.startMeters,
                                    endMeters: stretch.endMeters,
                                    ghostSeconds: stretch.ghostSeconds,
                                    mphValues: verts.map(\.mph))
    }

    private var displayedDuration: TimeInterval { focusedLap?.duration ?? focusedStats?.duration ?? drive.duration }

    /// A lap shows tenths ("1:02.4"); anything else the usual "12m 5s".
    private var displayedTimeString: String {
        if let lap = focusedLap { return LapFormat.time(lap.duration) }
        return TimeUtils.durationString(displayedDuration)
    }

    private var timeTileColor: Color {
        if let lap = focusedLap { return lap.number == sessionBestLap?.number ? Theme.good : Theme.textPrimary }
        return (focusedStretch == nil && isBest) ? Theme.good : Theme.textPrimary
    }
    private var displayedDistance: Double { focusedStats?.distanceMeters ?? drive.distanceMeters }
    /// Whole-run average: over moving time on foot (auto-pauses excluded), start-to-finish for a drive (as before).
    private var displayedAverage: Double? {
        if let focusedStats { return focusedStats.averageSpeedMps }
        if let movingSeconds {
            return AutoPause.averageSpeed(distanceMeters: drive.distanceMeters, movingSeconds: movingSeconds)
        }
        return trackStats?.averageSpeedMps
    }
    private var displayedTop: Double? { focusedStats?.topSpeedMps ?? trackStats?.topSpeedMps }
    /// mph for a drive, pace on foot (same color ramp, fast end unchanged).
    private var displayedLegend: HeatmapLegend { SpeedDisplay.legend(focusedStats?.legend ?? heatmap.legend, mode: mode) }

    /// "Whole drive", or "Whole walk · moving 41:20" when auto-pause removed time.
    private var scopeTitle: String {
        let whole = "Whole \(mode.noun(count: 1))"
        guard let movingSeconds, movingSeconds < drive.duration - 1 else { return whole }
        return whole + " · moving " + TimeUtils.stopwatchString(movingSeconds)
    }

    private var scopeSpoken: String {
        let whole = "Showing the whole \(mode.noun(count: 1))"
        guard let movingSeconds, movingSeconds < drive.duration - 1 else { return whole }
        return whole + ", moving time " + TimeUtils.durationString(movingSeconds)
    }

    private func speedSpoken(_ mps: Double?) -> String {
        mode.showsPace ? PaceFormat.spoken(metersPerSecond: mps) : DriveTrack.speedString(metersPerSecond: mps)
    }

    /// Highlight vertices recolored to the stretch's own scale, matching `displayedLegend`.
    private var displayedHighlight: [HeatmapVertex] {
        guard let stats = focusedStats else { return highlightVertices }
        return StretchSummary.recolored(highlightVertices, scale: stats.scale)
    }

    private var standingCardTitle: String {
        focusedStats == nil ? DriveTrack.standingTitle(standing) : "Vs ghost"
    }

    private var standingCardDetail: String {
        if let stats = focusedStats {
            if let delta = stats.ghostDelta {
                return "\(TimeUtils.signedDeltaString(delta)) \(GhostDeltaStyle.caption(delta))"
            }
            return "No ghost to compare."
        }
        return DriveTrack.standingDetail(standing)
    }

    private var standingCardColor: Color {
        if let delta = focusedStats?.ghostDelta {
            return stretchColor(delta)
        }
        if focusedStats != nil { return Theme.textSecondary }
        return standingColor
    }

    private var standingCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(standingCardTitle.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
            Text(standingCardDetail)
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(standingCardColor)
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ghostCard(tint: focusedStats != nil
                        ? standingCardColor.opacity(0.45)
                        : (isBest ? Theme.good : Theme.ghost).opacity(0.45), padding: 10)
        .animation(.easeInOut(duration: 0.25), value: focusedStretch)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statAccessibility(standingCardTitle, standingCardDetail))
    }

    private func statAccessibility(_ title: String, _ value: String) -> String {
        if let index = focusedStretch {
            return "\(title), \(value), \(focusName(index))"
        }
        return "\(title), \(value)"
    }

    private func legendAccessibility(_ legend: HeatmapLegend) -> String {
        var label = "Speed colors, \(legend.lowLabel) to \(legend.highLabel)"
        if let index = focusedStretch {
            label += ", \(focusName(index))"
        }
        return label
    }

    @ViewBuilder
    private var overrideButton: some View {
        if drive.ghostEligible {
            dontCountButton
        } else {
            notCountedRow
        }
    }

    private var dontCountButton: some View {
        Button {
            confirmDontCount = true
        } label: {
            Label("Don't count this run", systemImage: "eye.slash")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.cardStroke, lineWidth: 1))
        .accessibilityLabel("Don't count this run")
        .accessibilityHint("Stops this run from counting toward your ghost")
        .confirmationDialog("Don't count this run?", isPresented: $confirmDontCount, titleVisibility: .visible) {
            Button("Don't count this run", role: .destructive) { applyOverride(count: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This run will not count toward your ghost, average or predictions.")
        }
    }

    private var notCountedRow: some View {
        HStack(spacing: 8) {
            Label("Not counted", systemImage: "eye.slash")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            Button {
                confirmCount = true
            } label: {
                Text("Count this run")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.good)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.good.opacity(0.55), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Count this run")
            .accessibilityHint("Counts this run toward your ghost. If it's your best, it becomes the ghost.")
            .confirmationDialog("Count this run?", isPresented: $confirmCount, titleVisibility: .visible) {
                Button("Count this run") { applyOverride(count: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This run will count toward your ghost, average and predictions. If it's your best, it becomes the ghost.")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .contain)
    }


    private var summaryMap: some View {
        HeatmapRouteMap(
            runs: heatmap.runs,
            pins: mapPins,
            highlight: displayedHighlight,
            dimBase: focusedStretch != nil,
            cameraRequest: cameraRequest,
            tapsEnabled: draft.isPlacing,
            showWholeDrive: focusedStretch != nil,
            activity: mode,
            onTap: { applyTap(at: $0) },
            onCameraChange: { cameraCenter = $0 },
            onWholeDrive: { showWholeDrive() }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: CGFloat(AdPlacementPolicy.summaryMapMinHeight(bannerHeight: 0)))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .accessibilityLabel(mapAccessibilityLabel)
        .accessibilityHint(draft.isPlacing ? SegmentCopy.placementHint : "")
        .accessibilityAction(named: "Drop a pin on the path") {
            if draft.isPlacing { dropPinAtCameraCenter() }
        }
    }

    private func dropPinAtCameraCenter() {
        guard draft.isPlacing else { return }
        let mid: GeoPoint? = points.isEmpty ? nil : points[points.count / 2].geo
        let raw: GeoPoint? = cameraCenter ?? mid
        if let raw {
            applyTap(at: raw)
        }
    }

    private var segmentsRow: some View {
        Group {
            if draft.isPlacing {
                placementBar
            } else {
                idleSegmentsBar
            }
        }
    }

    private var placementBar: some View {
        HStack(spacing: 8) {
            Text(placementMessage ?? SegmentCopy.placementHint)
                .font(.footnote)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Cancel") { cancelDraft() }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(placementMessage ?? SegmentCopy.placementHint)
        .accessibilityAction(named: "Cancel") { cancelDraft() }
    }

    /// "Segments" header (opens the list) with two small controls right next to it: add a segment (the existing
    /// two-tap placement on the map) and edit the saved segments (the Segments sheet: open, rank, swipe to delete).
    private var idleSegmentsBar: some View {
        HStack(spacing: 4) {
            Button { showingSegments = true } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Segments")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(segmentsRowSubtitle)
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Segments, \(segmentsRowSubtitle)")
            .accessibilityIdentifier(AccessibilityID.driveDetailSegments)
            .accessibilityHint("Opens every saved segment and checkpoint splits.")

            Button(action: startPlacement) {
                ToolbarCircleIcon(systemName: "plus")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Make a segment")
            .accessibilityHint(SegmentCopy.placementHint)

            Button { showingSegments = true } label: {
                ToolbarCircleIcon(systemName: "pencil")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit segments")
            .accessibilityHint("Opens the saved segments so you can open, rank or delete them.")
        }
    }

    private var segmentsRowSubtitle: String {
        if let placementMessage { return placementMessage }
        let n: Int = allSegments.count
        let c: Int = (drive.route?.checkpoints ?? []).count
        if n == 0 && c == 0 { return "Time any stretch of road" }
        var parts: [String] = []
        if n > 0 { parts.append(n == 1 ? "1 segment" : "\(n) segments") }
        if c > 0 { parts.append(c == 1 ? "1 checkpoint" : "\(c) checkpoints") }
        return parts.joined(separator: " · ")
    }

    private func startPlacement() {
        if focusedStretch != nil {
            applyFocus(nil, bumpCamera: true)
        }
        draft = SegmentPlacement.begin(draft)
        lastTapAt = nil
        placementMessage = nil
        refreshMapPins()
    }

    private func cancelDraft() {
        draft = .idle
        draftName = ""
        showingNameAlert = false
        lastTapAt = nil
        placementMessage = nil
        refreshMapPins()
    }

    private func applyTap(at raw: GeoPoint) {
        let names: [String] = allSegments.map { $0.name }
        let result = SegmentPlacement.handleTap(at: raw, on: points, draft: draft,
                                                lastTapAt: lastTapAt, now: Date(),
                                                existingNames: names)
        draft = result.draft
        lastTapAt = result.lastTapAt
        switch result.outcome {
        case .ignoredDebounced, .ignoredBusy:
            break
        case .ignoredOffTrack:
            placementMessage = SegmentCopy.offTrack(for: mode)
        case .ignoredTooClose:
            placementMessage = SegmentCopy.tooClose
        case .startSet:
            placementMessage = nil
        case .endSet:
            placementMessage = nil
            if case .naming(_, _, let name, _) = result.draft {
                draftName = name
                showingNameAlert = true
            }
        }
        refreshMapPins()
    }

    private func saveDraft() {
        guard case .naming(let start, let end, let defaultName, _) = draft else { return }
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? defaultName : trimmed
        let segment = SavedSegment(name: name, start: start.point, end: end.point,
                                   sourceRouteID: drive.route?.id)
        modelContext.insert(segment)
        try? modelContext.save()
        draft = .idle
        draftName = ""
        showingNameAlert = false
        lastTapAt = nil
        placementMessage = nil
        refreshMapPins()
    }

    private func applyOverride(count: Bool) {
        drive.countOverride = count
        drive.ghostEligible = count
        try? modelContext.save()
        loadTrack(resetCamera: false)
    }

    private func loadTrack(resetCamera: Bool) {
        points = drive.breadcrumbs
        heatmap = DriveTrack.heatmap(points: points)
        trackStats = DriveTrack.stats(points: points,
                                      duration: drive.duration,
                                      distanceMeters: drive.distanceMeters)
        movingSeconds = mode.isOnFoot
            ? AutoPause.movingTime(total: drive.duration, pauses: AutoPause.intervals(points: points))
            : nil
        // Track sessions, and Walk/Run laps, compare laps (the lap table), not whole sessions against a ghost.
        let ghostPoints = showsLaps ? [] : drive.route?.drives
            .filter { $0.countsTowardGhost(in: mode) && $0.id != drive.id }
            .min(by: { $0.duration < $1.duration })?
            .breadcrumbs ?? []
        comparison = GhostComparison.compare(drive: points, ghost: ghostPoints)
        loadLaps()
        selectedStretch = comparison.worstLosingIndex ?? selectedStretch
        if comparison.stretches.contains(where: { $0.index == selectedStretch }) == false {
            selectedStretch = comparison.worstLosingIndex ?? 0
        }
        if resetCamera {
            focusedStretch = nil
            highlightVertices = []
            #if DEBUG
            if UITestLaunch.appStoreScene == .summary {
                // A local curved stretch of I-70, not the whole 32 km swell, so
                // road tiles stay in the same zoom range as the 01 Drive still.
                cameraRequest = HeatmapCameraRequest.fitting(
                    points: UITestAppStoreDemo.driveSummaryCameraPoints(),
                    id: cameraRequest.id + 1,
                    paddingFraction: 0.18,
                    minSpanMeters: 2_500)
            } else {
                cameraRequest = HeatmapCameraRequest.fitting(points: points.map(\.geo),
                                                             id: cameraRequest.id + 1)
            }
            #else
            cameraRequest = HeatmapCameraRequest.fitting(points: points.map(\.geo),
                                                         id: cameraRequest.id + 1)
            #endif
        } else {
            applyFocus(focusedStretch, bumpCamera: false)
        }
        refreshMapPins()
    }

    private func toggleStretch(_ index: Int) {
        selectedStretch = index
        withAnimation(.easeInOut(duration: 0.25)) {
            if focusedStretch == index {
                applyFocus(nil, bumpCamera: true)
            } else {
                applyFocus(index, bumpCamera: true)
            }
        }
    }

    private func showWholeDrive() {
        withAnimation(.easeInOut(duration: 0.25)) {
            applyFocus(nil, bumpCamera: true)
        }
    }

    private func applyFocus(_ index: Int?, bumpCamera: Bool) {
        focusedStretch = index
        if showsLaps {
            applyLapFocus(index, bumpCamera: bumpCamera)
            return
        }
        if let index, let stretch = comparison.stretches.first(where: { $0.index == index }) {
            highlightVertices = heatmap.vertices(from: stretch.startMeters, to: stretch.endMeters)
            if bumpCamera {
                cameraRequest = HeatmapCameraRequest.fitting(points: stretch.mapPoints,
                                                             id: cameraRequest.id + 1,
                                                             paddingFraction: 0.20,
                                                             minSpanMeters: 700)
            }
        } else {
            highlightVertices = []
            if bumpCamera {
                cameraRequest = HeatmapCameraRequest.fitting(points: points.map(\.geo),
                                                             id: cameraRequest.id + 1)
            }
        }
    }

    // MARK: Track sessions (docs/track-mode.md)

    private static let lapRowHeight: CGFloat = 40
    private static let lapRowSpacing: CGFloat = 4
    /// Up to 3 rows show without scrolling; more laps scroll inside the table only (rule 6.17), so the screen
    /// itself still fits a 6.1" phone with the map at its minimum height.
    private static let lapRowsVisible = 3

    private var focusedLap: Lap? {
        guard showsLaps, let index = focusedStretch, laps.indices.contains(index) else { return nil }
        return laps[index]
    }

    /// "Lap 3" on a track or Walk/Run lap session, "Stretch 2" otherwise.
    private func focusName(_ index: Int) -> String {
        if showsLaps, laps.indices.contains(index) { return "Lap \(laps[index].number)" }
        return "Stretch \(index + 1)"
    }

    private var sessionBestLap: Lap? { LapStats.best(laps) }

    private var lapSectorCount: Int {
        drive.route?.trackLayout?.sectorCount ?? laps.map(\.sectors.count).max() ?? 1
    }

    /// Sum of this session's best sectors. Shown only when the track has sector lines (otherwise it is the best lap).
    private var theoreticalBest: Double? {
        lapSectorCount > 1 ? LapStats.theoreticalBest(laps, sectorCount: lapSectorCount) : nil
    }

    /// The best counted lap on this route over every session of the same mode.
    private var trackRecordLap: Double? {
        ModeFiltering.bestTrackLap(drive.route?.drives(for: mode) ?? [])?.lap.duration
    }

    private var lapTableHeight: CGFloat {
        let rows = CGFloat(min(laps.count, Self.lapRowsVisible))
        return max(0, rows * Self.lapRowHeight + (rows - 1) * Self.lapRowSpacing)
    }

    private var trackLapSection: some View {
        let best = sessionBestLap
        let bestSectors = LapStats.bestSectors(laps, sectorCount: lapSectorCount)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                lapFigure("Best lap", LapFormat.time(best?.duration), color: Theme.good)
                if let theoreticalBest {
                    lapFigure("Theoretical", LapFormat.time(theoreticalBest), color: Theme.textPrimary)
                }
                lapFigure("Laps", "\(laps.count)", color: Theme.textPrimary)
                if let record = trackRecordLap, let best, record < best.duration - 0.05 {
                    lapFigure(mode.isTrack ? "Track best" : "Best on route", LapFormat.time(record), color: Theme.ghost)
                }
            }
            if laps.isEmpty {
                Text(mode.isTrack
                     ? "No complete laps in this session. Out-laps and in-laps are not counted."
                     : "No complete laps in this walk. Cross the line twice to time a lap.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: Self.lapRowSpacing) {
                        ForEach(laps.indices, id: \.self) { i in
                            lapRow(i, best: best, bestSectors: bestSectors)
                        }
                    }
                }
                .frame(height: lapTableHeight)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(laps.count > Self.lapRowsVisible ? .visible : .hidden)
                .accessibilityLabel("Laps")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func lapFigure(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    /// One lap: number, time (best lap green), delta to the session's best, top speed, sector times (best sector green).
    private func lapRow(_ index: Int, best: Lap?, bestSectors: [Double?]) -> some View {
        let lap = laps[index]
        let isBestLap = lap.number == best?.number
        let delta = best.map { lap.duration - $0.duration }
        let focused = focusedStretch == index
        return Button {
            toggleLap(index)
        } label: {
            HStack(spacing: 8) {
                Text("L\(lap.number)")
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, alignment: .leading)
                Text(LapFormat.time(lap.duration))
                    .fontWeight(.bold)
                    .foregroundStyle(isBestLap ? Theme.good : Theme.textPrimary)
                    .frame(minWidth: 56, alignment: .leading)
                Text(isBestLap ? "Best" : LapFormat.delta(delta))
                    .foregroundStyle(isBestLap ? Theme.good : Theme.behind)
                    .frame(minWidth: 40, alignment: .leading)
                if mode.isOnFoot {
                    Text(PaceFormat.string(metersPerSecond: lap.duration > 0 ? lap.distanceMeters / lap.duration : nil))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                } else {
                    Text(SpeedDisplay.string(metersPerSecond: lap.topSpeed, mode: mode))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if lapSectorCount > 1, !mode.isOnFoot {
                    sectorTimes(lap, bestSectors: bestSectors)
                }
            }
            .font(.footnote.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: Self.lapRowHeight, maxHeight: Self.lapRowHeight)
            .contentShape(Rectangle())
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(focused ? Theme.accent : (isBestLap ? Theme.good.opacity(0.7) : Theme.cardStroke),
                            lineWidth: focused ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lapAccessibility(lap, isBest: isBestLap, delta: delta))
        .accessibilityHint(focused ? "Shows the whole session again" : "Shows this lap on the map with its own speeds")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private func sectorTimes(_ lap: Lap, bestSectors: [Double?]) -> some View {
        HStack(spacing: 4) {
            if lap.sectors.count == lapSectorCount {
                ForEach(lap.sectors.indices, id: \.self) { i in
                    Text(LapFormat.time(lap.sectors[i]))
                        .foregroundStyle(isBestSector(lap.sectors[i], i, bestSectors) ? Theme.good : Theme.textSecondary)
                }
            } else {
                Text("sector missed")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .font(.caption2.monospacedDigit())
    }

    private func isBestSector(_ value: Double, _ index: Int, _ bestSectors: [Double?]) -> Bool {
        guard bestSectors.indices.contains(index), let best = bestSectors[index] else { return false }
        return abs(value - best) < 0.0005
    }

    private func lapAccessibility(_ lap: Lap, isBest: Bool, delta: Double?) -> String {
        var parts = ["Lap \(lap.number)", LapFormat.spokenTime(lap.duration)]
        if isBest {
            parts.append("best lap")
        } else if let delta {
            parts.append(LapFormat.spokenDelta(delta))
        }
        if mode.isOnFoot {
            parts.append(WalkLapFormat.spoken(duration: lap.duration, meters: lap.distanceMeters))
        } else if lap.topSpeed != nil {
            parts.append("top speed \(speedSpoken(lap.topSpeed))")
        }
        if lapSectorCount > 1, lap.sectors.count == lapSectorCount {
            parts.append(lap.sectors.enumerated().map { "sector \($0.offset + 1) \(LapFormat.time($0.element))" }
                .joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }

    private func loadLaps() {
        guard showsLaps else {
            laps = []
            lapRanges = []
            return
        }
        laps = drive.laps
        guard let profile = TrackDistanceProfile.build(points) else {
            lapRanges = laps.map { _ in 0...0 }
            return
        }
        lapRanges = laps.map { lap in
            let lo = LapGeometry.distance(atTime: lap.start, profile: profile)
            let hi = LapGeometry.distance(atTime: lap.end, profile: profile)
            return min(lo, hi)...max(lo, hi)
        }
    }

    private func toggleLap(_ index: Int) {
        withAnimation(.easeInOut(duration: 0.25)) {
            applyFocus(focusedStretch == index ? nil : index, bumpCamera: true)
        }
    }

    /// Same behavior as a stretch chip: highlight the lap on the heat map, zoom to it, and switch the tiles and the
    /// legend to the lap's own numbers.
    private func applyLapFocus(_ index: Int?, bumpCamera: Bool) {
        if let index, lapRanges.indices.contains(index), laps.indices.contains(index) {
            let range = lapRanges[index]
            highlightVertices = heatmap.vertices(from: range.lowerBound, to: range.upperBound)
            if bumpCamera {
                let lap = laps[index]
                cameraRequest = HeatmapCameraRequest.fitting(points: LapGeometry.slice(points, from: lap.start, to: lap.end).map(\.geo),
                                                             id: cameraRequest.id + 1,
                                                             paddingFraction: 0.20,
                                                             minSpanMeters: 300)
            }
        } else {
            focusedStretch = nil
            highlightVertices = []
            if bumpCamera {
                cameraRequest = HeatmapCameraRequest.fitting(points: points.map(\.geo),
                                                             id: cameraRequest.id + 1)
            }
        }
    }

    private func refreshMapPins() {
        var pins: [HeatmapMapPin] = []
        if let first = points.first {
            pins.append(HeatmapMapPin(id: "start", title: "Start", systemImage: "flag.fill",
                                      latitude: first.geo.latitude, longitude: first.geo.longitude,
                                      tintR: 0.49, tintG: 0.96, tintB: 0.88))
        }
        if let last = points.last, points.count > 1 {
            pins.append(HeatmapMapPin(id: "end", title: "End", systemImage: "flag.checkered",
                                      latitude: last.geo.latitude, longitude: last.geo.longitude,
                                      tintR: 0.45, tintG: 0.95, tintB: 0.60))
        }
        if let slowest = heatmap.slowest {
            pins.append(HeatmapMapPin(id: "slowest", title: slowestLabel(slowest),
                                      systemImage: "tortoise.fill",
                                      latitude: slowest.midpoint.latitude,
                                      longitude: slowest.midpoint.longitude,
                                      tintR: 1.00, tintG: 0.36, tintB: 0.45))
        }
        for pin in drive.route?.checkpoints ?? [] {
            pins.append(HeatmapMapPin(id: "cp-\(pin.id.uuidString)", title: pin.name,
                                      systemImage: "mappin",
                                      latitude: pin.geo.latitude, longitude: pin.geo.longitude,
                                      tintR: 0.49, tintG: 0.96, tintB: 0.88))
        }
        if let start = draft.startPin {
            pins.append(HeatmapMapPin(id: "seg-start", title: "Start",
                                      systemImage: "mappin.circle.fill",
                                      latitude: start.latitude, longitude: start.longitude,
                                      tintR: 0.45, tintG: 0.95, tintB: 0.60))
        }
        if let end = draft.endPin {
            pins.append(HeatmapMapPin(id: "seg-end", title: "End",
                                      systemImage: "mappin.circle.fill",
                                      latitude: end.latitude, longitude: end.longitude,
                                      tintR: 0.49, tintG: 0.96, tintB: 0.88))
        }
        // Draft placement highlight uses the same overlay as a focused stretch;
        // a focused chip wins, and leaving placement must clear the green path.
        if focusedStretch == nil {
            highlightVertices = draft.highlight.count >= 2
                ? draftHighlightVertices(draft.highlight)
                : []
        }
        // Only markers created during this drive (inclusive of the start and end instants). Pattern spots
        // and older markers stay off the summary.
        let sessionMarks = SessionMarkers.filter(sightings, timestamp: \.timestamp,
                                                 start: drive.departure, end: drive.arrival)
        for sighting in sessionMarks {
            let tag = sighting.markerTag
            let rgb = tag.tintRGB
            pins.append(HeatmapMapPin(id: "marker-\(sighting.id.uuidString)",
                                      title: tag.displayName,
                                      systemImage: tag.systemImage,
                                      latitude: sighting.location.latitude,
                                      longitude: sighting.location.longitude,
                                      tintR: rgb.r, tintG: rgb.g, tintB: rgb.b,
                                      opacity: 1))
        }
        mapPins = pins
    }

    private func draftHighlightVertices(_ path: [GeoPoint]) -> [HeatmapVertex] {
        guard path.count >= 2 else { return [] }
        let green = RGBColor(r: 0.45, g: 0.95, b: 0.60)
        var distance = 0.0
        var verts: [HeatmapVertex] = [
            HeatmapVertex(point: path[0], mph: 0, rgb: green, location: 0, distanceMeters: 0)
        ]
        for i in 1..<path.count {
            distance += path[i - 1].distance(to: path[i])
            verts.append(HeatmapVertex(point: path[i], mph: 0, rgb: green,
                                       location: 0, distanceMeters: distance))
        }
        return SpeedHeatmap.renormalizeLocations(verts)
    }

    private func speedColor(_ rgb: RGBColor) -> Color {
        Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// Sheet shown when a drive ends on the Drive tab.
struct DriveSummarySheet: View {
    let result: DriveResult
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var drive: Drive?

    var body: some View {
        NavigationStack {
            Group {
                if let drive {
                    DriveDetailView(drive: drive)
                } else {
                    fallback
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { load() }
    }

    private var fallback: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result.wasBest ? "New ghost" : SessionNoun.saved(result.activity))
                .font(.title2.weight(.bold))
                .foregroundStyle(result.wasBest ? Theme.good : Theme.textPrimary)
            Text(TimeUtils.durationString(result.duration))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            if let note = result.note {
                Text(note).font(.footnote).foregroundStyle(Theme.behind)
            }
            if let best = result.previousBest {
                Text("Previous ghost \(TimeUtils.durationString(best))")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ghostChrome(title: result.routeName)
    }

    private func load() {
        guard let id = result.driveID else { return }
        let descriptor = FetchDescriptor<Drive>(predicate: #Predicate<Drive> { $0.id == id })
        drive = try? modelContext.fetch(descriptor).first
    }
}

/// History's way into a run's details. The run can be deleted while its details are open in History (deleting its
/// route from the Routes tab deletes it too), and reading a deleted run's fields can crash. The query empties as soon
/// as the run is gone, so this shows a plain note instead of the old screen.
struct HistoryDriveDetail: View {
    let drive: Drive
    @Query private var stillSaved: [Drive]

    init(drive: Drive) {
        self.drive = drive
        let id = drive.id
        _stillSaved = Query(filter: #Predicate<Drive> { $0.id == id })
    }

    var body: some View {
        if let saved = stillSaved.first, !saved.isDeleted {
            DriveDetailView(drive: saved)
        } else {
            ContentUnavailableView("This was deleted", systemImage: "trash",
                                   description: Text("It's no longer in History."))
        }
    }
}
