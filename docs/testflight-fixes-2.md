# TestFlight fixes 2 (after 8becd4a)

Written 10 Nov 2026 (America/New_York) by the iOS developer. One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started. Anthony found the route UX on 8becd4a confusing; this pass streamlines it.

## 1. Routes tab

Radio circles are gone (they looked like a selection he could not explain). Rows are plain: name, start → destination, drive count, ghost time if there is one, and a driven distance only when countable runs have one (`RouteDistance`, never a straight-line guess). Tapping a row opens the editor; swipe to delete stays. The bottom “long-press to create a return trip” tip is gone. “Add return trip” lives on the edit screen and in the row’s context menu.

## 2. Route chips and auto-select

The menu/chevron card is now a horizontal row of tappable chips (Drive, Leave, and History share `RoutePickerBar`). The selected chip is highlighted; each chip is a button with an `.isSelected` trait and a label. On appear, and again when the first GPS fix arrives, `RouteAutoSelect` picks the route whose start is nearest the current location. A tap sets a scene-session flag so later fixes do not steal the choice. No location keeps a valid current selection or the first route; ties keep the current selection if it is one of the nearest. DriveCoordinator’s location manager was not changed.

## 3. New / Edit route

The “Set which point?” toggle and the extra Start/Destination summary rows are gone. The form is a Name field, then a Start row and a Destination row. Tapping a row opens a focused sheet: search, “Use my current location”, a map with a center pin to fine-tune, and Done. Long-press (or tap) still drops a pin. The keyboard still has Done and `.scrollDismissesKeyboard(.interactively)`. The search privacy note is one short line, with the full note behind an info button. Auto-detect and radius stay, kept compact. Edit also has “Add return trip”.

## 4. No straight-line miles

The “45 mi straight-line” text is removed everywhere it was shown. Distance appears only from real countable drives (median) or from a live/saved run’s GPS track (the Drive tab stopwatch card and a drive’s detail screen).
