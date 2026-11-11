# Deferred review fixes 1 (after 4effd9b)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Batch of leftover UI Auditor P1 items from `docs/ui-audit.md`, plus anything still open in `docs/ui-walkthrough-review.md` (those two files were not edited). Items already handled in TestFlight fix rounds 1–5 or `docs/ui-audit-fixes.md`, or made moot by When In Use / open-app-only tracking, are listed as skipped. One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

Every layout change was checked against rule 6.17 and `docs/device-walkthrough.md`: no new blank bands, no clipping, and single-purpose screens still fit a 6.1" phone (lists may scroll).

| Item | Status | Note |
|---|---|---|
| ui-audit P1-1. Driving-sized primary controls | Fixed | Remaining idle controls: **Start drive** is `minHeight` 60 with `.contentShape`; **Allow location** / **Open Settings** and empty-state **Add your commute** use `.controlSize(.large)` and `Theme.onAccent`. **Stop** was already 72 pt (P0 / TestFlight 3). **Discard** already lives in the 44 pt ellipsis menu with confirmation. Toolbar **+** already has an “Add route” label. |
| ui-audit P1-1. Result-card dismiss “x” | Skipped | Fixed as a 44 pt target in `ui-audit-fixes.md`, then made moot: the after-drive result is a sheet (`DriveSummarySheet`) with **Done**, not an in-flow card. |
| ui-audit P1-2. Report button contrast and caption | Skipped | Already fixed in `ui-audit-fixes.md`: solid `Theme.reportFill` (white 6.32:1), no faded caption. |
| ui-audit P1-3. Mint `.borderedProminent` labels | Fixed | Remaining mint fills now set `Theme.onAccent` (14.81:1): **Allow location**, empty-state CTA, and snackbar **Undo**. **Start drive** and **Stop** already had it from `ui-audit-fixes.md` / TestFlight 3. |
| ui-audit P1-4. Keep-dark contrast (secondary text, card stroke) | Fixed | `Theme.textSecondary` is 72% white (~9.76:1 on the background, up from ~6.4:1 at 58%). Card stroke is 15% white so cards separate in glare. Drive status footnotes use `textPrimary`. Covered by `UIAuditFixesTests`. |
| ui-audit P1-4. Sun / light / Increase Contrast mode | Needs Anthony | A day-mode or high-contrast palette, color-set variants, or a new settings toggle would change the locked dark identity. Not a policy/spend/account question in the strict sense, but it is a product-identity call, so it was not shipped here. |
| ui-audit P1-5. Drive screen shows too much while driving | Skipped | Already redesigned in `docs/testflight-fixes-3.md`: live follow-map, compact Elapsed / Distance / Ghost overlay, header and route chips hidden, inline title, 72 pt Stop, pinned Report. |
| ui-audit P1-6. Dynamic Type wrapping | Fixed | History Ghost / Average / Worst use `ViewThatFits` and stack at large sizes instead of clipping. Route-row meta (drive count, ghost, miles) uses `.caption` (not `caption2`) and wraps the same way. Empty-state icons use `.largeTitle` so they scale. Hero / live-stat numbers already use semantic or `@ScaledMetric` type from earlier rounds. |
| ui-audit P1-7. VoiceOver gaps | Fixed | Remaining gaps from the audit and the walkthrough review: route chips have a hint; locked route rows are disabled and say routes are locked (they no longer claim to open the editor); Report has an explicit label/hint and a “Location is off” hint when disabled; decorative `GhostShape` and empty-state icons are `accessibilityHidden`; Police pattern and report rows are `Button`s, not `onTapGesture`; History and Leave charts have spoken summaries; a ghost-delta sign flip posts an `AccessibilityNotification`. Earlier rounds already labeled Start/Stop, chips, report snackbar, Siri, and route rows. |
| ui-audit P1-8. Deletes without confirmation | Fixed | Routes, History drives, and Police reports use `.swipeActions(allowsFullSwipe: false)` plus a `confirmationDialog`. Route delete warns that its drives go too. Deleting a route during an active drive was already blocked (`DriveSafety.canEditRoutes`). |
| ui-audit P1-9. Stale status messages | Fixed | The Drive-tab footnote auto-clears after 6 s while the idle screen is visible (`StatusNoticePolicy`, unit tested) and is cleared when a drive actually starts. Failed police reports already use the snackbar from P0-3, not this footnote. |
| ui-audit P1-10. Hands-free police report | Skipped | Already shipped: `ReportPoliceIntent` / “Report police in Ghost Lap” (walkthrough review PASS; open-app-only, no Always tracking). A separate Lock Screen widget or Action Button *control* was not added — Siri and the in-app button cover the request. |
| walkthrough P0. Route chips 44×44 | Skipped | Already fixed in `ui-audit-fixes.md`. |
| walkthrough P0. Point-sheet Done disabled + GPS center pin | Skipped | Already fixed in `ui-audit-fixes.md`. |
| walkthrough P1. Routes disclosure chevron | Skipped | Already fixed in `ui-audit-fixes.md`. |
| walkthrough P1. Search-privacy info 44 pt | Skipped | Already fixed in `ui-audit-fixes.md`. |
| walkthrough P1. Flatten/darken report fill | Skipped | Same as ui-audit P1-2 / `ui-audit-fixes.md`. |
| walkthrough P1. Start drive size and label color | Skipped | Same as ui-audit P1-3 / `ui-audit-fixes.md` (this batch also gave it `minHeight` 60). |
| walkthrough P1. Return trip on Save, not immediately | Skipped | Already fixed in `ui-audit-fixes.md`. |
| walkthrough VO leftovers (chip hint, locked-row hint, report disabled reason) | Fixed | Folded into P1-7 above. |
