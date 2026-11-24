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

Unpinned markers fade as they age and are hidden from the Markers map and list and the live Drive map after 90 days (`MarkerExpiry.defaultLifetime`), for every tag, Police and Speed trap included. They stay stored on the phone and still count in recurring patterns and prediction stats. Pinned markers stay visible and are never auto-hidden. Each marker has a pin toggle on the Markers tab (row button, swipe Edit, and the edit sheet).

After 90 days, unpinned markers are hidden (`MarkerExpiry.isVisible` / `idsHiddenFromMap`), not deleted. Until then they fade (opacity 1 down to 0.45) and remain on the Markers map and list, the live Drive map, and the after-drive summary. Pattern membership is always computed from the full stored set, so a hidden marker still counts in a live weekday/time-window pattern. The lifetime and visibility math lives in `MarkerExpiry` (pure Foundation, tested). Accessibility labels are the tag name plus the age ("Police, 3 days ago") or "pinned".

## Live Drive map

The live Drive map shows only markers that are useful right now. `LiveMapPins.markerVisibility(markers:patterns:now:calendar:)` (pure Foundation, tested in `LiveMapMarkerVisibilityTests`) classifies each marker, and `LiveMapPins.build` turns the shown ones into pins:

1. **Expired** markers (`MarkerExpiry.isVisible` false) are hidden and never count toward a pattern pin.
2. **Active pattern:** `SightingAnalyzer` is the single source of truth (see Patterns below: ~300 m clusters, same tag, 2 of the last 4 of one weekday within a time window). DriveView passes `DriveCoordinator.cachedPatterns`, the same list the spoken warnings use. A pattern counts only when `SightingAnalyzer.isActive` says so: today is its weekday, and now is between its window start minus 20 minutes and its window end plus 15 minutes (`warningLeadMinutes` / `warningTrailMinutes`, the warnings' lead and trail; `warnings(for:)` calls the same helper). Its live member markers (`SightingPattern.memberIDs`, same tag, at least 2) become one pin at the newest member, full opacity, with a count capsule such as "3×". A pinned member is covered by that pin. When the pattern isn't active, its members are treated as normal one-offs by age (pinned ones as pinned). There is no separate live-map clustering rule.
3. **Pinned** (not in a pattern): full opacity, no capsule.
4. **Recent one-off** from today, yesterday or the day before (calendar days from `calendar.startOfDay`): 45% opacity with a capsule reading "Today", "1d ago" or "2d ago". The capsule stays fully opaque so it reads clearly.
5. **Older one-offs** (3+ calendar days) are hidden on the live map only. They still appear on the Markers tab and the summary.

Pinned and pattern pins are kept ahead of faded one-offs when the 50-pin cap or the 20 m dedupe applies. The existing along-the-route filter still applies, and start, finish, checkpoints and segment ends are unchanged. The pins are SwiftUI `Annotation`s (route pins stay `Marker`s). The capsule uses `lineLimit(1)` and `fixedSize()`, so it is never clipped. VoiceOver reads, for example, "Police marker, 1 day ago, faded", "Police marker, pattern, 3 sightings" or "Speed trap marker, pinned". The map stays `allowsHitTesting(false)`.

## Patterns

The pattern view still clusters by location and weekday/time, and can filter by tag. Mixed tags at one spot are not one pattern (`SightingAnalyzer` groups by tag). `DriveCoordinator.refreshPatterns` recomputes patterns from every stored marker, including those hidden after 90 days, and never auto-deletes them. The analyzer itself does not expire records, so its existing tests keep their dates. Spoken Drive warnings fire only for Police and Speed trap (`MarkerTag.isDrivingAlert`). Those warnings use the tag's icon and color, never Police red for a Speed trap.

## Schema (V4)

Lightweight V3 → V4 at version `4.0.0`. V3 is frozen at `88d0ef6` (V3-suffixed unique snapshots in `Models/V3/`, `ci/check-schema-v3.py`, `SchemaFreezeTests.testV3ModelsMatchShipped88d0ef6`, and the same scripts in `codemagic.yaml` as V1/V2).

The store entity name stays **`PoliceSighting`**. Renaming the `@Model` class would not be a lightweight migration. V4 adds only optional or defaulted fields, with timestamps untouched:

- `tagRaw: String? = nil` — `nil`, empty, or `"police"` means Police, so existing V3 rows map to Police
- `customLabel: String? = nil`
- `isPinned: Bool = false`

New Police markers write `"police"` (not `nil`); `nil` is only the migrated V3 value. The Swift API is `PoliceSighting.markerTag` (a `MarkerTag`). There is no `typealias` to SwiftUI's `Marker`, which would clash with `Map` pins. Mapping is tested in `MarkerMigration` (pure Foundation; Linux cannot open a SwiftData store). `AppStore` still opens `Schema(versionedSchema: GhostLaneCurrentSchema.self)` and `GhostLaneMigrationPlan`.

## UI

The Reports tab and screens are renamed to **Markers** in tab labels, titles, accessibility, snackbars, Siri copy, and current docs. The Markers list shows the tag and the age, never coordinates. Rule 6.17: the Drive snackbar and chips live in the existing safe-area inset above the tab bar (no new chrome, Stop stays above the fold); the Markers tab keeps a tall map and a list; the after-drive summary still fits one 6.1" screen. Dark-only.
