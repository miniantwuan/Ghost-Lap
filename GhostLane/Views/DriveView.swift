import SwiftUI
import SwiftData
import CoreLocation
import UIKit
import MapKit

/// Home tab: start/stop a drive, see the live ghost delta, and drop a marker with one tap.
struct DriveView: View {
    @Environment(DriveCoordinator.self) private var coordinator
    @Environment(\.rootTabIsActive) private var rootTabIsActive
    @Environment(\.rootTab) private var rootTab
    @Query(sort: \SavedRoute.createdAt) private var routes: [SavedRoute]
    @Query(sort: \PoliceSighting.timestamp, order: .reverse) private var sightings: [PoliceSighting]
    @Query(sort: \SavedSegment.createdAt) private var segments: [SavedSegment]
    @AppStorage("selectedRouteID") private var selectedRouteID: String = ""
    @State private var confirmDiscard = false
    @State private var showingNewRoute = false
    @State private var showingTrackEditor = false
    @AppStorage(TrackPreferences.speakLapsKey) private var speakLaps = true
    @State private var now = Date()
    @State private var driveCamera: MapCameraPosition = .userLocation(followsHeading: false, fallback: .automatic)
    /// North-up (default) or heading-up for the live map (`MapOrientation`, persisted).
    /// Saved choice (the existing bool key). Only the orientation button writes it; recentering never does.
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
    /// App-wide mode (Drive / Walk/Run / Track). Shared with Plan, History, Routes and the center tab.
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""
    /// The free-drive chip is selected (the card below is the free-drive ready state, not a route).
    @State private var freeSelected = false
    private let movingClock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var defaultTag: MarkerTag {
        MarkerTag.resolve(tagRaw: lastTagRaw.isEmpty ? nil : lastTagRaw,
                          customLabel: lastCustomLabel.isEmpty ? nil : lastCustomLabel)
    }

    private var route: SavedRoute? {
        modeRoutes.selected(selectedRouteID)
    }

