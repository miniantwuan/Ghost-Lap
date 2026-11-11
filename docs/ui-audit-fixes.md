# UI audit fixes (after 833a893)

Written 10 Nov 2026 (America/New_York) by the iOS developer. Follow-up to `docs/ui-walkthrough-review.md` (that file was not edited). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

Contrast uses the WCAG 2 relative-luminance formula on sRGB 0…1 channels: linearize each channel (`c ≤ 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)^2.4`), `L = 0.2126 R + 0.7152 G + 0.0722 B`, then `(Llighter + 0.05) / (Ldarker + 0.05)`. The same numbers live in `ColorContrast` and are asserted by `UIAuditFixesTests`.

## P0

1. **Route chips (RootView).** Each chip label now has `.frame(minWidth: 44, minHeight: 44)` and `.contentShape(Capsule())` so the hit target is at least 44×44 pt. Accessibility labels and the selected trait are unchanged.

2. **Point-sheet Done and GPS center pin (RoutePointEditor).** Done is `.disabled(point == nil)`. When the sheet opens with no point and GPS is available, `setupCamera()` calls `apply(point:label: "Current location")`, which places the pin and enters center-pin (drag-to-adjust) mode so a point is actually set. Existing points still just begin adjusting. Search and long-press still replace the pin.

## P1

3. **Routes list chevron (RoutesView).** Each row is still a `Button` (so it keeps the button trait). A trailing `chevron.right` in `.tertiary` is `.accessibilityHidden(true)` so VoiceOver does not announce it twice.

4. **Info and dismiss hit targets.** The search-privacy info button (`RoutePointEditor`) and the result-card dismiss `x` (`DriveView`) use `.frame(minWidth: 44, minHeight: 44)` plus `.contentShape(Rectangle())`. The info button keeps its “About search privacy” label (and caption-sized icon, so Dynamic Type still scales it). The dismiss control has an accessibility label of “Dismiss”.

5. **Report police contrast (DriveView).** The fill is no longer a `Theme.warning` → 65% gradient. It is solid `Theme.reportFill` = sRGB (0.72, 0.14, 0.20), relative luminance **0.1162**. White (1, 1, 1), luminance **1.0000**, on that fill is **6.32:1** (WCAG AA for normal text needs 4.5:1). Before: white on `Theme.warning` (1.00, 0.36, 0.45), luminance **0.3011**, was **2.99:1**. The “Saves spot + time” caption no longer uses `.opacity(0.85)` (that blend over the old warning fill was about **2.54:1**); it is the same solid white, so **6.32:1** as well.

6. **Start drive contrast and size (DriveView).** The button uses `.controlSize(.large)` and an explicit `.foregroundStyle(Theme.onAccent)`. `Theme.onAccent` is sRGB (0.04, 0.05, 0.08) — the same RGB as `Theme.background`, luminance **0.0040**. `Theme.accent` (the mint fill) is (0.49, 0.96, 0.88), luminance **0.7494**. Dark text on mint is **14.81:1**. Before: default white-on-mint was **1.31:1**.

7. **Return trip on Save, not immediately (RouteEditorView).** “Add return trip” only sets a `wantsReturnTrip` flag. Cancel leaves no extra route. Save builds a `RouteEditPolicy.returnTrip` draft (name + `" (return)"`, swapped ends and labels) and inserts it then. The list context menu still inserts immediately — there is no Cancel there — using the same helper. `UIAuditFixesTests` covers the draft rule.

Accessibility labels and Dynamic Type on the touched controls were kept (chips still named and selected; Start drive still “Start drive”; info and dismiss as above; route rows still hint “Opens the editor for this route”).
