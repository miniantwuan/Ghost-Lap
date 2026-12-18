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
    @State private var showingWalkLapEditor = false
    @State private var walkLapEditorRoute: SavedRoute?
    @AppStorage(TrackPreferences.speakLapsKey) private var speakLaps = TrackPreferences.speakLapsDefault
    @State private var now = Date()
    /// The path the Follow camera moves along between GPS fixes; nil outside Follow (`LiveMapCamera.FollowMotion`).
    @State private var followMotion: LiveMapCamera.FollowMotion?
    /// Last Follow frame written and whether the driver is touching the map (not observed, so no redraws).
    @State private var followFrames = FollowFrameBox()
    @State private var driveCamera: MapCameraPosition = .userLocation(followsHeading: false, fallback: .automatic)
    /// The live map's current camera distance, so a north/heading toggle keeps the same zoom.
    @State private var lastCameraDistance: Double?
    /// The Settings default for the live map: North up (false) or Follow (true). Only Settings writes it.
    @AppStorage(MapOrientation.storageKey) private var defaultHeadingUp = false
    /// The map button's pick for this session, if any. Cleared when a session starts or ends and when the
    /// Settings default changes, so every session starts in the Settings mode.
    @State private var sessionOrientation: MapOrientation?
    /// The Follow camera's last heading (direction of travel), kept while stopped so the map does not spin.
    @State private var lastCourseHeading: Double?
    /// A user pan pauses vehicle follow until the orientation button is tapped or a new session starts.
    @State private var followPaused = false
    /// True after a programmatic camera write; the next `onMapCameraChange` must not count as a pan.
    @State private var programmaticCamera = false
    /// Last programmatic camera event (the write, or a later `.continuous` frame of that
    /// animation). Stored off the SwiftUI @State graph so animation frames do not refresh
    /// the view. The watchdog fires 1.5 s after this last event if `.onEnd` never arrives (C4).
    @State private var programmaticWriteClock = ProgrammaticCameraWriteClock()
    /// Counts programmatic writes. Keys the single-shot watchdog task so each write starts one
    /// sleep loop that ends by itself (see `ProgrammaticCameraWatchdog`); nothing polls.
    @State private var programmaticWriteSerial = 0
    /// Ignore "far from the vehicle" until the first programmatic camera has been applied, so the
    /// default wide camera does not pause follow at session start.
    @State private var followArmed = false
    /// Switching to North Up first writes a heading-0 camera so leftover Follow rotation is cleared.
    @State private var northUpNeedsHeadingReset = false
    /// After the heading-0 reset, apply `userLocation(followsHeading: false)` on the next camera callback.
    @State private var pendingNorthUpFollow = false
    /// Last recorded camera center, used to notice when the vehicle has driven off-screen.
    @State private var lastCameraCenter: GeoPoint?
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

    /// The route on screen that should auto start instantly: the picked route with auto-detect on, not Free.
    private var quickStartRouteID: UUID? {
        guard !freeSelected, let route, route.autoDetect else { return nil }
        return route.id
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
            .ghostChrome(title: appMode.title)
            // Same inline navigation bar and Settings gear as History, Plan, Markers and Routes. The map and the
            // HUD sit in the content area below the bar (the bar is not hidden, and there is no custom title row),
            // so the live stats card and the idle cards cannot cover the gear or the title.
            .settingsGearToolbar()
            .confirmationDialog(SessionNoun.endThis(sessionMode),
                                isPresented: Binding(get: { coordinator.stopConfirmPending && coordinator.active != nil },
                                                     set: { if !$0 { coordinator.stopConfirmPending = false } }),
                                titleVisibility: .visible) {
                // Stop while moving: a quick confirm so a bump cannot end the run. No destructive (red) role.
                Button(SessionNoun.end(sessionMode)) { coordinator.requestStop(confirmed: true) }
                Button(SessionNoun.keepGoing(sessionMode), role: .cancel) { coordinator.stopConfirmPending = false }
            }
            .sheet(isPresented: $showingNewRoute) {
                RouteEditorView(route: nil)
            }
            .sheet(isPresented: $showingTrackEditor) {
                TrackEditorView(route: nil) { saved in
                    selectedRouteID = saved.id.uuidString
                }
            }
            .sheet(isPresented: $showingWalkLapEditor) {
                WalkLapEditorView(route: walkLapEditorRoute)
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
            // The picked route starts the moment you cross its start line (not after 100 more meters).
            .onChange(of: quickStartRouteID, initial: true) { _, id in
                coordinator.setQuickStartRoute(id)
            }
            .onChange(of: coordinator.active == nil) { _, ended in
                if ended {
                    refreshMoving()
                    // Session ended: drop follow-pause and the button's pick, and return the map to the idle
                    // follow camera in the Settings default (heading 0 if that is North up).
                    sessionOrientation = nil
                    followPaused = false
                    followArmed = false
                    followMotion = nil
                    followFrames.reset()
                    northUpNeedsHeadingReset = !mapOrientation.isHeadingUp
                    pendingNorthUpFollow = false
                    updateLiveCamera()
                } else {
                    // Manual or auto-start: resume tracking the vehicle in the selected F/N mode.
                    // Every session starts in the Settings default.
                    sessionOrientation = nil
                    lastCourseHeading = nil
                    followPaused = false
                    followArmed = false
                    followMotion = nil
                    followFrames.reset()
                    northUpNeedsHeadingReset = !mapOrientation.isHeadingUp
                    pendingNorthUpFollow = false
                    updateLiveCamera()
                }
            }
            // A new default in Settings applies right away, also mid-session.
            .onChange(of: defaultHeadingUp) { _, _ in
                switchMap(to: MapOrientation(headingUp: defaultHeadingUp), sessionChoice: nil)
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
        let sessionLayout: TrackLayout? = {
            if let track = route?.trackLayout, track.isCircuit { return track }
            if let walk = state.walkLapLayout ?? route?.walkLapLayout, !walk.isCircuit { return walk }
            return nil
        }()
        let pins = liveMapPins(route: route, driveStartedAt: state.startedAt,
                               pathStart: state.points.first?.geo, layout: sessionLayout)
        let routePins = pins.filter { !$0.kind.isMarker }
        let markerPins = pins.filter { $0.kind.isMarker }
        return ZStack(alignment: .top) {
            Map(position: $driveCamera, interactionModes: [.pan, .zoom]) {
                UserAnnotation()
                if state.drawnPath.count > 1 {
                    MapPolyline(coordinates: state.drawnPath.coordinates)
                        .stroke(Theme.accent, lineWidth: 6)
                }
                if let line = state.walkLapLayout?.startFinish {
                    MapPolyline(coordinates: [line.a.coordinate, line.b.coordinate])
                        .stroke(Theme.ghost, lineWidth: 4)
                    Annotation("Lap line", coordinate: line.center.coordinate, anchor: .center) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.ghost, Theme.background)
                            .rotationEffect(.degrees(line.headingDegrees))
                            .accessibilityHidden(true)
                    }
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
            .accessibilityLabel(SessionNoun.liveMap(sessionMode))
            .accessibilityIdentifier(AccessibilityID.liveMap)
            // Pan and zoom are on so the driver can look around; rotation is off (the F/N button
            // owns heading). A user pan pauses follow until that button is tapped.
            .onMapCameraChange(frequency: .continuous) { context in
                // Only record a meaningful zoom/center change. A following userLocation camera
                // jitters every frame; writing @State each time keeps the view (and any presented
                // sheet) invalidating. Do not pause or clear the programmatic flag here: an
                // animated recenter sends many continuous callbacks (C1), and a mid-drag write
                // would fight the finger (C2).
                // C4: bump the watchdog clock without writing @State on every frame, so a
                // camera animation longer than 1.5 s is not cleared early. The deadline is
                // 1.5 s after the last programmatic callback (or the original write).
                if LiveMapCamera.shouldBumpProgrammaticWatchdog(programmatic: programmaticCamera) {
                    programmaticWriteClock.watchdog.noteFrame(at: Date())
                }
                let distance = context.camera.distance
                let center = GeoPoint(latitude: context.camera.centerCoordinate.latitude,
                                      longitude: context.camera.centerCoordinate.longitude)
                // Follow moves the camera every frame, so a camera that is not the last frame written is the
                // driver's finger: stop writing frames until the gesture ends.
                if followMotion != nil, !followFrames.userInteracting,
                   LiveMapCamera.followFrameLooksLikeUser(written: followFrames.lastCenter,
                                                          writtenDistance: followFrames.lastDistance,
                                                          seen: center, seenDistance: distance) {
                    followFrames.userInteracting = true
                }
                if LiveMapCamera.shouldRecordDistance(previous: lastCameraDistance, new: distance) {
                    lastCameraDistance = distance
                }
                if LiveMapCamera.shouldRecordCenter(previous: lastCameraCenter, new: center) {
                    lastCameraCenter = center
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                recordLiveCamera(from: context)
                let wasProgrammatic = programmaticCamera
                programmaticCamera = false
                programmaticWriteClock.watchdog.clear()
                // A gesture during Follow frames: the frames also set the programmatic flag, so decide by the finger.
                let userMoved = followFrames.userInteracting
                followFrames.userInteracting = false
                if wasProgrammatic, !userMoved {
                    followArmed = true
                    // Wait until the heading-0 camera has settled before handing off to
                    // userLocation follow (C3).
                    if pendingNorthUpFollow {
                        pendingNorthUpFollow = false
                        updateLiveCamera()
                    }
                    return
                }
                guard followArmed, coordinator.active != nil, !followPaused else { return }
                let center = GeoPoint(latitude: context.camera.centerCoordinate.latitude,
                                      longitude: context.camera.centerCoordinate.longitude)
                let vehicle = coordinator.lastLocation.map { GeoPoint($0.coordinate) }
                // MapKit also ends a change each time its own follow moves the map: only a change the
                // user made (`positionedByUser`) may pause or resume follow.
                switch LiveMapCamera.outcomeOfEndedChange(positionedByUser: driveCamera.positionedByUser || userMoved,
                                                          cameraCenter: center, vehicle: vehicle) {
                case .ignore:
                    return
                case .pauseFollow:
                    // Freeze only when the gesture ends, so MapKit's userLocation follow does
                    // not pull the map back. Goes through applyDriveCamera, the only writer.
                    applyPausedFollow(from: context)
                    AccessibilityNotification.Announcement(MapOrientation.followPausedAnnouncement).post()
                    followPaused = true
                case .resumeFollow:
                    // A zoom or a small nudge near the car: MapKit stopped following, so follow
                    // again at the new zoom (recorded above) instead of leaving a still map.
                    updateLiveCamera()
                }
            }
            // Full bleed: the map's frame runs down to the top of the tab band, behind the corner buttons (no
            // background). Only the map ignores the bottom container safe area (the buttons' inset below). No
            // content margins: MapKit keeps the Apple Maps logo and Legal link at its default bottom-left, and the
            // buttons sit in the bottom-right corner, clear of them.
            .ignoresSafeArea(.container, edges: .bottom)

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        if state.waitingForStart {
                            waitingCard
                        } else if state.mode.isOnFoot, coordinator.trackStatus != nil {
                            walkLapStats(state)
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
                    // The stats card stretches to the height of the button column (and the column stays at its
                    // own size), so the card's top and bottom line up with the More and map buttons whatever the
                    // Ghost stat shows. Without this the card's height followed its text: with a one-line Ghost
                    // caption ("behind ghost") the card was shorter than the two 44 pt buttons and they stuck
                    // out below it.
                    .fixedSize(horizontal: false, vertical: true)
                    ForEach(coordinator.issues, id: \.self) { issue in
                        issueCard(issue)
                    }
                    ForEach(coordinator.warnings) { warning in
                        warningCard(warning)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                // `.contain` keeps this a container: without it the identifier below is applied to
                // every child and replaces the orientation button's own identifier (test17).
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AccessibilityID.driveHUD)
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
        // Follow: move the camera about 30 times a second along `followMotion`, so the map turns and moves with
        // the car like North up instead of stepping once per GPS fix.
        .task(id: followFramesRunning) {
            guard followFramesRunning else { return }
            while !Task.isCancelled {
                stepFollowCamera(at: Date())
                try? await Task.sleep(nanoseconds: UInt64(LiveMapCamera.followFrameSeconds * 1_000_000_000))
            }
        }
        .onChange(of: coordinator.lastLocation?.timestamp) {
            // A no-op programmatic write may never get `.onEnd`; clear stale flags first (C4).
            clearStaleProgrammaticCameraIfNeeded()
            // The Follow camera (direction of travel) is moved by hand on every fix. North-up
            // uses `userLocation`, and is only re-applied if the vehicle has left the camera
            // (auto-start used to leave the camera at the start point) or a heading-0 reset
            // is pending. A user pan sets followPaused and stops these updates until the
            // map button is tapped or the next session starts.
            let vehicle = coordinator.lastLocation.map { GeoPoint($0.coordinate) }
            if LiveMapCamera.shouldUpdateCamera(
                followPaused: followPaused,
                reappliesOnFix: LiveMapCamera.reappliesOnFix(
                    mapOrientation,
                    hasCourse: lastCourseHeading != nil || coordinator.lastLocation.flatMap {
                        LiveMapCamera.validCourse(course: $0.course, courseAccuracy: $0.courseAccuracy, speed: $0.speed)
                    } != nil),
                vehicleOffCamera: LiveMapCamera.vehicleOffCamera(center: lastCameraCenter, vehicle: vehicle),
                forceHeadingReset: northUpNeedsHeadingReset
            ) {
                updateLiveCamera()
            }
        }
        .task(id: programmaticWriteSerial) {
            // One sleep loop per programmatic write. It sleeps to the watchdog's deadline,
            // checks, and sleeps again only while a bumped deadline is still pending. It ends
            // as soon as the watchdog is inactive, and is bounded by the hard limit, so it
            // never polls or reschedules without a new write or frame.
            while !Task.isCancelled,
                  let delay = programmaticWriteClock.watchdog.nextCheckDelay(now: Date()) {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
                clearStaleProgrammaticCameraIfNeeded()
            }
        }
        .onChange(of: coordinator.ghostVoiceOver?.sequence) {
            if let text = coordinator.ghostVoiceOver?.text {
                AccessibilityNotification.Announcement(text).post()
            }
        }
        .confirmationDialog(SessionNoun.discardThis(sessionMode), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(SessionNoun.discard(sessionMode), role: .destructive) { coordinator.cancelDrive(byUser: true) }
            Button(SessionNoun.keepGoing(sessionMode), role: .cancel) {}
        } message: {
            Text("Nothing will be saved.")
        }
        .confirmationDialog(
            coordinator.stopOffer?.reason.offerTitle(for: sessionMode) ?? "",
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
            Button(SessionNoun.discard(sessionMode), role: .destructive) { coordinator.cancelDrive(byUser: true) }
            Button(SessionNoun.keepGoing(sessionMode), role: .cancel) {}
        } message: { offer in
            if let other = offer.moveTo {
                Text("It started and ended at \(other.name)'s start and destination, so it can be saved there as a normal run. Kept on this route, it is in History but never counts toward your ghost.")
            } else {
                Text("A run saved anyway is kept in History but never counts toward your ghost, average or predictions.")
            }
        }
    }

    /// A route run waits to leave the start circle; a Walk/Run on a lap line waits to reach it.
    private var waitingCaption: String {
        let state = coordinator.active
        return StartGate.waitingCaption(opensOnExit: StartGate.opensOnExit(
            isTrack: state?.mode.isTrack ?? false,
            onFootLapLine: (state?.mode.isOnFoot ?? false) && state?.walkLapLayout != nil))
    }

    private var waitingCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Waiting for start point")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(waitingCaption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: Theme.cardStrokeWidth)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Waiting for start point. \(waitingCaption)")
    }

    private func liveStats(_ state: ActiveDriveState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(state.startedAt))
            let foot = OnFootLive(state: state, elapsed: elapsed)
            // Top-aligned so ELAPSED, DISTANCE and GHOST sit on one line even when only Ghost has a caption.
            HStack(alignment: .top, spacing: 10) {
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
                             subtitle: "Free \(appMode.noun(count: 1)), no route yet",
                             color: Theme.textSecondary,
                             spoken: "Ghost, free \(appMode.noun(count: 1)), no route yet")
                } else {
                    liveStat(title: "Ghost",
                             value: "—",
                             subtitle: "First run, setting your ghost",
                             color: Theme.textSecondary,
                             spoken: "Ghost, first run, setting your ghost")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.card.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: Theme.cardStrokeWidth)
            )
        }
    }

    /// Compact Walk/Run lap HUD: count, current / last / best as time plus pace, and the gap to the best lap.
    /// Amber is behind, green is ahead (same as the drive ghost). Fits below the toolbar on a 6.1" screen.
    private func walkLapStats(_ state: ActiveDriveState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let status = coordinator.trackStatus
            let now = max(0, context.date.timeIntervalSince(state.startedAt))
            let current = status?.lapStart.map { now - $0 }
            let last = status?.lastLap
            let best = status?.bestLap
            let lastTime = last.map { LapFormat.time($0) }
            let bestTime = best.map { LapFormat.time($0) }
            let lastPace = last.flatMap { WalkLapFormat.pace(duration: $0, meters: status?.lastLapMeters ?? 0) }
            let bestPace = best.flatMap { WalkLapFormat.pace(duration: $0, meters: status?.bestLapMeters ?? 0) }
            let delta = status?.delta
            return VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    liveStat(title: "Lap",
                             value: "\(status?.completedLaps ?? 0)",
                             subtitle: current.map { "This lap \(LapFormat.time($0))" } ?? "Cross the line to start lap 1",
                             color: Theme.textPrimary,
                             spoken: "Laps completed, \(status?.completedLaps ?? 0)"
                                + (current.map { ", this lap \(LapFormat.spokenTime($0))" } ?? ", no lap in progress"))
                    liveStat(title: "Last",
                             value: lastTime ?? "—",
                             subtitle: lastPace,
                             color: Theme.textPrimary,
                             spoken: last.map { "Last lap, \(WalkLapFormat.spoken(duration: $0, meters: status?.lastLapMeters ?? 0))" } ?? "Last lap, none yet")
                    liveStat(title: "Best",
                             value: bestTime ?? "—",
                             subtitle: bestPace,
                             color: Theme.good,
                             spoken: best.map { "Best lap, \(WalkLapFormat.spoken(duration: $0, meters: status?.bestLapMeters ?? 0))" } ?? "Best lap, none yet")
                }
                if let delta {
                    liveStat(title: "Ghost",
                             value: TimeUtils.signedDeltaString(delta),
                             subtitle: GhostDeltaStyle.caption(delta),
                             color: deltaColor(delta),
                             spoken: ghostSpoken(delta))
                } else {
                    liveStat(title: "Ghost",
                             value: "—",
                             subtitle: best == nil ? "First timed lap sets your best" : "Gap after you start the next lap",
                             color: Theme.textSecondary,
                             spoken: "Ghost, no gap yet")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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

    /// The marker snackbar (full width) above two compact buttons in the bottom-right corner: Drop a marker, then
    /// Stop. Transparent over the map (no background), 8 pt above the band. The bottom-left stays free for the Apple
    /// Maps logo and Legal link.
    private var driveBottomStack: some View {
        VStack(alignment: .trailing, spacing: CGFloat(DriveControlMetrics.stackSpacing)) {
            if let notice = coordinator.reportNotice, rootTab == .drive {
                reportSnackbar(notice)
                    .padding(.leading, CGFloat(DriveControlMetrics.cornerInset))
            }
            HStack(spacing: CGFloat(DriveControlMetrics.stackSpacing)) {
                Spacer(minLength: 0)
                if showsReportButton {
                    reportButton
                }
                stopButton
            }
        }
        .padding(.trailing, CGFloat(DriveControlMetrics.cornerInset))
        .padding(.top, CGFloat(DriveControlMetrics.stackSpacing))
        .padding(.bottom, CGFloat(DriveControlMetrics.stackSpacing))
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Compact Stop: a capsule `DriveControlMetrics.controlSize` tall (above the 44 pt minimum), in the corner.
    private var stopButton: some View {
        Button {
            coordinator.requestStop()
        } label: {
            Label("Stop", systemImage: "stop.fill")
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 16)
                .frame(minWidth: CGFloat(DriveControlMetrics.stopMinWidth))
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
                if appMode == .onFoot {
                    walkLapLineButtons(route: nil)
                }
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
        .ghostCard(tint: Theme.behind.opacity(0.5))
    }

    private func issueCard(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ghostCard(tint: Theme.behind.opacity(0.5))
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
            if appMode == .onFoot {
                walkLapLineButtons(route: route)
            }
            if route.autoDetect {
                if coordinator.isAuthorized {
                    startCirclePreview(route)
                }
                Text("Auto-detect is on: timing starts when you leave \(route.startLabel.isEmpty ? "the start area" : route.startLabel), as long as Ghost Lap is open.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .ghostCard()
    }

    /// A small map of you and the start circle while auto-detect waits, so you can see when
    /// you're in it and when timing will start. It follows each new fix; it doesn't take touches.
    @ViewBuilder
    private func startCirclePreview(_ route: SavedRoute) -> some View {
        let geometry = route.geometry
        let user = coordinator.lastLocation.map { GeoPoint($0.coordinate) }
        let frame = StartPreview.frame(start: geometry.start, radius: geometry.radius, user: user)
        let status = StartPreview.status(start: geometry.start, radius: geometry.radius, user: user)
        let center = CLLocationCoordinate2D(latitude: frame.center.latitude, longitude: frame.center.longitude)
        let start = CLLocationCoordinate2D(latitude: geometry.start.latitude, longitude: geometry.start.longitude)
        let tint = status == .inside ? Theme.good : Theme.accent
        VStack(alignment: .leading, spacing: 8) {
            Map(position: .constant(.region(MKCoordinateRegion(center: center,
                                                               latitudinalMeters: frame.spanMeters,
                                                               longitudinalMeters: frame.spanMeters))),
                interactionModes: []) {
                MapCircle(center: start, radius: geometry.radius)
                    .foregroundStyle(tint.opacity(0.18))
                    .stroke(tint, lineWidth: 2)
                UserAnnotation()
            }
            .frame(height: 160)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Text(StartPreview.caption(status))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status == .inside ? Theme.good : Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Add, edit or remove the optional Walk/Run lap line (idle only).
    @ViewBuilder
    private func walkLapLineButtons(route: SavedRoute?) -> some View {
        let hasLine = route != nil ? route?.walkLapLayout != nil : coordinator.pendingWalkLapLayout != nil
        VStack(alignment: .leading, spacing: 8) {
            Button(hasLine ? "Edit lap line" : "Add a lap line") {
                walkLapEditorRoute = route
                showingWalkLapEditor = true
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            if hasLine {
                Text("Lap times start when you cross the line. " + WalkLapFormat.placeLineNote)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Optional. Time loops around a building with a start/finish line. " + WalkLapFormat.placeLineNote)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Pins for the live map: the first recorded point (so the Start flag matches the path;
    /// the saved route start is the fallback before any point is in), checkpoints, segment ends,
    /// and this phone's police reports along the route. The destination / End flag is shown
    /// only when the route has a real point-to-point destination (`LiveMapPins.liveDestination`).
    /// Loop routes, Walk/Run lap routes, track circuits, and an end at the loop center or on
    /// the start/finish line are omitted, so a live Walk/Run lap no longer plants an End flag
    /// mid-loop (App Store 03-walk-lap on df0cc04). Saved summaries still draw End themselves.
    /// Police red is only used for police markers. No SwiftData work is done in the location callback.
    private func liveMapPins(route: SavedRoute?, driveStartedAt: Date, pathStart: GeoPoint? = nil,
                             layout: TrackLayout? = nil) -> [LiveMapPin] {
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
        return LiveMapPins.build(start: pathStart ?? route?.start,
                                 end: LiveMapPins.liveDestination(start: route?.start,
                                                                  end: route?.end,
                                                                  layout: layout,
                                                                  radius: route?.geofenceRadius ?? 250),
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
    private var mapOrientation: MapOrientation {
        MapOrientation.live(settingsDefault: defaultHeadingUp, sessionChoice: sessionOrientation)
    }

    /// Puts the live map in `mode`, back on the car, from wherever it was (a pan included).
    private func switchMap(to mode: MapOrientation, sessionChoice: MapOrientation?) {
        sessionOrientation = sessionChoice
        lastCourseHeading = nil
        followPaused = false
        followArmed = false
        followMotion = nil
        followFrames.reset()
        northUpNeedsHeadingReset = mode == .northUp
        pendingNorthUpFollow = false
        updateLiveCamera()
    }

    /// The map button: a plain toggle between North up (N) and Follow (F), nothing in between. Every tap
    /// switches mode and puts the map back on the car, even after a pan. It changes this session only; the
    /// default lives in Settings. 44 pt target and the same circle and stroke as the More button and the
    /// stats card. Switching to North Up resets the heading to 0.
    private var orientationButton: some View {
        Button {
            let next = mapOrientation.toggled
            switchMap(to: next, sessionChoice: next)
        } label: {
            let tint = mapOrientation.isHeadingUp ? Theme.accent : Theme.textPrimary
            VStack(spacing: 0) {
                Text(mapOrientation.badge)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Image(systemName: mapOrientation.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            .mapRoundButtonChrome()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.mapOrientation)
        .accessibilityLabel(MapOrientation.accessibilityLabel)
        .accessibilityValue(mapOrientation.accessibilityValue)
        .accessibilityHint(mapOrientation.accessibilityHint)
        .accessibilityShowsLargeContentViewer {
            Label(mapOrientation.accessibilityValue, systemImage: mapOrientation.systemImage)
        }
    }

    /// Points the live map camera per `LiveMapCamera.choose`. North-up follows the user (`userLocation`) and
    /// Follow turns with the direction of travel (a course camera written on each fix). North-up is not re-set on every fix (that was choppy and jumped the zoom) unless the
    /// vehicle has left the visible area. A toggle keeps the current distance and stays centered on the
    /// user; only the rotation changes. The fallback camera for north-up is heading 0 at that distance so
    /// the Apple Maps logo and Legal stay in their default corners. Switching to North Up first writes a
    /// heading-0 camera so leftover Follow rotation is cleared, then returns to `userLocation`.
    private func updateLiveCamera() {
        // The Drive tab stays mounted when hidden; skip camera work until it is visible again.
        guard rootTabIsActive else { return }
        if followPaused { return }
        let loc = coordinator.lastLocation
        let onFoot = sessionMode.isOnFoot
        var distance = LiveMapCamera.preservedDistance(current: lastCameraDistance, onFoot: onFoot)
        // Force heading 0 when switching to North Up so MapKit does not keep leftover Follow rotation.
        if northUpNeedsHeadingReset, !mapOrientation.isHeadingUp, let loc, loc.coordinate.latitude.isFinite {
            lastCourseHeading = nil
            followMotion = nil
            applyDriveCamera(.camera(MapCamera(centerCoordinate: loc.coordinate,
                                               distance: distance, heading: 0, pitch: 0)))
            northUpNeedsHeadingReset = false
            pendingNorthUpFollow = true
            return
        }
        let choice = LiveMapCamera.choose(mapOrientation,
                                          location: loc.map { GeoPoint($0.coordinate) },
                                          course: loc?.course, courseAccuracy: loc?.courseAccuracy, speed: loc?.speed,
                                          previousHeading: lastCourseHeading,
                                          onFoot: onFoot,
                                          currentDistance: lastCameraDistance)
        #if DEBUG
        if UITestLaunch.appStoreScene == .driveGhost {
            // Keep a local stretch of I-70 under the trace (~1.8 km), not the whole swell.
            distance = 1_800
            lastCameraDistance = distance
            if let loc {
                let heading = loc.course >= 0 ? loc.course : 0
                applyDriveCamera(.camera(MapCamera(centerCoordinate: loc.coordinate,
                                                   distance: distance, heading: heading, pitch: 0)))
                if loc.course >= 0 { lastCourseHeading = heading }
                return
            }
        }
        #endif
        switch choice {
        case .followUser(let followsHeading):
            followMotion = nil
            if !followsHeading { lastCourseHeading = nil }
            if let loc {
                let heading: Double = followsHeading ? (lastCourseHeading ?? (loc.course >= 0 ? loc.course : 0)) : 0
                let fallback = MapCamera(centerCoordinate: loc.coordinate,
                                         distance: distance, heading: heading, pitch: 0)
                applyDriveCamera(.userLocation(followsHeading: followsHeading, fallback: .camera(fallback)))
            } else {
                applyDriveCamera(.userLocation(followsHeading: followsHeading, fallback: .automatic))
            }
        case .north(let center, let distance):
            lastCourseHeading = nil
            followMotion = nil
            applyDriveCamera(.camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude,
                                                                                        longitude: center.longitude),
                                               distance: distance, heading: 0, pitch: 0)))
        case .course(let center, let heading, _):
            // Follow sets a path here on each fix; `stepFollowCamera` moves the camera along it every frame. The path
            // starts where the camera is, catches up to where the car will be, then keeps the car's pace. Only a
            // reversal (or the first fix) starts on the car at once.
            let previousHeading = lastCourseHeading
            let smooth = LiveMapCamera.animatesCourseStep(previousHeading: previousHeading, newHeading: heading)
            lastCourseHeading = heading
            let now = Date()
            let age = loc.map { now.timeIntervalSince($0.timestamp) } ?? 0
            followMotion = LiveMapCamera.FollowMotion.next(previous: smooth ? followMotion : nil, fix: center,
                                                           fixAge: age, speed: loc?.speed, heading: heading, now: now)
            stepFollowCamera(at: now)
        }
    }

    /// Whether the Follow frame loop should run.
    private var followFramesRunning: Bool {
        followMotion != nil && coordinator.active != nil && rootTabIsActive && !followPaused
    }

    /// One Follow frame: the camera at this moment on `followMotion`, written with no animation. Skipped while the
    /// driver's finger is on the map, so a pan or pinch is never fought.
    private func stepFollowCamera(at now: Date) {
        guard rootTabIsActive, !followPaused, mapOrientation.isHeadingUp, let motion = followMotion,
              !followFrames.userInteracting, !driveCamera.positionedByUser else { return }
        let center = motion.center(at: now)
        guard center.latitude.isFinite, center.longitude.isFinite else { return }
        let distance = LiveMapCamera.preservedDistance(current: lastCameraDistance, onFoot: sessionMode.isOnFoot)
        let camera = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude,
                                                                        longitude: center.longitude),
                               distance: distance, heading: motion.heading(at: now), pitch: 0)
        followFrames.lastCenter = center
        followFrames.lastDistance = distance
        programmaticCamera = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { driveCamera = .camera(camera) }
    }

    /// Mark camera writes as programmatic until `.onEnd` so an animated recenter does not
    /// pause follow, and mid-drag frames are not frozen.
    private func applyDriveCamera(_ position: MapCameraPosition) {
        programmaticCamera = true
        programmaticWriteClock.watchdog.noteWrite(at: Date())
        programmaticWriteSerial &+= 1
        driveCamera = position
    }

    /// C4: if `.onEnd` never arrives after a programmatic write, drop the stale flags so
    /// the next pan can pause follow and the next fix does not fight the user. The clock
    /// is the last write or programmatic `.continuous` callback, so a slow animation is
    /// not cleared 1.5 s after it began.
    private func clearStaleProgrammaticCameraIfNeeded() {
        switch programmaticWriteClock.watchdog.action(
            pendingNorthUpFollow: pendingNorthUpFollow, now: Date()
        ) {
        case .none:
            return
        case .clear(let applyPending):
            programmaticCamera = false
            programmaticWriteClock.watchdog.clear()
            followArmed = true
            if applyPending {
                pendingNorthUpFollow = false
                updateLiveCamera()
            }
        }
    }

    private func recordLiveCamera(from context: MapCameraUpdateContext) {
        let distance = context.camera.distance
        if LiveMapCamera.shouldRecordDistance(previous: lastCameraDistance, new: distance) {
            lastCameraDistance = distance
        }
        let center = GeoPoint(latitude: context.camera.centerCoordinate.latitude,
                              longitude: context.camera.centerCoordinate.longitude)
        if LiveMapCamera.shouldRecordCenter(previous: lastCameraCenter, new: center) {
            lastCameraCenter = center
        }
    }

    /// Replace a following `userLocation` camera with a still `.camera` at the current view
    /// so MapKit stops tracking. Always goes through `applyDriveCamera`.
    private func applyPausedFollow(from context: MapCameraUpdateContext) {
        let cam = context.camera
        let center = GeoPoint(latitude: cam.centerCoordinate.latitude,
                              longitude: cam.centerCoordinate.longitude)
        guard center.latitude.isFinite, center.longitude.isFinite,
              cam.distance.isFinite, cam.distance > 0 else { return }
        lastCameraCenter = center
        if LiveMapCamera.shouldRecordDistance(previous: lastCameraDistance, new: cam.distance) {
            lastCameraDistance = cam.distance
        }
        let frozen = LiveMapCamera.pausedFollowCamera(center: center, heading: cam.heading, distance: cam.distance)
        if case .course(let c, let heading, let distance) = frozen {
            applyDriveCamera(.camera(MapCamera(
                centerCoordinate: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                distance: distance,
                heading: heading,
                pitch: cam.pitch.isFinite ? cam.pitch : 0)))
        }
    }

    private var discardMenu: some View {
        Menu {
            Button(SessionNoun.discardEllipsis(sessionMode), role: .destructive) { confirmDiscard = true }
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
        let fill = tag.solidFill
        return Button {
            // One tap drops immediately at the current spot with the last-used tag (Police if none).
            // The snackbar can change the tag or Undo. No modal on the drive screen.
            showingCustomField = false
            customDraft = ""
            coordinator.dropMarker(tag: nil)
        } label: {
            // A `DriveControlMetrics.controlSize` circle left of Stop, with the Markers tab's icon (the tag is in
            // the VoiceOver label and the snackbar). Police keeps its red fill; other tags use their own color.
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tag.onSolidFill)
                .frame(width: CGFloat(DriveControlMetrics.markerHeight), height: CGFloat(DriveControlMetrics.markerHeight))
                .background(fill, in: Circle())
                .contentShape(Circle())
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
                // The snackbar pads 14 pt: the row bleeds to the card's edges and keeps the same 14 pt margin.
                ChipRow(margin: 14, bleed: 14) {
                    ForEach(MarkerTag.presets, id: \.storageRaw) { tag in
                        tagChip(tag, selected: notice.tag == tag)
                    }
                    tagChip(.custom(customDraft.isEmpty ? "Custom" : MarkerTag.sanitizeLabel(customDraft)),
                            selected: notice.tag?.isCustom == true,
                            title: "Custom")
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
                .foregroundStyle(selected ? tag.onSolidFill : Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(selected ? tag.solidFill : Theme.background,
                            in: Capsule())
                .overlay(Capsule().stroke(tag.color.opacity(selected ? 0 : 0.6), lineWidth: 1))
                .contentShape(Capsule())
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
        if case .marker(let tag) = pin.kind { return tag.solidFill }
        let rgb = pin.tintRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

