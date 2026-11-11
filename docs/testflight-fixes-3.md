# TestFlight fixes 3 (after 4422b88)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Follow-up to Anthony’s first real TestFlight drive (screenshots in the CEO notes / `/workspace/feedback`). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

Per-point speed was already stored on `BreadcrumbPoint.speed` (optional; CoreLocation `-1` becomes `nil`). No SwiftData schema change: older breadcrumbs without the key still decode. Invalid or missing speed falls back to distance / time (`DriveTrack.resolvedSpeed`).

## 1. Live driving map

While a drive is running, Drive shows a full MapKit map that follows the user (`MapCameraPosition.userLocation`, no heading spin) and draws the breadcrumb as a mint polyline. Interaction is off so the map cannot be panned by accident. Glanceable stats sit on a dark card: **Elapsed**, **Distance**, and **Ghost** (signed delta plus caption, or “No ghost yet”). **Stop** keeps the large control, dark label on mint (`Theme.onAccent`, same AA treatment as Start drive). **Report police** stays pinned.

## 2. After-drive summary

Saving a drive sets `DriveResult.driveID` and opens `DriveSummarySheet` → `DriveDetailView`. The path is split into `HeatmapStroke`s by speed bucket (red → orange → yellow → lime → mint; one `MapPolyline` per contiguous bucket, iOS 17-safe — no gradient API). Stats: time, distance, average (distance / time), top speed (max resolved sample), and vs-ghost copy from `DriveTrack.standing`. The same screen opens from History → All drives. Logic and numbers live in `Logic/DriveTrack.swift` and `DriveTrackTests`.

## 3. Gap above Report police

The in-flow “New ghost” / “Drive saved” card is gone. The summary is a sheet, so dismissing it returns to the ready card with no leftover card and no empty band above the pinned report button.

## 4. Police map

The map is at least 420 pt (about 48% of the tab). Pan and zoom are on; `MapUserLocationButton` recenters; each report is a shield pin (up to 50). Tapping a recent row or a pattern recenters the camera.

## 5. History header

Large navigation title and the empty list section above the chips are gone. History uses an inline title, with `RoutePickerBar` in a tight header above the list (`.contentMargins` top inset removed).