    private var appMode: AppMode {
        AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey))
    }
    private var selectedMode: ActivityMode { appMode.activity }
    /// Routes that belong to the current app mode (`RouteOwnership`).
    private var modeRoutes: [SavedRoute] { routes.filter { $0.isVisible(in: appMode) } }

    /// The run in progress decides; idle, the selected mode.
    private var sessionMode: ActivityMode { coordinator.active?.mode ?? selectedMode }

    /// Drop a marker is only on the Drive tab, during an active Drive-mode session (a route drive or a free
    /// drive alike). It is judged from the running session itself, not the idle mode.
    private var showsReportButton: Bool {
        MarkerDropVisibility.showsButton(session: coordinator.active, tab: rootTab)
    }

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
            // The inline nav bar reserved ~44 pt around a one-word title. Hide it and use a compact title row
            // in its place so the map and the cards start higher (rule 6.17).
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                compactTitle
            }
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
            .onAppear {
                refreshMoving()
                if modeRoutes.isEmpty { freeSelected = true }
            }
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
            // Drop a marker and Stop are laid out inside `drivingScreen` (one stack above the tab band, same width
            // as the pill), so they cannot be lost to an inset that does not propagate. Only a track session,
            // which has no marker button, keeps a notice inset.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                trackNoticeInset
            }
            .onChange(of: coordinator.reportNotice) { _, notice in
                announce(notice)
            }
            .onChange(of: modeRaw) {
                coordinator.selectedModeChanged()
                if modeRoutes.isEmpty { freeSelected = true }
            }
        }
    }

    /// Compact "Drive" title: small type and 2 pt of padding instead of a 44 pt navigation bar.
    private var compactTitle: some View {
        Text("Drive")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DriveControlMetrics.titleVerticalPadding)
            .background(Theme.background)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var trackNoticeInset: some View {
        if let notice = coordinator.reportNotice, coordinator.active?.mode.isTrack == true, rootTab == .drive {
            reportSnackbar(notice)
                .padding(.horizontal, ModeTabBarMetrics.sideMargin)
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

    /// The Allow-location and issue cards. A `-uitest-demo` run (DEBUG only) never shows them, so screenshots do
    /// not depend on the simulator's location grant.
    private var showsLocationCards: Bool {
        #if DEBUG
        return !UITestLaunch.isUITest
        #else
        return true
        #endif
    }

    /// Drop a marker needs location, except in a `-uitest-demo` run (DEBUG only), where the screenshot shows it at full
    /// strength even if the simulator grant failed.
    private var markerButtonEnabled: Bool { coordinator.isAuthorized || !showsLocationCards }

    private var idleScroll: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                header
                Text(LocationAccessPolicy.openAppNote)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsLocationCards {
                    if !coordinator.isAuthorized {
                        permissionCard
                    }
                    ForEach(coordinator.issues, id: \.self) { issue in
                        issueCard(issue)
                    }
                }
                RoutePickerBar(routes: modeRoutes, selectedID: $selectedRouteID,
                               freeTitle: appMode.freeTitle, isFreeSelected: freeSelected,
                               onSelectFree: { freeSelected = true },
                               onSelectRoute: { freeSelected = false })
                if freeSelected || modeRoutes.isEmpty {
                    freeIdleCard
                } else if let route {
                    if appMode == .track { trackIdleCard(route) } else { idleCard(route) }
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
        .tabRootScrollMargin()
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
            .accessibilityIdentifier(AccessibilityID.liveMap)
            .allowsHitTesting(false)
            #if DEBUG
            .modifier(LiveMapAttributionExperimentModifier(
                height: CGFloat(DriveControlMetrics.controlsHeight(markerVisible: showsReportButton,
                                                                   bottomPadding: stackBottomPadding))))
            #endif
            // Full bleed: the map runs down to the top of the tab band, behind Drop a marker and Stop (the stack has
            // no background). Only the map ignores the bottom container safe area (the stack's inset below). MapKit
            // draws the Apple Maps logo and Legal link at the map's bottom edge; Stop ends
            // `DriveControlMetrics.attributionClearance` above the band so they stay visible (Apple requirement).
            // (08413a1's .safeAreaPadding on the Map lifted them but shrank the map's frame by the same amount.)
            .ignoresSafeArea(.container, edges: .bottom)

            VStack(spacing: 0) {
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
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                Spacer(minLength: 0)
            }
        }
        // Drop a marker above Stop, both the width of the tab pill (same side margins), as a bottom safe-area inset
        // of the live screen with NO background: the cards stay above it and the full-bleed map shows behind it.
        // The tab root's frame ends at the top of the band (RootView VStack), so the stack ends at the band and can
        // never sit on or behind the pill. No offsets or spacer math.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            driveBottomStack
        }
        .onAppear {
            updateLiveCamera()
            // Decode the ghost path once, when the drive screen appears, not on every location tick.
            if let route {
                usualPathCache = route.ghostDrive(for: state.mode)?.breadcrumbs.map(\.geo) ?? []
                usualPathRouteID = route.id
            }
        }
        .onChange(of: rootTabIsActive) { _, active in
            if active { updateLiveCamera() }
        }
        .onChange(of: coordinator.lastLocation?.timestamp) {
            // North-up re-applies its heading-0 camera on every fix, and the no-compass heading-up camera is moved
            // by hand; the compass heading-up `.userLocation` camera follows on its own.
            if LiveMapCamera.reappliesOnFix(mapOrientation, headingAvailable: CLLocationManager.headingAvailable()) {
                updateLiveCamera()
            }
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
                .stroke(Theme.cardStroke, lineWidth: Theme.cardStrokeWidth)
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
                    .stroke(Theme.cardStroke, lineWidth: Theme.cardStrokeWidth)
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

    /// Marker 56 + gap 8 + Stop 56 (`DriveControlMetrics.bottomStackHeight`), with the pill's side margins.
    private var driveBottomStack: some View {
        VStack(spacing: CGFloat(DriveControlMetrics.stackSpacing)) {
            if let notice = coordinator.reportNotice, rootTab == .drive {
                reportSnackbar(notice)
            }
            if showsReportButton {
                reportButton
            }
            stopButton
        }
        .padding(.horizontal, ModeTabBarMetrics.sideMargin)
        .padding(.top, CGFloat(DriveControlMetrics.stackSpacing))
        .padding(.bottom, CGFloat(stackBottomPadding))
        .frame(maxWidth: .infinity)
    }

    /// Room under Stop for the map's attribution (`DriveControlMetrics.attributionClearance`); the DEBUG M1 experiment
    /// moves the attribution with content margins instead and keeps the normal 8 pt.
    private var stackBottomPadding: Double {
        #if DEBUG
        if UITestLaunch.mapVariantNow == .contentMargins {
            return DriveControlMetrics.stackBottomPadding(attributionBelowStop: false)
        }
        #endif
        return DriveControlMetrics.stackBottomPadding(attributionBelowStop: true)
    }

    /// Normal-height Stop (56 pt) as wide as the tab pill: the parent stack has the pill's side margins.
    /// (`.borderedProminent` + `.large` + minHeight 72 rendered about 120 pt tall.)
    private var stopButton: some View {
        Button {
            coordinator.requestStop()
        } label: {
            Label("Stop", systemImage: "stop.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(DriveControlMetrics.stopHeight))
                .background(Theme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityLabel("Stop")
        .accessibilityIdentifier(AccessibilityID.driveStopButton)
    }

    /// Same big Start button the route cards use, with no mode menu (the center tab picks the mode).
    private func startButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: appMode.systemImage)
                .font(.headline)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(AccessibilityID.driveStartButton)
    }

    /// Ready card when the Free chip is selected (or there are no routes in this mode).
    private var freeIdleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Ready")
            Text("No route. When you stop, it's filed under a matching route or saved as a new one.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            startButton("Start \(appMode.noun(count: 1))") {
                coordinator.requestPermissions()
                coordinator.startFreeDrive(mode: selectedMode)
            }
            if appMode == .track {
                Button("Set up a track") { showingTrackEditor = true }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            } else {
                Button("Add a route") { showingNewRoute = true }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .ghostCard()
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
            startButton("Start session") {
                coordinator.requestPermissions()
                coordinator.startDrive(route: track, auto: false, mode: selectedMode)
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
                Text("No \(appMode.noun(count: 2)) yet. Start one to set your first ghost.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            startButton("Start \(appMode.noun(count: 1))") {
                coordinator.requestPermissions()
                coordinator.startDrive(route: route, auto: false, mode: selectedMode)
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

    /// North-up / heading-up toggle for the live map (persisted). Both keep the map centered on you. 44 pt
    /// target and the same circle and stroke as the More button and the stats card.
    private var orientationButton: some View {
        Button {
            mapHeadingUp = mapOrientation.toggled.isHeadingUp
            lastCourseHeading = nil
            updateLiveCamera()
        } label: {
            Image(systemName: mapOrientation.systemImage)
                .font(.title3)
                .foregroundStyle(mapOrientation.isHeadingUp ? Theme.accent : Theme.textPrimary)
                .mapRoundButtonChrome()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mapOrientation.accessibilityLabel)
        .accessibilityHint(mapOrientation.accessibilityHint)
    }

    /// Points the live map camera per `LiveMapCamera.choose`: north-up follows the user, heading-up turns with the
    /// compass, or (no compass) with the GPS course of the newest fix.
    private func updateLiveCamera() {
        // The Drive tab stays mounted when hidden; skip camera work until it is visible again.
        guard rootTabIsActive else { return }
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
        case .north(let center, let distance):
            // Heading 0 on the user, every time: a recenter re-applies north-up, it never drops to a free camera.
            lastCourseHeading = nil
            driveCamera = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude,
                                                                                     longitude: center.longitude),
                                            distance: distance, heading: 0, pitch: 0))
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
                .mapRoundButtonChrome()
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
            // 56 pt tall (`DriveControlMetrics.markerHeight`): shown only during a drive, above Stop, at the
            // pill's width, so Stop stays above the fold and the two never overlap.
            HStack(spacing: 14) {
                Image(systemName: tag.systemImage)
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drop a marker")
                        .font(.headline.weight(.bold))
                    Text(tag.displayName)
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(tag == .police ? Theme.onAccent : tag.onColor)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(DriveControlMetrics.markerHeight))
            // Larger accessibility text sizes would make the pinned area eat the screen: cap it here.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .background(
                fill,
                in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!markerButtonEnabled)
        .opacity(markerButtonEnabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.dropMarkerButton)
        .accessibilityLabel("Drop a marker, \(tag.displayName)")
        .accessibilityHint(markerButtonEnabled
                           ? "Drops a marker at your current spot. You can change the tag or undo for a few seconds."
                           : "Location is off. Allow location first.")
    }

    /// Bottom snackbar above the drop button: Undo, tag chips, and why nothing was logged.
    /// Stays in the Drive inset, which is lifted above the floating pill. No modal.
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

#if DEBUG
/// DEBUG `-uitest-map-variant M1`: content margins on the full-bleed live map, to see whether MapKit for SwiftUI moves
/// its logo and Legal link with them. No effect in the shipped layout.
private struct LiveMapAttributionExperimentModifier: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        if UITestLaunch.mapVariantNow == .contentMargins {
            content.contentMargins(.bottom, height, for: .automatic)
        } else {
            content
        }
    }
}
#endif
