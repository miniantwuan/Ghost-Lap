import SwiftUI
import SwiftData
import MapKit

/// After-drive summary and History detail: speed heatmap, time, distance, speeds, vs ghost.
/// Fits on one 6.1" screen (no ScrollView): the map flexes and the times live in the nav title.
struct DriveDetailView: View {
    let drive: Drive
    @State private var points: [BreadcrumbPoint] = []
    @State private var heatmap: DriveHeatmap = .empty
    @State private var trackStats: DriveTrackStats?
    @State private var camera: MapCameraPosition = .automatic
    @State private var comparison = GhostComparison.empty
    @State private var selectedStretch = 0
    @State private var confirmCount = false
    @State private var confirmDontCount = false
    @State private var showingSegments = false
    @State private var draft: SegmentDraft = .idle
    @State private var lastTapAt: Date?
    @State private var draftName: String = ""
    @State private var showingNameAlert = false
    @State private var placementMessage: String?
    @State private var cameraCenter: CLLocationCoordinate2D?
    @Query(sort: \SavedSegment.createdAt) private var allSegments: [SavedSegment]
    @Environment(\.modelContext) private var modelContext

    private var isBest: Bool {
        drive.route?.stats?.bestID == drive.id
    }

    private var otherBest: TimeInterval? {
        drive.route?.drives.filter { $0.ghostEligible && $0.id != drive.id }.map(\.duration).min()
    }

    private var standing: GhostStanding {
        DriveTrack.standing(duration: drive.duration,
                            ghostEligible: drive.ghostEligible,
                            thisIsBest: isBest,
                            otherBest: otherBest)
    }

