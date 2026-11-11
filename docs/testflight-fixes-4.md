# TestFlight fixes 4 (after 40fdb6f)

Written 11 Nov 2026 (America/New_York) by the iOS developer. Follow-up to Anthony’s screenshots of blank top bands and clipped History cards (`/workspace/feedback/r2-*.jpg`). One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

## Root cause

RootView is a plain `TabView`; each tab already owned its own `NavigationStack` (no nested stack around the tabs). The blank ~100 pt band on Drive, Leave and Routes was leftover **large navigation title** space:

- Drive used `.navigationBarTitleDisplayMode(.large)` while idle (and `.inline` only while driving).
- Leave (`PlanView`) and Routes set a `navigationTitle` but never set inline mode, so iPhone defaulted to large.
- `ghostScreen()` forces a visible navigation-bar background and hides the scroll content background. In that combination the large-title *text* often does not draw, but the layout still reserves the large-title region — an empty band under the status bar (and on Routes, under the `+` button, which lives in the bar itself).

History and Police already used `.inline`, which is why they did not show the same band.

A related foot-gun: `safeAreaInset(edge: .top)` with an `if` that draws `EmptyView` when inactive (store-problem banner on `GhostLaneApp`, locked-routes banner on Routes) can leave a strip on some iOS versions. Those insets now apply only when there is something to show.

## 1. Shared compact chrome

`View.ghostChrome(title:)` applies `ghostScreen()`, `navigationTitle`, and `.navigationBarTitleDisplayMode(.inline)`. Every tab uses it: **Drive**, **Leave**, **History**, **Police**, **Routes**. Routes still puts **+** in `.topBarTrailing` on that same title row. The same chrome is on the route editor, the start/destination point sheet, and the after-drive summary (`DriveDetailView` / fallback sheet).

## 2. History cards and the chart gap

`StatTile` (used for Ghost / Average / Worst, and on the drive summary) now sizes to its content: `fixedSize(horizontal: false, vertical: true)` on the value, the stack, and the card, plus the existing padding and `minimumScaleFactor`. The History row no longer uses zero insets that let the list clip the card bottoms.

Ghost / Average / Worst and the chart picker were in two `Section`s, so inset-grouped list spacing created the empty gap under “1 drive counted”. They are now one section, so the count sits directly above **By departure time** / **Over time**.

## 3. Other screens

Walked Drive (idle and driving), Leave, History, Police, Routes, New/Edit route, the point sheet, and the after-drive summary. Titles are inline; no extra top `Spacer` or always-on top inset. The Drive tab’s report button remains a bottom inset (it always has content).
