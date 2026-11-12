# Segments redesign and tab bar (after 1485570)

Written 11 Nov 2026 (America/New_York) by the iOS developer. One local commit, pushed to `main` without `[skip ci]`. No Codemagic workflow was started. Builds on `1485570` (Anthony installed that build and it compiled).

## Cause of the missing segments

The summary's **Segments** sheet listed only segments for which `SegmentMatching.match` succeeded on *this* drive: a visit within 40 m of the start pin, then the end pin, with the end after the start along the track by more than 5 m (`DriveSegmentsSheet.matches` was `allSegments.compactMap { SegmentMatching.match(...) }`).

The old long-press (`LongPressGesture` sequenced with `DragGesture`) fired repeatedly, or on each gesture update, so holding one spot dropped several pins. Two pins a few meters apart still saved a `SavedSegment` — `modelContext.insert` and `context.save()` already ran; this was not a missing save. Those near-zero stretches failed the 5 m along-track rule, so they were in SwiftData but hidden from the summary sheet. The Routes tab listed every `SavedSegment` whenever any existed (`if !segments.isEmpty`), so the same rows would have appeared there. The source drive itself also got no time for a stretch shorter than 5 m.

## New “Make a segment” flow

A compact **Make a segment** button on the summary enters a placement mode (one segment in progress at a time: `SegmentPlacement.begin` is a no-op if a draft is already active). A one-line hint reads **Tap where the segment starts, then where it ends.** The first tap snaps to the drive's line and sets a green Start pin (`Theme.good`). The second snap sets the End pin and highlights the stretch between them along the track. Then a name alert opens, prefilled (`Segment 1`, …), with **Save** or **Cancel**. **Cancel** (or the bar's Cancel while placing) leaves the mode without saving.