    var body: some View {
        VStack(spacing: 10) {
            summaryMap

            if !heatmap.strokes.isEmpty {
                speedLegend
            }

            if points.isEmpty {
                Text("No route map for this drive.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.sm) {
                StatTile(title: "Time", value: TimeUtils.durationString(drive.duration),
                         color: isBest ? Theme.good : Theme.textPrimary, compact: true)
                StatTile(title: "Distance", value: RouteDistance.milesString(drive.distanceMeters),
                         compact: true)
                StatTile(title: "Average", value: DriveTrack.speedString(metersPerSecond: trackStats?.averageSpeedMps),
                         compact: true)
                StatTile(title: "Top speed", value: DriveTrack.speedString(metersPerSecond: trackStats?.topSpeedMps),
                         compact: true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(DriveTrack.standingTitle(standing).uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textSecondary)
                Text(DriveTrack.standingDetail(standing))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(standingColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .ghostCard(tint: (isBest ? Theme.good : Theme.ghost).opacity(0.45), padding: 10)

            stretchComparison

            segmentsRow

            if let reason = drive.notCountedReason {
                Text(reason.label + ". " + reason.detail)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            overrideButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ghostChrome(title: TimeUtils.driveSummaryTitle(departure: drive.departure, arrival: drive.arrival))
        .confirmationDialog("Count this run?", isPresented: $confirmCount, titleVisibility: .visible) {
            Button("Count this run") { applyOverride(count: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This run will count toward your ghost, average and predictions. If it's your best, it becomes the ghost.")
        }
        .confirmationDialog("Don't count this run?", isPresented: $confirmDontCount, titleVisibility: .visible) {
            Button("Don't count this run") { applyOverride(count: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This run will not count toward your ghost, average or predictions.")
        }
        .task { loadTrack(resetCamera: true) }
        .sheet(isPresented: $showingSegments) {
            DriveSegmentsSheet(drive: drive, points: points)
        }
        .alert("Name this segment", isPresented: $showingNameAlert) {
            TextField("Name", text: $draftName)
            Button("Save") { saveDraft() }
            Button("Cancel", role: .cancel) { cancelDraft() }
        }
    }

    private var speedLegend: some View {
        let legend = heatmap.legend
        return VStack(spacing: 4) {
            LinearGradient(colors: SpeedHeatmap.ramp.map { speedColor($0) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 6)
                .clipShape(Capsule())
            HStack {
                Text(legend.lowLabel)
                Spacer()
                if legend.showsMid {
                    Text(legend.midLabel)
                }
                Spacer()
                Text(legend.highLabel)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed colors, \(legend.lowLabel) to \(legend.highLabel)")
    }

    private var mapAccessibilityLabel: String {
        if heatmap.strokes.isEmpty {
            return "Route map"
        }
        var label = "Route map, path colored by speed from \(heatmap.legend.lowLabel) to \(heatmap.legend.highLabel)"
        if let worst = comparison.worstLosingStretch {
            label += ". Stretch \(worst.index + 1) lost the most time versus your ghost"
        }
        return label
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
                    selectedStretch = stretch.index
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
                            .stroke(selectedStretch == stretch.index ? Theme.accent : Theme.cardStroke,
                                    lineWidth: selectedStretch == stretch.index ? 2 : 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(stretchAccessibility(stretch))
                .accessibilityHint("Shows this stretch's time versus your ghost")
                .accessibilityAddTraits(selectedStretch == stretch.index ? .isSelected : [])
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
        "\(Int(stretch.speedMph.rounded())) mph"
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
        case .notCounted: return Theme.warning
        case .none: return Theme.textPrimary
        }
    }

    private var overrideButton: some View {
        Button {
            if drive.ghostEligible { confirmDontCount = true }
            else { confirmCount = true }
        } label: {
            Text(drive.ghostEligible ? "Don't count this run" : "Count this run")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(drive.ghostEligible ? Theme.textSecondary : Theme.good)
        .accessibilityHint(drive.ghostEligible
                           ? "Stops this run from counting toward your ghost"
                           : "Counts this run toward your ghost. If it's your best, it becomes the ghost.")
    }



    // MARK: Summary map (broken out so the compiler can type-check it)

    private struct ColoredSegment: Identifiable {
        var id: String
        var coordinates: [CLLocationCoordinate2D]
        var color: Color
        var width: CGFloat
    }

    private struct MapPinMark: Identifiable {
        var id: String
        var title: String
        var systemImage: String
        var coordinate: CLLocationCoordinate2D
        var tint: Color
    }

    private var coloredSegments: [ColoredSegment] {
        heatmap.strokes.map { stroke in
            ColoredSegment(id: "heat-\(stroke.id)",
                           coordinates: stroke.points.map(\.coordinate),
                           color: speedColor(stroke.rgb),
                           width: 5)
        }
    }

    private var losingSegment: ColoredSegment? {
        guard let worst = comparison.worstLosingStretch, worst.mapPoints.count >= 2 else { return nil }
        return ColoredSegment(id: "losing",
                              coordinates: worst.mapPoints.map(\.coordinate),
                              color: Theme.behind,
                              width: 8)
    }

    private var allMapPins: [MapPinMark] {
        var pins: [MapPinMark] = []
        if let first = points.first {
            pins.append(MapPinMark(id: "start", title: "Start", systemImage: "flag.fill",
                                   coordinate: first.geo.coordinate, tint: Theme.accent))
        }
        if let last = points.last, points.count > 1 {
            pins.append(MapPinMark(id: "end", title: "End", systemImage: "flag.checkered",
                                   coordinate: last.geo.coordinate, tint: Theme.good))
        }
        if let slowest = heatmap.slowest {
            pins.append(MapPinMark(id: "slowest", title: slowestLabel(slowest), systemImage: "tortoise.fill",
                                   coordinate: slowest.midpoint.coordinate, tint: Theme.warning))
        }
        for pin in checkpointPins {
            pins.append(MapPinMark(id: pin.id, title: pin.name, systemImage: "mappin",
                                   coordinate: pin.point.coordinate, tint: Theme.accent))
        }
        if let start = draft.startPin {
            pins.append(MapPinMark(id: "seg-start", title: "Start", systemImage: "mappin.circle.fill",
                                   coordinate: start.coordinate, tint: Theme.good))
        }
        if let end = draft.endPin {
            pins.append(MapPinMark(id: "seg-end", title: "End", systemImage: "mappin.circle.fill",
                                   coordinate: end.coordinate, tint: Theme.accent))
        }
        return pins
    }

    private var highlightSegment: ColoredSegment? {
        let path: [GeoPoint] = draft.highlight
        guard path.count >= 2 else { return nil }
        return ColoredSegment(id: "highlight",
                              coordinates: path.map(\.coordinate),
                              color: Theme.good,
                              width: 8)
    }

    @MapContentBuilder
    private var summaryMapContent: some MapContent {
        ForEach(coloredSegments) { segment in
            MapPolyline(coordinates: segment.coordinates)
                .stroke(segment.color, lineWidth: segment.width)
        }
        if let losing = losingSegment {
            MapPolyline(coordinates: losing.coordinates)
                .stroke(losing.color, lineWidth: losing.width)
        }
        if let highlight = highlightSegment {
            MapPolyline(coordinates: highlight.coordinates)
                .stroke(highlight.color, lineWidth: highlight.width)
        }
        ForEach(allMapPins) { pin in
            Marker(pin.title, systemImage: pin.systemImage, coordinate: pin.coordinate)
                .tint(pin.tint)
        }
    }

    private var summaryMap: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                summaryMapContent
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControls {
                MapCompass()
            }
            .highPriorityGesture(placementTapGesture(proxy), including: draft.isPlacing ? .all : .none)
            .onMapCameraChange { context in
                cameraCenter = context.camera.centerCoordinate
            }
            .accessibilityAction(named: "Drop a pin on the path") {
                if draft.isPlacing { dropPinAtCameraCenter() }
            }
        }
        .frame(maxHeight: .infinity)
        .frame(minHeight: 160)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .accessibilityLabel(mapAccessibilityLabel)
        .accessibilityHint(draft.isPlacing ? SegmentCopy.placementHint : "")
    }

    private func placementTapGesture(_ proxy: MapProxy) -> some Gesture {
        SpatialTapGesture(coordinateSpace: .local)
            .onEnded { event in
                guard draft.isPlacing else { return }
                guard let coord = proxy.convert(event.location, from: .local) else { return }
                applyTap(at: GeoPoint(coord))
            }
    }

    private func dropPinAtCameraCenter() {
        guard draft.isPlacing else { return }
        let mid: GeoPoint? = points.isEmpty ? nil : points[points.count / 2].geo
        let raw: GeoPoint? = cameraCenter.map { GeoPoint($0) } ?? mid
        if let raw {
            applyTap(at: raw)
        }
    }

    private struct TrackPin: Identifiable {
        var id: String
        var name: String
        var point: GeoPoint
    }

    private var checkpointPins: [TrackPin] {
        (drive.route?.checkpoints ?? []).map { pin in
            TrackPin(id: "cp-\(pin.id.uuidString)", name: pin.name, point: pin.geo)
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

    private var idleSegmentsBar: some View {
        HStack(spacing: 8) {
            Button(action: startPlacement) {
                Text("Make a segment")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(SegmentCopy.placementHint)

            Button { showingSegments = true } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Segments")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(segmentsRowSubtitle)
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Segments, \(segmentsRowSubtitle)")
            .accessibilityHint("Opens every saved segment and checkpoint splits.")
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
        draft = SegmentPlacement.begin(draft)
        lastTapAt = nil
        placementMessage = nil
    }

    private func cancelDraft() {
        draft = .idle
        draftName = ""
        showingNameAlert = false
        lastTapAt = nil
        placementMessage = nil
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
            placementMessage = SegmentCopy.offTrack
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
        let ghostPoints = drive.route?.drives
            .filter { $0.ghostEligible && $0.id != drive.id }
            .min(by: { $0.duration < $1.duration })?
            .breadcrumbs ?? []
        comparison = GhostComparison.compare(drive: points, ghost: ghostPoints)
        selectedStretch = comparison.worstLosingIndex ?? selectedStretch
        if comparison.stretches.contains(where: { $0.index == selectedStretch }) == false {
            selectedStretch = comparison.worstLosingIndex ?? 0
        }
        guard resetCamera else { return }
        if let rect = MapRegions.paddedMapRect(points.map(\.geo)) {
            camera = .rect(rect)
        } else if let region = MapRegions.fitting(points.map(\.geo), paddingFactor: 1.6) {
            camera = .region(region)
        }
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
            Text(result.wasBest ? "New ghost" : "Drive saved")
                .font(.title2.weight(.bold))
                .foregroundStyle(result.wasBest ? Theme.good : Theme.textPrimary)
            Text(TimeUtils.durationString(result.duration))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            if let note = result.note {
                Text(note).font(.footnote).foregroundStyle(Theme.warning)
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
