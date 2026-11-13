# Markers

User-labeled map markers replace police-only reports. Police is one tag. Every marker stays on this phone: there is no network, no sharing, and no new location destination.

## Tags

A marker has one tag:

| Tag | SF Symbol (SF Symbols 5 / iOS 17) | Color |
| --- | --- | --- |
| Police | `exclamationmark.shield.fill` | Police red, `Theme.warning` `(1.00, 0.36, 0.45)` — reserved for this tag only |
| Speed trap | `speedometer` | Distinct blue `(0.35, 0.62, 1.00)`, not red and not behind-ghost amber |
| Hazard | `exclamationmark.triangle.fill` | Amber `(1.00, 0.72, 0.22)` |
| Pothole | `road.lanes` | Brown `(0.72, 0.52, 0.32)` |
| Construction | `cone.fill` | Orange `(1.00, 0.55, 0.15)` |
| Note | `note.text` | Mint, `Theme.accent` `(0.49, 0.96, 0.88)` |
| Custom (typed label, max 40 characters) | `tag.fill` | Violet, `Theme.ghost` `(0.62, 0.58, 1.00)` |

All of those symbol names shipped in SF Symbols 3 or earlier, so they exist on iOS 17. An empty custom label is stored as "Note".

## Dropping a marker

**Drive button.** One tap drops a marker immediately at the current GPS fix. The default tag is the last one used, or Police if none is stored, so previous one-tap "Report police" behavior is kept. The button stays pinned above the tab bar. Its icon and caption show the default tag; the solid Police fill (`Theme.reportFill`) is used only when that default is Police. A snackbar in the same inset offers tag chips (including a one-line custom field) and Undo. There is no modal on the drive screen. The live map ignores touches (`allowsHitTesting(false)`), so it stays safe while driving.

**Siri.** "Report police in Ghost Lap" always drops a Police marker (`ReportPoliceIntent` → `reportPolice()`). "Drop a marker in Ghost Lap" / "Drop a pin in Ghost Lap" (`DropMarkerIntent`) uses the last-used tag, or an optional preset `AppEnum` parameter from Shortcuts. The parameter is not in the App Shortcut phrases. Both shortcuts include `\(.applicationName)` in every phrase. Two shortcuts, well under the ten-shortcut provider limit. `openAppWhenRun` is true. The spoken result confirms or explains a refusal and never includes a coordinate. If protected data is unavailable: "Unlock your phone to drop a marker."

**Markers tab.** Touch and hold the map to drop at that coordinate, or use **Drop at center** in the toolbar. The live Drive map and the after-drive summary do not add a long-press (the summary already uses taps to place segments).

### Long-press on SwiftUI Map (iOS 17)

`LongPressGesture` has no location. `MapReader` + `MapProxy.convert(_:from:)` exists on iOS 17 and is already used in the route editor. The certain path, copied from that editor, is:

`LongPressGesture(minimumDuration: 0.5).sequenced(before: DragGesture(minimumDistance: 0))`

The drag's `location` is converted with `proxy.convert(_:from: .local)`. `SpatialTapGesture` is also iOS 16+ and certain, but it is a tap, not a long press, so it is not used here. If a press cannot be converted, **Drop at center** uses `onMapCameraChange` (iOS 17, already in the app) to keep a current center.

## Fade and pin

Unpinned markers fade from displays after 30 days (`MarkerExpiry.defaultLifetime`), for every tag, Police and Speed trap included. Pinned markers stay visible forever. Each marker has a pin toggle on the Markers tab (row button, swipe Edit, and the edit sheet).

Fading is a display filter: expired unpinned markers are omitted from the Markers map and list, pattern refresh, the live Drive map (`LiveMapPins.build` takes `now` and filters with `MarkerExpiry.isVisible`), and the after-drive summary. A cheap opacity (1 down to 0.45) is applied as they age. **Data is never deleted** by expiry. The lifetime math lives in `MarkerExpiry` (pure Foundation, tested). Accessibility labels are the tag name plus the age ("Police, 3 days ago") or "pinned".

## Patterns

The pattern view still clusters by location and weekday/time, and can filter by tag. Mixed tags at one spot are not one pattern (`SightingAnalyzer` groups by tag). Expired unpinned markers are filtered out *before* `patterns(for:now:)` in `DriveCoordinator.refreshPatterns` and on the Markers tab, using an explicit `now` — the analyzer itself does not expire records, so its existing tests keep their dates. Spoken Drive warnings fire only for Police and Speed trap (`MarkerTag.isDrivingAlert`). Those warnings use the tag's icon and color, never Police red for a Speed trap.

## Schema (V4)

Lightweight V3 → V4 at version `4.0.0`. V3 is frozen at `88d0ef6` (V3-suffixed unique snapshots in `Models/V3/`, `ci/check-schema-v3.py`, `SchemaFreezeTests.testV3ModelsMatchShipped88d0ef6`, and the same scripts in `codemagic.yaml` as V1/V2).

The store entity name stays **`PoliceSighting`**. Renaming the `@Model` class would not be a lightweight migration. V4 adds only optional or defaulted fields, with timestamps untouched:

- `tagRaw: String? = nil` — `nil`, empty, or `"police"` means Police, so existing V3 rows map to Police
- `customLabel: String? = nil`
- `isPinned: Bool = false`

New Police markers write `"police"` (not `nil`); `nil` is only the migrated V3 value. The Swift API is `PoliceSighting.markerTag` (a `MarkerTag`). There is no `typealias` to SwiftUI's `Marker`, which would clash with `Map` pins. Mapping is tested in `MarkerMigration` (pure Foundation; Linux cannot open a SwiftData store). `AppStore` still opens `Schema(versionedSchema: GhostLaneCurrentSchema.self)` and `GhostLaneMigrationPlan`.

## UI

The Reports tab and screens are renamed to **Markers** in tab labels, titles, accessibility, snackbars, Siri copy, and current docs. The Markers list shows the tag and the age, never coordinates. Rule 6.17: the Drive snackbar and chips live in the existing safe-area inset above the tab bar (no new chrome, Stop stays above the fold); the Markers tab keeps a tall map and a list; the after-drive summary still fits one 6.1" screen. Dark-only.
