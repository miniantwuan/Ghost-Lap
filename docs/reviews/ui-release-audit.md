# Ghost Lap UI release audit (f0fc916)

Reviewer: Ghost Lane UI Auditor. Date: 22 Nov 2026 (America/New_York).

Static read of SwiftUI at **HEAD `f0fc916`** (`f0fc916 Settings gear on every tab, Speak lap times off by default, location prompt after update/tutorial`). `HEAD` and `main` both point at `f0fc91625631ec1a7dfe6d2e099b78aa85735fcf`; the requested commit is what was reviewed. No app code was edited. The app was not compiled, run, or opened in a simulator. Codemagic screenshots had not arrived at review time; anything that depends on a real render, system toolbar chrome, or VoiceOver speech is marked **(unverified)**.

The shipping name **Ghost Lap** is intentional and was not flagged.

Imagined viewport: iPhone 15 / 15 Pro (393×852 pt, 6.1-inch). Contrast ratios use the same WCAG sRGB relative-luminance formula as `ColorContrast` (`GhostLane/Logic/ColorContrast.swift`).

---

## Counts

| Severity | Count |
|---|---|
| Blocker | 2 |
| Should-fix | 6 |
| Nit | 4 |

Prior walkthrough P0s and P1s from `docs/ui-walkthrough-review.md` (HEAD `833a893`) are **all fixed**. See [Prior review follow-up](#prior-review-follow-up).

---

## Scope (the six surfaces)

### 1. Settings gear on every tab — PASS in code, confirm in screenshots

One component, `SettingsGearButton` / `settingsGearToolbar()` (`SettingsGear.swift:9–36`). History, Plan, Markers and Routes use `.settingsGearToolbar()` as the leading bar item. Drive hides its navigation bar and hosts the same button, with round chrome, in `compactTitle` (`DriveView.swift:81–87, 148–167`). RootView presents the one Settings sheet from `AppShellModel.showingSettings` (`RootView.swift:173–176`). `ci/check-layout.py` guards this shape.

Hit target: `ToolbarCircleIcon` and `mapRoundButtonChrome()` are both 44×44 pt with `.contentShape(Circle())` (`Theme.swift:59–66, 278–289`). Drive’s title row is a fixed 44 pt (`DriveControlMetrics.titleRowHeight`) and the gear uses a 16 pt leading inset (`DriveControlMetrics.gearLeadingInset`).

Clearance: the gear sits in the title / navigation bar **above** the map, not over it. The live map only ignores the **bottom** container safe area and has no content margins, so the Apple Maps logo and Legal stay at MapKit’s default bottom-left, with Stop and Drop a marker in the bottom-right (`DriveView.swift:308–312, 523–544`; `DriveControlMetrics.cornerInset` 16, `controlSize` 52). The gear cannot overlap those.

**(unverified)** Whether Drive’s 16 pt + chrome circle lines up with the system leading toolbar item on the other tabs, and whether any bar overflow meets the Maps logo, needs the Codemagic PNGs. See Nit 1.

### 2. Settings sheet — PASS, with nits

`SettingsView` is a `NavigationStack` + inset-grouped `List`: Defaults (App mode, Map orientation, History order, Marker tag, Speak lap times), Help (Show the tutorial, 44 pt row), then `RemoveAdsSection` (Remove Ads, Restore Purchases, Privacy Policy; 44 pt rows, locked with a VoiceOver hint during a session). Trailing toolbar **Done** dismisses (`SettingsView.swift:26–89`). Dark scheme is forced. No fixed `.font(.system(size:))` and no `lineLimit` on the form, so Dynamic Type should reflow in the scrolling list **(unverified at accessibility sizes)**. App mode is disabled during a session, with a hint.

The “Speak lap times” toggle has no footer that it applies only in Track mode (the idle Track card copy is clearer). The file header still says the gear lives on Routes. See Nit 2–3.

### 3. Four-card tutorial — PASS for paging and skip/done; Should-fix for VoiceOver and large text

`Tutorial.cards` is four cards (`Tutorial.swift:17–30`). `TabView` paging with always-on page dots, **Skip** on every card (44 pt min frame), **Next** / **Get started** at 56 pt with a content shape (`TutorialView.swift:14–51`). Cards scroll if the title and body need more room, and the icon is hidden from VoiceOver.

Gaps: Skip has no `.contentShape`, so the hit area may be only the word “Skip”. Cards cap Dynamic Type at `accessibility2` even though they already scroll. VoiceOver is not told “page x of 4”, and title + body are separate elements with no combined label. See Should-fix 2–4.

### 4. “Location is off” alert — PASS

Shown at most once per launch when authorization is denied or restricted, never during the tutorial or a session (`LocationAccessPolicy.launchStep`, `RootView.swift:81–100, 167–182`). Title is “Location is off”. Buttons are **Open Settings** and **Not now** (cancel). The Open Settings path calls `UIApplication.openSettingsURLString` (`DriveCoordinator.allowLocationTapped`, lines 272–279). Copy tells the user to choose While Using the App (denied) or explains Screen Time restriction (restricted). If the Settings sheet is up, the alert is deferred so it is not swallowed. The idle Drive permission card remains as a fallback.

### 5. Shared ChipRow — PASS for route chips and 6.1-inch scrolling; Should-fix for tag/filter chips

`ChipRow` is a horizontal `ScrollView` with 16 pt end margins (14 pt inside the report snackbar) and 2 pt vertical stroke padding (`ChipRow.swift:15–25`). On a 393 pt screen the content starts 16 pt in and scrolls edge to edge, so long names should not clip mid-word. Route chips in `RoutePickerBar` are `minWidth` / `minHeight` 44 with `.contentShape(Capsule())` (`RootView.swift:308–347`) — the old 31–36 pt P0 is fixed. Plan bleeds 16 pt out of its padded stack; History uses `bleed: 0` with the default 16 pt margin on a full-width row; both are consistent.

Drive snackbar tag chips and Markers filter chips are `minHeight` 44 but have **no** `.contentShape(Capsule())` and no `minWidth` 44. Markers also caps the row at `xxxLarge`, so accessibility sizes do not get the horizontal-scroll fallback. See Should-fix 1.

### 6. Banner ad slot above the tab bar — PASS

Banners are allowed only on History, Routes, Plan, and the after-session summary, and never during a session or after Remove Ads (`AdPlacementPolicy.swift:5–7, 28–49`). There is no banner on live or idle Drive, or on Markers, so the slot cannot sit next to Stop or Drop a marker.

The slot is a `VStack` under the screen, not a `safeAreaInset` (that previously covered Plan’s chart caption). Height is 0 until an ad loads, 0 after a failure, and 0 if the creative would exceed 90 pt, so there is no blank band and the layout reflows when empty (`AdBannerSlot.swift:5–14, 36–62, 76–84`; `AdPlacementPolicy.reservedHeight`). Hit testing is off when the height is 0; VoiceOver hides the empty slot. A visible banner has no `accessibilityLabel` (Nit 4).

---

## Prior review follow-up

From `docs/ui-walkthrough-review.md` (10 Nov 2026, `833a893`) and the earlier `docs/ui-audit.md` P0s.

| Item | Status | Evidence now |
|---|---|---|
| P0 Route chips ~31–36 pt, no content shape | **FIXED** | `RootView.swift:314–323, 338–346`: `minWidth` / `minHeight` 44 and `.contentShape(Capsule())`. |
| P0 Editor Done enabled with no pin; map can center on GPS without placing one | **FIXED** | `RouteEditorView.swift:394–398`: Done `.disabled(point == nil)`. `setupCamera()` at 452–459 opens in center-pin mode and sets `point` when GPS is available. |
| P1 Routes rows have no chevron | **FIXED** | `RoutesView.swift:190–193`: `chevron.right`, hidden from VoiceOver. |
| P1 Search-privacy info button under 44 pt | **FIXED** | `RouteEditorView.swift:302–311`: 44×44 frame and `.contentShape(Rectangle())`. |
| P1 Report fill ~3:1 with white / 85% caption | **FIXED for the fill; see Blocker 2 for the icon color** | `Theme.reportFill` (0.72, 0.14, 0.20). White on that fill is **6.32:1**. |
| P1 Start drive mint/white contrast unverified | **FIXED** | Custom `startButton` uses `Theme.onAccent` on `Theme.accent`, min height 60 (`DriveView.swift:567–575`). Contrast **14.81:1**. |
| P1 Result dismiss “x” under 44 pt | **FIXED** | After-session UI dismisses with toolbar **Done** (`DriveDetailView.swift:1144`), not a small “x”. |
| P1 Return trip inserted immediately, Cancel left it in the list | **FIXED** | Editor sets `wantsReturnTrip` and inserts only in `save()` (`RouteEditorView.swift:85–91, 211–236`). |
| Earlier ui-audit P0s (Discard next to Stop, unpinned report / no undo, editing during a drive, tiny ghost delta) | **Still resolved** | Unchanged since the walkthrough review. |

---

## Blockers

### B1. Selected Police tag chips fail WCAG AA (white on `Theme.warning` is 2.99:1)

`DriveView.swift:945–965` (`tagChip`). A selected Police chip uses `tag.onColor` (white) on `tag.color` (`Theme.warning`, 1.00 / 0.36 / 0.45). Caption-sized text on that pink-red is **2.99:1**, below the 4.5:1 AA floor (and below 3:1). These chips appear in the post-drop snackbar, which is used while driving.

The report button’s fill was already darkened to `Theme.reportFill` so white text can pass (6.32:1). The chips never got that fill.

**Fix:** For Police, fill the selected chip with `Theme.reportFill` and keep a white (or `Theme.onAccent`-on-warning) label so the ratio meets AA. Do not put white on `Theme.warning`.

Related, not a driving control: live map Police pins use white on `Theme.warning` at 13 pt (`DriveView.swift:1001–1006`) — same 2.99:1 failure. Use `reportFill` there too if the pin stays white-on-red.

### B2. Police Drop-a-marker icon is dark on darkened red (3.08:1)

`DriveView.swift:847–860`. The circle correctly uses `Theme.reportFill`, but the glyph is `Theme.onAccent` (near-black) when the tag is Police. Near-black on `reportFill` is **3.08:1**: it only scrapes AA for large text and will wash out in sunlight. The documented fix in `docs/ui-audit-fixes.md` / `Theme.swift:18–20` was **white** on `reportFill` at 6.32:1.

**Fix:** Use white (or `tag.onColor` computed against `reportFill`) for the Police glyph, not `Theme.onAccent`.

---

## Should-fix

### S1. Tag and filter chips still lack `.contentShape(Capsule())`

- `DriveView.swift:957–966` — snackbar tag chips: `minHeight` 44, no `minWidth`, no content shape.
- `MarkersView.swift:266–273` — filter chips: same. The row is also capped at `DynamicTypeSize.xxxLarge` (`MarkersView.swift:279`), so accessibility sizes cannot grow and scroll.

Route chips already have both the 44×44 minimum and the content shape.

**Fix:** Add `.contentShape(Capsule())` and `minWidth: 44` on both chip styles. Drop the Markers cap, or raise it, and rely on `ChipRow`’s horizontal scroll.

### S2. Tutorial Skip may not be a 44 pt hit target

`TutorialView.swift:16–20`. The button has `.frame(minWidth: 44, minHeight: 44)` but no `.contentShape(Rectangle())`. In SwiftUI the tappable area can stay the “Skip” glyphs.

**Fix:** Add `.contentShape(Rectangle())` (and a short accessibility hint that it exits the tutorial).

### S3. Tutorial cards cap Dynamic Type at accessibility2

`TutorialView.swift:88`. The card already sits in a `ScrollView` with `fixedSize` on the title and body (`TutorialView.swift:57–87`), so the cap is not needed to avoid clipping. Users at accessibility 3–5 get a smaller card than they asked for, while Skip and Next (outside the cap) still grow.

**Fix:** Remove `.dynamicTypeSize(...DynamicTypeSize.accessibility2)` and let the existing scroll handle overflow. Keep the decorative 56 pt icon hidden from VoiceOver.

### S4. Tutorial VoiceOver never announces the page

`TutorialView.swift:24–51, 88–90`. Order should be Skip, then the current card (icon hidden, then title, then body), then Next / Get started **(unverified)**. There is no “page 1 of 4” label or announcement when the page changes, and title + body are not combined.

**Fix:** Set an `accessibilityLabel` on each card that includes the title, body, and “page n of 4”, and post an announcement (or update that label) when `page` changes.

### S5. Store-problem banner: police red, and white-on-warning fails AA (2.99:1)

`Theme.swift:118–145` (`optionalTopBanner` defaults to `Theme.warning` with `.white` text) and `GhostLaneApp.swift:40`. A store-load warning is not police or a marker, and white on `Theme.warning` is **2.99:1**.

**Fix:** Use `Theme.card` with `Theme.textPrimary` (15.29:1), or `Theme.reportFill` with white (6.32:1) if it must stay a strong alert. Do not use `Theme.warning` here.

### S6. `Theme.warning` is still used for non-police, non-marker UI

Red was supposed to stay on police and markers only (earlier P2; Theme comment at `Theme.swift:14`). Remaining uses:

- `DriveView.swift:630, 638` — location-permission and issue cards, `ghostCard(tint: Theme.warning.opacity(0.5))`
- `HistoryView.swift:259` — not-counted reason in a History row
- `DriveDetailView.swift:349` — `.notCounted` standing color
- `DriveDetailView.swift:1160` — result `note` footnote
- `RouteEditorView.swift:315` — search error caption

Those labels on `Theme.card` are **5.84:1** (AA passes). The problem is the color meaning, not the ratio.

**Fix:** Use `Theme.behind` (amber, 10.09:1 on card) or `Theme.textPrimary` for not-counted / errors, and a non-red stroke (accent or card stroke) on the location cards.

---

## Nits

1. **Drive gear chrome vs toolbar gears** (`DriveView.swift:152–166`, `SettingsGear.swift:17–21`). Drive draws a 44 pt stroked circle; the other tabs use a bare toolbar icon. Leading inset is hardcoded at 16 pt. Confirm in the Codemagic PNGs that the gear is in the same spot on every tab and that the 1 pt stroke is not clipped by the fixed 44 pt title row (a centered 1 pt stroke extends 0.5 pt outside the frame). The fixed-height row may also clip the “Drive” footnote at accessibility sizes.
2. **Stale Settings header** (`SettingsView.swift:3–5`). It still says the gear is on the Routes tab.
3. **“Speak lap times” has no Track-only footer** (`SettingsView.swift:59–61`). The control is app-wide Defaults, but it only does anything in Track mode (`DriveView.swift:668`, `TrackLiveView.swift:68–75`). A one-line footer would avoid a dead toggle for Drive / Walk/Run users.
4. **Visible ad slot has no accessibility label** (`AdBannerSlot.swift:82–84`). When `slotHeight > 0`, add `accessibilityLabel("Advertisement")` (or hide the creative from VoiceOver if that is the product choice).

---

## Contrast reference (sRGB, WCAG 2)

| Pair | Ratio | AA (normal / large) |
|---|---|---|
| `Theme.onAccent` on `Theme.accent` (Start, Next, Stop) | 14.81:1 | Pass / pass |
| White on `Theme.reportFill` | 6.32:1 | Pass / pass |
| `Theme.onAccent` on `Theme.reportFill` (Police marker glyph today) | 3.08:1 | Fail / barely pass |
| White on `Theme.warning` (selected Police chips, store banner, live Police pins) | 2.99:1 | Fail / fail |
| `Theme.warning` on `Theme.card` (not-counted / search error text) | 5.84:1 | Pass / pass |
| `Theme.warning` on `Theme.background` | 6.50:1 | Pass / pass |
| `Theme.behind` on `Theme.background` | 11.24:1 | Pass / pass |
| `Theme.textSecondary` (72% white) on `Theme.background` | 9.76:1 | Pass / pass |
| `Theme.textPrimary` on `Theme.background` | 17.02:1 | Pass / pass |

---

## VoiceOver, Dynamic Type, tap targets (across the six surfaces)

- Settings gear: label “Settings”, identifier `settingsButton`. No hint needed.
- Settings: standard list / toolbar. Tutorial replay row is 44 pt with a content shape. Store rows include lock hints.
- Tutorial: see S2–S4. Next / Get started is fine.
- Location alert: system alert, two actions, no extra labels required.
- Chips: route chips have labels, hints, and `.isSelected`. Tag chips have labels, hints, and `.isSelected`, but see S1 and B1.
- Ads: empty slot is `accessibilityHidden`; see Nit 4 when filled.
- Fixed-size fonts in scope: tutorial icon 56 pt (hidden from VoiceOver), gear icon 17 pt (toolbar glyph), Police marker glyph 22 pt (see B2). The Drive title row and tutorial card cap are the Dynamic Type limits that matter; the rest of these surfaces use text styles or a scrolling list.

---

## Screenshot checklist (when Codemagic PNGs arrive)

- Gear in the same top-left spot on History, Plan, Drive, Markers, and Routes; 44 pt; clear of the Maps logo, Legal, and Drive’s corner buttons.
- Settings sheet at the default size and at an accessibility size: grouping, Done, no clipped pickers.
- Tutorial: all four cards, Skip / Next / Get started, dots, large text scrolling.
- “Location is off” alert: title, message, Open Settings, Not now.
- Chip rows on a 393 pt-wide frame: first/last chip not clipped, 44 pt tall, snackbar and Markers filters included.
- Banner on Plan / History / Routes: sits above the tab band, no overlap, no blank band when empty; absent on Drive and during a session.
