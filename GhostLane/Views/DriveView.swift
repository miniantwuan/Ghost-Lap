import SwiftUI
import SwiftData
import CoreLocation
import UIKit
import MapKit

/// Home tab: start/stop a drive, see the live ghost delta, and drop a marker with one tap.
struct DriveView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @Query(sort: \PoliceSighting.timestamp, order: .reverse) private var sightings: [PoliceSighting]
    @Query(sort: \SavedSegment.createdAt) private var segments: [SavedSegment]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var confirmDiscard = false
    @State private var showingNewRoute = false
    @State private var showingTrackEditor = false
    @State private var confirmFreeDrive = false
    @AppStorage(TrackPreferences.speakLapsKey) private var speakLaps = true
    @State private var now = Date()
    @State private var driveCamera: MapCameraPosition = .userLocation(followsHeading: false, fallback: .automatic)
    /// North-up (default) or heading-up for the live map (`MapOrientation`, persisted).
    @AppStorage(MapOrientation.storageKey) private var mapHeadingUp = false
    /// The course camera's last heading (no compass), kept while stopped so the map does not spin.
    @State private var lastCourseHeading: Double?
    /// Usual-path points for "along the route" report filtering, filled when a drive starts — not on the GPS tick.
    @State private var usualPathCache: [GeoPoint] = []
    @State private var usualPathRouteID: UUID?
    /// Refreshed by a timer so the Discard menu is not rebuilt inside a TimelineView (it could close while open).
    @State private var moving = false
    @AppStorage(MarkerPreferences.tagRawKey) private var lastTagRaw: String = "police"
    @AppStorage(MarkerPreferences.customLabelKey) private var lastCustomLabel: String = ""
    @State private var customDraft = ""
    @State private var showingCustomField = false
    /// The mode the start button starts (Drive / Walk / Run). Shared with Plan, History and Segments.
    @AppStorage(ActivityMode.storageKey) private var modeRaw: String = ActivityMode.drive.rawValue
    private let movingClock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var defaultTag: MarkerTag {
        MarkerTag.resolve(tagRaw: lastTagRaw.isEmpty ? nil : lastTagRaw,
                          customLabel: lastCustomLabel.isEmpty ? nil : lastCustomLabel)
    }

    /// Commute routes (not tracks) for drive / walk / run; tracks for track mode. Each mode only offers its own kind.
    private var commuteRoutes: [SavedRoute] { routes.filter { !$0.isTrack } }
    private var tracks: [SavedRoute] { routes.filter(\.isTrack) }
    private var route: SavedRoute? {
        selectedMode == .track ? tracks.selected(selectedRouteID) : commuteRoutes.selected(selectedRouteID)
    }

    private var selectedMode: ActivityMode { ActivityMode.selected(raw: modeRaw) }

    /// The run in progress decides; idle, the selected mode.
    private var sessionMode: ActivityMode { coordinator.active?.mode ?? selectedMode }

    /// The drop-a-marker button is drive-only (docs/modes.md).
    private var showsReportButton: Bool { sessionMode.allowsMarkers }

    var body: some View {
        NavigationStack {
            Group {
                if let active = coordinator.active {
                    if active.mode.isTrack {
                        TrackLiveView(state: active, trackName: active.routeName)
                    } else {
                        drivingScreen(active)
                    }
                } else {
                    idleScroll
                }
            }
            .ghostChrome(title: "Drive")
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
            .sheet(isPresented: $showingTrackEditor) {
                TrackEditorView(route: nil) { saved in
                    selectedRouteID = saved.id.uuidString
                }
            }
            .sheet(item: resultSheet) { result in
                DriveSummarySheet(result: result)
            }
            .sheet(item: newRouteSheet) { offer in
                NewRouteSheet(suggestedName: offer.suggestedName,
                              noun: newRouteNoun(offer),
                              declineTitle: offer.currentRouteName.map { "Keep on \($0)" } ?? "Discard \(newRouteNoun(offer))",
                              onSave: { name in
                                  if let id = coordinator.saveNewRoute(offer, name: name) { selectedRouteID = id.uuidString }
                              },
                              onDecline: { coordinator.declineNewRoute(offer) })
            }
            .onReceive(clock) { now = $0 }
            // The moving flag is only for a drive in progress: no timer work otherwise (R4-L6), and it is reset when the drive
            // ends. It starts from the real state when the tab appears, not from false (R4-M2).
            .onAppear { refreshMoving() }
            .onReceive(movingClock) { _ in refreshMoving() }
            .onChange(of: coordinator.active == nil) { _, ended in
                if ended {
                    refreshMoving()
                } else {
                    lastCourseHeading = nil
                    updateLiveCamera()
                }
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
            // On foot there is no button; the inset then only exists while a notice shows (no blank band).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomInset
            }
            .onChange(of: coordinator.reportNotice) { _, notice in
                announce(notice)
            }
            .onChange(of: modeRaw) {
                coordinator.selectedModeChanged()
            }
        }
    }

    @ViewBuilder
    private var bottomInset: some View {
        if showsReportButton || coordinator.reportNotice != nil {
            VStack(spacing: Theme.Spacing.sm) {
                if let notice = coordinator.reportNotice {
                    reportSnackbar(notice)
                }
                if showsReportButton {
                    reportButton
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Theme.background)
        }
    }

    /// Haptic and VoiceOver announcement for a marker or finish notice (moved off the report button, which is
    /// hidden on foot, so refusals are still announced there).
    private func announce(_ notice: ReportNotice?) {
        guard let notice else { return }
        switch notice.kind {
        case .working:
            break
        case .logged:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AccessibilityNotification.Announcement(ReportNotice.loggedAnnouncement(for: notice.tag ?? defaultTag)).post()
        case .refused:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            AccessibilityNotification.Announcement(notice.message).post()
        case .info:
            break   // "Already logged": quiet, no haptic and no announcement
        }
    }

    // MARK: Pieces

    private var resultSheet: Binding<DriveResult?> {
        Binding(
            get: { coordinator.lastResult },
            set: { if $0 == nil { coordinator.dismissResult() } }
        )
    }

    /// Only the coordinator closes the new-route sheet (Save or Discard / Keep); a swipe is disabled in the sheet.
    private var newRouteSheet: Binding<NewRouteOffer?> {
        Binding(get: { coordinator.pendingNewRoute }, set: { _ in })
    }

    private func newRouteNoun(_ offer: NewRouteOffer) -> String { offer.noun }

    /// "Free drive" / "Free walk" / "Free run": timing with no route. Stop files it (see `RouteFiling`).
    private var freeDriveTitle: String { "Free \(selectedMode.noun(count: 1))" }

    private var freeDriveChip: some View {
        Button {
            confirmFreeDrive = true
        } label: {
            Label(freeDriveTitle, systemImage: "scribble.variable")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(Theme.card, in: Capsule())
                .overlay(Capsule().stroke(Theme.cardStroke, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(freeDriveTitle), no route")
        .accessibilityHint("Starts timing now without a route. When you stop, it is saved under a matching route or as a new one.")
        .confirmationDialog("Start a \(freeDriveTitle.lowercased())?", isPresented: $confirmFreeDrive, titleVisibility: .visible) {
            Button("Start \(freeDriveTitle.lowercased())") {
                coordinator.requestPermissions()
                coordinator.startFreeDrive(mode: selectedMode)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Timing starts now, with no route. When you stop, it is saved under the route it started and ended on, or you can save it as a new route.")
        }
    }

    private var idleScroll: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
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
                if selectedMode == .track {
                    trackIdleSection
                } else if commuteRoutes.isEmpty {
                    EmptyStateView(
                        systemImage: "map",
                        title: "No route yet",
                        message: "Add your commute. Every drive gets timed, and your fastest becomes the ghost to beat.",
                        actionTitle: "Add your commute") {
                            showingNewRoute = true
                        }
                        .ghostCard()
                    // The mode picker stays reachable with no route, so Track can still be chosen.
                    ModeStartButton(modeRaw: $modeRaw) { _ in showingNewRoute = true }
                    HStack {
                        Text("Or just go: a free run becomes a route when you stop.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        freeDriveChip
                    }
                } else {
                    // The route tabs scroll; "Free drive" stays pinned beside them.
                    HStack(spacing: 8) {
                        RoutePickerBar(routes: commuteRoutes, selectedID: $selectedRouteID)
                        freeDriveChip
                    }
                    if let route {
                        idleCard(route)
                    }
                }
                ForEach(coordinator.warnings) { warning in
                    warningCard(warning)
                }
                if let msg = coordinator.statusMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .padding(16)
            .task(id: coordinator.statusMessage) {
                guard coordinator.statusMessage != nil else { return }
                let nanos = UInt64(StatusNoticePolicy.visibleSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                if Task.isCancelled { return }
                coordinator.clearStatusMessage()
            }
        }
    }

    private func drivingScreen(_ state: ActiveDriveState) -> some View {
        // A free drive has no route: no start/destination pins, checkpoints or usual path.
        let route = state.isFreeDrive ? nil : (routes.first { $0.id == state.routeID } ?? self.route)
        // Built from @Query + the saved route, not from the GPS callback. A newly saved
        // a marker is in `sightings` as soon as `dropMarker` inserts it, so its pin appears
        // on the next view turn — the Map content is this list, not a one-shot snapshot.
        let pins = liveMapPins(route: route, driveStartedAt: state.startedAt)
        let routePins = pins.filter { !$0.kind.isMarker }
        let markerPins = pins.filter { $0.kind.isMarker }
        return ZStack(alignment: .top) {
            Map(position: $driveCamera, interactionModes: MapInteractionModes()) {
                UserAnnotation()
                if state.drawnPath.count > 1 {
                    MapPolyline(coordinates: state.drawnPath.coordinates)
                        .stroke(Theme.accent, lineWidth: 6)
                }
                ForEach(routePins) { pin in
                    Marker(pin.title, systemImage: pin.systemImage,
                           coordinate: CLLocationCoordinate2D(latitude: pin.latitude,
                                                              longitude: pin.longitude))
                        .tint(Self.livePinTint(pin))
                }
                ForEach(markerPins) { pin in
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: pin.latitude,
                                                                      longitude: pin.longitude),
                               anchor: .bottom) {
                        LiveMarkerPinView(pin: pin)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .accessibilityLabel("Live drive map")
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    if state.waitingForStart {
                        waitingCard
                    } else {
                        liveStats(state)
                    }
                    VStack(spacing: 4) {
                        if state.autoStarted {
                            Text("Auto")
                                .font(.caption2.weight(.heavy))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Theme.accent.opacity(0.22), in: Capsule())
                                .foregroundStyle(Theme.accent)
                                .accessibilityLabel("Started automatically")
                        }
                        discardMenu
                        orientationButton
                    }
                }
                ForEach(coordinator.issues, id: \.self) { issue in
                    issueCard(issue)
                }
                ForEach(coordinator.warnings) { warning in
                    warningCard(warning)
                }
                Spacer(minLength: 8)
                stopButton
            }
            .padding(16)
        }
        .onAppear {
            updateLiveCamera()
            // Decode the ghost path once, when the drive screen appears, not on every location tick.
            if let route {
                usualPathCache = route.ghostDrive(for: state.mode)?.breadcrumbs.map(\.geo) ?? []
                usualPathRouteID = route.id
            }
        }
        .onChange(of: coordinator.lastLocation?.timestamp) {
            // Only the no-compass heading-up camera needs moving by hand; `.userLocation` follows on its own.
            if mapHeadingUp, !CLLocationManager.headingAvailable() { updateLiveCamera() }
        }
        .onChange(of: coordinator.ghostVoiceOver?.sequence) {
            if let text = coordinator.ghostVoiceOver?.text {
                AccessibilityNotification.Announcement(text).post()
            }
        }
        .confirmationDialog("Discard this drive?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard drive", role: .destructive) { coordinator.cancelDrive(byUser: true) }
            Button("Keep driving", role: .cancel) {}
        } message: {
            Text("Nothing will be saved.")
        }
        .confirmationDialog(
            coordinator.stopOffer?.reason.offerTitle ?? "",
            isPresented: Binding(get: { coordinator.stopOffer != nil },
                                 set: { if !$0 { coordinator.dismissStopOffer() } }),
            titleVisibility: .visible,
            presenting: coordinator.stopOffer
        ) { offer in
            if let other = offer.moveTo {
                Button("Save under \(other.name)") { coordinator.saveStopOfferMoving(offer) }
            }
            if offer.offersNewRoute {
                Button("Save as new route") { coordinator.saveStopOfferAsNewRoute(offer) }
            }
            Button(offer.moveTo != nil || offer.offersNewRoute
                   ? "Keep as alternate (not counted)" : "Save anyway (not a ghost)") {
                coordinator.saveStopOfferAnyway(offer)
            }
            Button("Discard drive", role: .destructive) { coordinator.cancelDrive(byUser: true) }
            Button("Keep driving", role: .cancel) {}
        } message: { offer in
            if let other = offer.moveTo {
                Text("It started and ended at \(other.name)'s start and destination, so it can be saved there as a normal run. Kept on this route, it is in History but never counts toward your ghost.")
            } else {
                Text("A run saved anyway is kept in History but never counts toward your ghost, average or predictions.")
            }
        }
    }

    private var waitingCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Waiting for start point")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Timing starts when you reach the start.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Waiting for start point. Timing starts when you reach the start.")
    }

    private func liveStats(_ state: ActiveDriveState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(state.startedAt))
            let foot = OnFootLive(state: state, elapsed: elapsed)
            HStack(spacing: 10) {
                liveStat(title: "Elapsed",
                         value: TimeUtils.stopwatchString(elapsed),
                         subtitle: foot?.elapsedCaption,
                         color: Theme.textPrimary,
                         spoken: "Elapsed, \(TimeUtils.durationString(elapsed))" + (foot.map { ", \($0.elapsedSpoken)" } ?? ""))
                liveStat(title: "Distance",
                         value: RouteDistance.milesString(state.smoothedDistanceMeters),
                         subtitle: foot?.paceCaption,
                         color: Theme.textPrimary,
                         spoken: "Distance, \(RouteDistance.milesString(state.smoothedDistanceMeters))"
                            + (foot.map { ", average pace \($0.paceSpoken)" } ?? ""))
                if let delta = coordinator.ghostDelta {
                    liveStat(title: "Ghost",
                             value: TimeUtils.signedDeltaString(delta),
                             subtitle: GhostDeltaStyle.caption(delta),
                             color: deltaColor(delta),
                             spoken: ghostSpoken(delta),
                             trend: coordinator.ghostTrend)
                } else if state.isFreeDrive {
                    liveStat(title: "Ghost",
                             value: "—",
                             subtitle: "Free run, no route yet",
                             color: Theme.textSecondary,
                             spoken: "Ghost, free run, no route yet")
                } else {
                    liveStat(title: "Ghost",
                             value: "—",
                             subtitle: "First run, setting your ghost",
                             color: Theme.textSecondary,
                             spoken: "Ghost, first run, setting your ghost")
                }
            }
            .padding(12)
            .background(Theme.card.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            )
        }
    }

    private func liveStat(title: String, value: String, subtitle: String? = nil,
                          color: Color = Theme.textPrimary, spoken: String,
                          trend: LiveGhostGap.Trend? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(color)
                if let trend, trend != .steady {
                    Image(systemName: trend == .gaining ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(trend == .gaining ? Theme.good : Theme.behind)
                        .accessibilityHidden(true)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func ghostSpoken(_ delta: TimeInterval) -> String {
        let base = GhostDeltaStyle.spoken(delta)
        switch coordinator.ghostTrend {
        case .steady: return base
        case .gaining, .losing: return base + ", " + coordinator.ghostTrend.spoken
        }
    }

    private var stopButton: some View {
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
    }


    private var header: some View {
        HStack(spacing: 10) {
            GhostShape()
                .fill(Theme.accent)
                .frame(width: 24, height: 28)
                .accessibilityHidden(true)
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
                .controlSize(.large)
                .foregroundStyle(Theme.onAccent)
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

    // MARK: Track mode idle

    /// Track mode with no session running: pick a track (or set one up), see its best lap, start.
    @ViewBuilder
    private var trackIdleSection: some View {
        if tracks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Track mode")
                Text("Set up a track first: tap its start/finish line on a map, add up to 3 sector lines, and name it.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showingTrackEditor = true
                } label: {
                    Label("Set up a track", systemImage: ActivityMode.track.systemImage)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered)
                ModeStartButton(modeRaw: $modeRaw) { _ in showingTrackEditor = true }
            }
            .ghostCard()
        } else {
            RoutePickerBar(routes: tracks, selectedID: $selectedRouteID)
            if let track = route {
                trackIdleCard(track)
            }
        }
    }

    private func trackIdleCard(_ track: SavedRoute) -> some View {
        let sessions = track.drives(for: .track)
        let best = ModeFiltering.bestTrackLap(sessions)?.lap.duration
        let sectorCount = track.trackLayout?.sectorCount ?? 1
        let allLaps = ModeFiltering.trackLaps(sessions).map(\.lap)
        let theoretical = sectorCount > 1 ? LapStats.theoreticalBest(allLaps, sectorCount: sectorCount) : nil
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Ready")
            if let best {
                Text("Best lap \(LapFormat.time(best))")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.good)
                if let theoretical {
                    Text("Theoretical best \(LapFormat.time(theoretical)) (best sectors)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                Text("No laps yet. Laps start at the start/finish line; your fastest is the one to beat.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ModeStartButton(modeRaw: $modeRaw) { chosen in
                coordinator.requestPermissions()
                coordinator.startDrive(route: track, auto: false, mode: chosen)
            }
            Toggle("Speak each lap and the gap to best", isOn: $speakLaps)
                .font(.subheadline)
                .tint(Theme.accent)
            HStack(spacing: 12) {
                Button("New track") { showingTrackEditor = true }
                Spacer()
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)
            Text("Markers and police warnings are off in track mode.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .ghostCard()
    }

    private func idleCard(_ route: SavedRoute) -> some View {
        let mode = selectedMode
        let engine = PredictionEngine(drives: route.records(for: mode))
        let prediction = engine.predictDuration(departingAt: now)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Ready")
            if let prediction {
                Text("If you leave now it usually takes \(TimeUtils.durationString(prediction.duration)).")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let best = route.stats(for: mode)?.best {
                    Text("Your ghost: \(TimeUtils.durationString(best))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ghost)
                }
            } else {
                Text("No \(mode.noun(count: 2)) yet. Start one to set your first ghost.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            ModeStartButton(modeRaw: $modeRaw) { chosen in
                coordinator.requestPermissions()
                coordinator.startDrive(route: route, auto: false, mode: chosen)
            }
            if route.autoDetect {
                Text("Auto-detect is on: timing starts when you leave \(route.startLabel.isEmpty ? "the start area" : route.startLabel), as long as Ghost Lap is open.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .ghostCard()
    }

    /// Pins for the live map: saved start and destination (whole drive), checkpoints,
    /// segment ends, and this phone's police reports along the route. Police red is only
    /// used for police markers. No SwiftData work is done in the location callback.
    private func liveMapPins(route: SavedRoute?, driveStartedAt: Date) -> [LiveMapPin] {
        let path = (route != nil && usualPathRouteID == route?.id) ? usualPathCache : []
        let checkpoints = (route?.checkpoints ?? []).map {
            LiveMapPins.Checkpoint(id: $0.id, name: $0.name, point: $0.geo)
        }
        let routeID = route?.id
        let segs = segments.compactMap { seg -> LiveMapPins.Segment? in
            if let routeID, let source = seg.sourceRouteID, source != routeID { return nil }
            return LiveMapPins.Segment(id: seg.id, name: seg.name, start: seg.start, end: seg.end)
        }
        let reports = sightings.map {
            LiveMapPins.Report(id: $0.id, point: $0.location, timestamp: $0.timestamp,
                               tag: $0.markerTag, isPinned: $0.isPinned)
        }
        return LiveMapPins.build(start: route?.start,
                                 end: route?.end,
                                 checkpoints: checkpoints,
                                 segments: segs,
                                 reports: reports,
                                 patterns: coordinator.cachedPatterns,
                                 driveStartedAt: driveStartedAt,
                                 usualPath: path)
    }

    /// Same tints as the summary start flag / finish pin. Route pins only; user markers are
    /// drawn by `LiveMarkerPinView`. Police red is used only for a Police-tag marker.
    private static func livePinTint(_ pin: LiveMapPin) -> Color {
        let rgb = pin.tintRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b).opacity(pin.opacity)
    }

    /// Updates `moving` from the latest fix, only while a drive is in progress.
    private func refreshMoving() {
        let value = coordinator.active != nil && coordinator.isMovingNow
        if value != moving { moving = value }
    }

    /// Discard lives in a small menu away from Stop, needs a confirmation, and is disabled while the car is moving.
    /// `moving` is refreshed every 2 s by a timer outside the menu (a `Menu` rebuilt by a TimelineView could close while open).
    private var mapOrientation: MapOrientation { MapOrientation(headingUp: mapHeadingUp) }

    /// North-up / heading-up toggle for the live map (persisted). 44 pt target, same look as the More button.
    private var orientationButton: some View {
        Button {
            mapHeadingUp.toggle()
            lastCourseHeading = nil
            updateLiveCamera()
        } label: {
            Image(systemName: mapOrientation.systemImage)
                .font(.title3)
                .foregroundStyle(mapOrientation.isHeadingUp ? Theme.accent : Theme.textPrimary)
                .frame(minWidth: 44, minHeight: 44)
                .background(Theme.card.opacity(0.94), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mapOrientation.accessibilityLabel)
        .accessibilityHint(mapOrientation.accessibilityHint)
    }

    /// Points the live map camera per `LiveMapCamera.choose`: north-up follows the user, heading-up turns with the
    /// compass, or (no compass) with the GPS course of the newest fix.
    private func updateLiveCamera() {
        let loc = coordinator.lastLocation
        let choice = LiveMapCamera.choose(mapOrientation,
                                          headingAvailable: CLLocationManager.headingAvailable(),
                                          location: loc.map { GeoPoint($0.coordinate) },
                                          course: loc?.course, courseAccuracy: loc?.courseAccuracy, speed: loc?.speed,
                                          previousHeading: lastCourseHeading,
                                          onFoot: sessionMode.isOnFoot)
        switch choice {
        case .followUser(let followsHeading):
            driveCamera = .userLocation(followsHeading: followsHeading, fallback: .automatic)
        case .course(let center, let heading, let distance):
            lastCourseHeading = heading
            driveCamera = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude,
                                                                                     longitude: center.longitude),
                                            distance: distance, heading: heading, pitch: 0))
        }
    }

    private var discardMenu: some View {
        Menu {
            Button("Discard drive...", role: .destructive) { confirmDiscard = true }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 44, minHeight: 44)
                .background(Theme.card.opacity(0.94), in: Circle())
        }
        .accessibilityLabel("More")
        .disabled(moving)
    }

    private func deltaColor(_ delta: TimeInterval) -> Color {
        switch GhostDeltaStyle.state(delta) {
        case .ahead: return Theme.good
        case .even: return Theme.textPrimary
        case .behind: return Theme.behind
        }
    }

    private func warningCard(_ warning: PatternWarning) -> some View {
        let analyzer = SightingAnalyzer()
        let tag = warning.pattern.tag
        return VStack(alignment: .leading, spacing: 6) {
            Label(WarningCue.headline(distanceMeters: warning.distanceMeters, tag: tag),
                  systemImage: tag.systemImage)
                .font(.headline)
                .foregroundStyle(tag.color)
            // Two short lines while driving. The "based only on your own markers" note lives on the Markers tab.
            Text(analyzer.shortSummary(for: warning.pattern))
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
        }
        .ghostCard(tint: tag.color.opacity(0.6))
    }

    private var reportButton: some View {
        let tag = defaultTag
        let fill = tag == .police ? Theme.reportFill : tag.color
        return Button {
            // One tap drops immediately at the current spot with the last-used tag (Police if none).
            // The snackbar can change the tag or Undo. No modal on the drive screen.
            showingCustomField = false
            customDraft = ""
            coordinator.dropMarker(tag: nil)
        } label: {
            // Compact on purpose (about 68 pt tall): this is pinned on every Drive screen, so Stop stays above the fold.
            HStack(spacing: 14) {
                Image(systemName: tag.systemImage)
                    .font(.system(size: 30))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drop a marker")
                        .font(.title3.weight(.bold))
                    Text(tag.displayName)
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(tag == .police ? Theme.onAccent : tag.onColor)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 68)
            // Larger accessibility text sizes would make the pinned area eat the screen: cap it here.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .background(
                fill,
                in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.isAuthorized)
        .opacity(coordinator.isAuthorized ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Drop a marker, \(tag.displayName)")
        .accessibilityHint(coordinator.isAuthorized
                           ? "Drops a marker at your current spot. You can change the tag or undo for a few seconds."
                           : "Location is off. Allow location first.")
    }

    /// Bottom snackbar above the drop button: Undo, tag chips, and why nothing was logged.
    /// Stays in the existing safe-area inset (already above the tab bar). No modal.
    private func reportSnackbar(_ notice: ReportNotice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if notice.canUndo {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MarkerTag.presets, id: \.storageRaw) { tag in
                            tagChip(tag, selected: notice.tag == tag)
                        }
                        tagChip(.custom(customDraft.isEmpty ? "Custom" : MarkerTag.sanitizeLabel(customDraft)),
                                selected: notice.tag?.isCustom == true,
                                title: "Custom")
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                if showingCustomField {
                    HStack(spacing: 8) {
                        TextField("Custom label", text: $customDraft)
                            .textFieldStyle(.plain)
                            .foregroundStyle(Theme.textPrimary)
                            .submitLabel(.done)
                            .onSubmit { applyCustomTag() }
                            .accessibilityLabel("Custom marker label")
                        Button("Set") { applyCustomTag() }
                            .font(.headline)
                            .frame(minHeight: 44)
                            .disabled(customDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                }
            }
            HStack(spacing: 12) {
                Text(notice.message)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if notice.canUndo {
                    Button {
                        coordinator.undoLastReport()
                        showingCustomField = false
                    } label: {
                        Text("Undo")
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 20)
                            .frame(minHeight: 60)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Theme.onAccent)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .stroke((notice.tag ?? defaultTag).color.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .contain)
        // Cancellable timer: a new notice restarts it, so a second drop cannot hide its own snackbar early.
        .task(id: notice.id) {
            guard let seconds = notice.visibleSeconds else { return }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { return }
            showingCustomField = false
            coordinator.clearReportNotice(id: notice.id)
        }
    }

    private func tagChip(_ tag: MarkerTag, selected: Bool, title: String? = nil) -> some View {
        let label = title ?? tag.displayName
        return Button {
            if title == "Custom" {
                showingCustomField = true
                if let current = coordinator.reportNotice?.tag, current.isCustom {
                    customDraft = current.displayName
                }
            } else {
                showingCustomField = false
                coordinator.retagLastMarker(tag)
            }
        } label: {
            Label(label, systemImage: tag.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? tag.onColor : Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(selected ? tag.color : Theme.background,
                            in: Capsule())
                .overlay(Capsule().stroke(tag.color.opacity(selected ? 0 : 0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(title == "Custom" ? "Type a custom label for this marker." : "Change the tag of the marker just dropped.")
    }

    private func applyCustomTag() {
        let label = MarkerTag.sanitizeLabel(customDraft)
        coordinator.retagLastMarker(.custom(label))
        customDraft = label
        showingCustomField = false
    }
}

/// A user marker on the live Drive map: a tag-colored glyph (faded for a recent one-off)
/// with an optional capsule above it ("Today", "1d ago", "2d ago", or a pattern count "3×").
/// The map ignores touches, so this view is display-only.
private struct LiveMarkerPinView: View {
    let pin: LiveMapPin

    var body: some View {
        VStack(spacing: 3) {
            if let caption = pin.caption {
                Text(caption)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(red: 0.04, green: 0.06, blue: 0.08).opacity(0.9)))
                    .overlay(Capsule().stroke(tint.opacity(0.8), lineWidth: 1))
            }
            Image(systemName: pin.systemImage)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(tint))
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                .opacity(pin.opacity)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pin.accessibilityText ?? pin.title)
    }

    private var tint: Color {
        let rgb = pin.tintRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}