Placement uses `SpatialTapGesture`, not a long-press. Debounce is 0.4 s: a second gesture inside that window is ignored, so one tap is one pin. A tap more than 150 m off the line is ignored (`Pin needs to be on the drive's line.`). A second tap that is not at least 5 m farther along the path stays in placing (`Tap farther along the path for the end.`). If the two taps are in reverse along-track order, they are saved start-then-end so outbound drives still match. VoiceOver has a “Drop a pin on the path” action at the map center while placing. Pins and the highlight are only on this summary map, not the live Drive map. Saved-segment pins from the old flow are no longer drawn on the default summary (checkpoints, the drive's start/end, and the tortoise stay).

**Save** inserts a `SavedSegment` and calls `context.save()`. The **Segments** sheet (and the Routes section) lists every `@Query` segment immediately — no match filter. The compact row's count also uses `allSegments.count`. The sheet and the Routes section share the same explanation and row: “Time any stretch of road. Ghost Lap times every drive that passes through it, so you can see which way is fastest.” Each row shows the name, the best time, and how many drives were timed. Tapping a row opens the ranked times with dates and routes. Rename is on the detail; delete asks for confirmation (swipe on the sheet, or Delete on the detail). Rename and delete stay locked while a drive is being timed. Checkpoint splits remain in the sheet.

Rule 6.17: the summary still does not scroll. **Make a segment** and **Segments** share one compact 44 pt row; while placing, that row becomes the hint plus Cancel. Details stay in the sheet. Dark only; ahead is green, behind is amber, red stays for police.

## Source-drive matching

Pins are snapped to the source track at create time, and a second tap closer than 5 m along the track is refused, so `SegmentMatching.match` should succeed on the drive the segment was made on. As a fallback, `SegmentMatching.matchOnTrack` (used by `rankings`) retries by snapping both pins to this track within the 40 m tolerance and timing the stretch if the end is still after the start by more than 5 m. A segment built by tapping this drive's line always gets a time on this drive.

## Duplicate cleanup

`SegmentDeduping.idsToRemove` is pure Foundation: given records of `(id, start, end, createdAt)`, it keeps the earliest `createdAt` (then by id) and returns later IDs whose start *and* end are both within 30 m of a kept segment's start and end. A stretch that only shares a start is kept. The run is idempotent: a second pass on the remainder is empty.

`SegmentCleanup.run` (SwiftData, app target) fetches every `SavedSegment`, deletes those IDs, and saves. It runs at launch (`RootView.onAppear`) and when the Segments sheet or the Routes list appears. It only removes exact duplicates; it does not merge different stretches. No UserDefaults flag is required — a second launch finds nothing to delete.

## Tab bar

Standard `TabView(selection:)` with tags, in this order: **History**, **Plan**, **Drive**, **Reports**, **Routes**. The selection defaults to `.drive`, so the app still opens on Drive even though Drive is now the center (third) tab. The Drive item is a filled, larger `car.fill` SF Symbol with the accent tint; there is no custom tab bar. Content still sits in the standard tab content area, clear of the bar.

User-facing “Leave” is now “Plan” and “Police” is now “Reports”: tab labels, nav titles (`PlanView` / `SightingsView` chrome), the Reports map VoiceOver label, the route-chip hint (“Drive, Plan and History”), the walkthrough, and comments. Internal type names are unchanged (`PlanView`, `LeaveAdvice`, `SightingsView`, `PoliceSighting`, `ReportPoliceIntent`, `DriveCoordinator.reportPolice`). Departure copy (“Leave in X min”, “Leave 6:50”, “If you leave now”, “leave-time predictions”) is unchanged. App Shortcuts still use “Report police in \(\.applicationName)” and the short title “Report police” — those phrases do not name the tab, so only the `\(.applicationName)` form was left as it already was.

## Tests and files

Pure logic is in `Logic/SegmentPlacement.swift` (`SegmentDraft`, debounce, `handleTap`, along-track highlight, `SegmentDeduping`) and `SegmentMatching.matchOnTrack`. Tests are in `GhostLaneTests/SegmentPlacementTests.swift`: begin does not replace an active draft, cancel, first tap on track, off-track, end tap → naming and highlight, 0.4 s debounce, too-close rejection, idle/naming ignored, reverse-order snaps saved forward, source-drive `matchOnTrack`, dedupe of a later exact duplicate (idempotent), a stretch that only shares a start is kept, and the 30 m radius is inclusive. `python3 tools/generate_xcodeproj.py` was run so the new Swift files are in the Xcode project.

## Compile risks (Linux cannot type-check SwiftUI)

Re-read every touched view before push for undeclared state, argument order, missing returns / `@ViewBuilder`, untyped `nil`, and type-check complexity:

- `DriveDetailView` declares `@State` for `draft`, `lastTapAt`, `draftName`, `showingNameAlert`, `placementMessage`, `cameraCenter`, and `@Query allSegments`. The name alert is a separate `showingNameAlert` flag (not a derived binding) so **Save** can still read the `.naming` draft. `GeoPoint?` is explicit on the VoiceOver camera-center path. `SavedSegment` is constructed with `(name:start:end:sourceRouteID:)` in that order. Map content stays in a precomputed `@MapContentBuilder` (`ColoredSegment`, `MapPinMark`, optional highlight polyline) so `Marker` does not sit in a large `body`. Placement, idle bar, and save/cancel are extracted subviews or functions. `SpatialTapGesture` + `MapProxy.convert` is only enabled while placing (`highPriorityGesture(..., including:)`); Linux cannot verify this against MapKit.
- `DriveSegmentsSheet` and `RoutesView.segmentRow` use `@ViewBuilder` and a typed `let ranks: [SegmentRanking]` before returning `SegmentListRow` (name, `bestDuration`, `timedCount`). The sheet lists `ForEach(allSegments, id: \.id)` — every saved row, not a match tuple. `SegmentListRow` and `SegmentDetailView.rankingRow` are small extracted views. Rankings now go through `matchOnTrack`.
- `RootView` uses a standard `TabView(selection: $tab)` defaulting to `.drive`. The Drive `Label` uses `Image(systemName: "car.fill")` with a larger font and accent; UITabBar may ignore some of that styling at runtime, but it should compile. `@Environment(\.modelContext)` is declared for `SegmentCleanup`.
- `SegmentCleanup` lives in the app target (SwiftData), not in the Linux logic package.
- App Intents phrases were not edited (they already contain `\(.applicationName)`).
