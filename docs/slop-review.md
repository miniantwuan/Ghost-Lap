# Ghost Lane copy review (slop + glanceability)

Date: Nov 4, 2026 · Reviewer: Slop Checker · No code edited.

Files reviewed (14): Views/RootView, DriveView, PlanView, HistoryView, DriveDetailView, SightingsView, RoutesView, RouteEditorView, Theme (EmptyStateView); Services/DriveCoordinator (notifications, status messages); Logic/SightingAnalyzer + TimeUtils (strings shown in UI); Info.plist; project.yml; README.md.
Not present: String Catalogs/Localizable, Live Activity/widget, CarPlay, onboarding flow, alerts/confirmationDialogs.

Overall: the copy is plain and specific. No hype words, emoji, TODO/lorem or em-dash overuse. The real problems are long text shown while driving and the different names used for the best run.

## Top fixes
1. Police notification title is long and ends in a "?" (DriveCoordinator.swift:327). Change to "Police spot ~400 m".
2. The warning card while driving stacks 3 lines (DriveView.swift:209-215). Make it one headline with a short subline.
3. The best run has 4 names: "ghost", "best run", "Best", "personal best" (plus "ghost (best run)"). Pick "ghost" for the racer and "best" for the time.
4. "Driving (auto-started)" title on the live card (DriveView.swift:137). Shorten to "Driving" with a small "Auto" tag.
5. The auto-start notification has two sentences (DriveCoordinator.swift:196). Use "Timing <route>".
6. The Drive tab's navigation title is "Ghost Lane" but the tab is "Drive" (DriveView.swift:55). The Police tab's title is "Police reports" and the Leave tab's is "Leave time". Make tab and title names match.
7. The Plan tab's confidence and advice lines are long, technical run-on sentences (PlanView.swift:78, 80, 90).

## High
- **DriveCoordinator.swift:327**: `"Police reported ahead? (\(…) m)"`. Shown mid-drive. The question mark sounds unsure, and the parenthetical slows reading. Rewrite: `"Police spot ~\(m) m"`. Body (SightingAnalyzer.swift:221, `"Reported \(place) on \(hits) of the last \(outOf) \(name)s, usually … – …."`) is fine for the lock screen, but could be shortened to `"3 of last 4 Tuesdays, 7–8 AM"`.
- **DriveView.swift:209 / 212 / 215**: `"Heads up: ~\(…) m ahead"` + analyzer summary + `"Based only on your own reports."`. That's three lines to read while driving. Rewrite headline as `"Police spot ~400 m"`. Show the summary in short form ("3 of last 4 Tue") and move the disclaimer to the Police tab, where it already appears (SightingsView.swift:126).
- **DriveCoordinator.swift:196**: title `"Ghost Lane started"`, body `"Timing \(route.name). Left the start area."` This arrives right as he pulls away. Rewrite: title `"Timing \(route.name)"`, no body (or "Auto-started").
- **DriveView.swift:137**: `"Driving (auto-started)"`. Rewrite: `"Driving"` plus a small `"Auto"` tag.
- **DriveView.swift:148-153**: `"\(delta) vs ghost"` / `"Ghost: \(total)"` are short and good. The delta is subheadline-sized next to a 54pt timer, though. Copy is fine; see ui-audit.md for size. Optional: `"+0:45 behind"` / `"-0:30 ahead"` reads faster than a bare sign.
- **DriveView.swift:241**: `"Logs your location and the time"` under the Report police button. Extra reading on a button meant for a single tap. Drop it while driving, or use `"Saves spot + time"`.
- **Naming (several files)**: `"Race your best run."` (DriveView:78), `"Your ghost (best run): …"` (DriveView:107), `"New personal best"` (DriveView:181), `"New best: …!"` (DriveCoordinator:241), `"Previous best"` (DriveView:193), `"Show ghost (best run) on map"` (DriveDetailView:50), `"BEST"` (HistoryView:127), `"Best"` (HistoryView:53, RoutesView:99). Pick one: "ghost" for the run you race, "best" for its time. Rewrites: `"Race your ghost."`, `"Ghost: 23m 10s"`, `"New best"`, `"Show ghost on map"`.
- **Info.plist:28 / project.yml:36** (WhenInUse): `"Ghost Lane uses your location to time your drive, show it on the map, and log police reports where you are."` Accurate and plain. Keep it. Optional tweak: `"…and save police reports at your spot."`
- **Info.plist:30 / project.yml:37** (Always): accurate (geofence start/end, background GPS, sighting warnings). Slightly long. Optional: `"Ghost Lane uses your location in the background to start and stop timing when you leave and arrive, record your route, and warn you near spots where you've reported police."` Make the same change in both files. Notification permission is requested in code (DriveCoordinator.swift:103), which needs no usage string.
- **DriveView.swift:88**: `"Ghost Lane needs location access to time your drives. Choose \"Always\" so it can detect when you leave and arrive, even with the app closed."` This is the only onboarding text. It's clear. Shorter: `"Location lets Ghost Lane time your drives. Pick \"Always\" to start and stop timing automatically."`

## Medium
- **DriveCoordinator.swift:241**: `"New best: \(…)!"`. This is the only exclamation mark in the app, and it lands in a notification while driving (when the car reaches the destination). Rewrite: `"New best: 23m 10s"`.
- **DriveView.swift:55**: navigationTitle `"Ghost Lane"` on the "Drive" tab (RootView.swift:11). Also `"Leave"` tab vs `"Leave time"` title (PlanView:33), and `"Police"` tab vs `"Police reports"` title (SightingsView:117). Rewrite: title `"Drive"`; or rename tabs to match.
- **PlanView.swift:78**: `"Low confidence: no \(type) drives close to this time of day, so this is a plain average of \(n) \(type) drives."`. Rewrite: `"Rough guess: average of \(n) \(type) drives, none near this time."`
- **PlanView.swift:80**: `"Typically within ±… Based on \(n) \(type) drives, weighted toward this time of day and the same weekday."`. Sounds like a spec. Rewrite: `"Usually ±4m. From \(n) \(type) drives near this time."`
- **PlanView.swift:90**: `"Depart … → arrive … (leaving now: …)"`. Dense. Rewrite: `"Leave 8:10, arrive 8:42. Now: 8:41."`
- **PlanView.swift:94**: `"Leaving now is as good as it gets for the next hour. Waiting won't get you there any earlier."` The two sentences say the same thing. Rewrite: `"Go now. Waiting won't help for the next hour."`
- **Templated empty states** (Theme.swift:79 EmptyStateView, used in DriveView:28, PlanView:24/52, HistoryView:28, RoutesView:17). Each one is an SF Symbol, a title and a subtitle. Three of them say `"No route yet"` with slightly different messages. Fine for a personal app. Consider a single "Add a route" button instead of telling him to go to another tab.
- **DriveView.swift:29**: `"Add your commute on the Routes tab. Ghost Lane will time every run and race your best one."` "Race your best one" is a bit fuzzy, since the app doesn't race; he does. Rewrite: `"Add your commute on the Routes tab. Every drive gets timed, and your best becomes the ghost."`
- **DriveView.swift:112**: `"…Start one and Ghost Lane will learn your commute."` "Learn" is vague. Rewrite: `"No drives yet. Start one to set your first ghost."`

## Low
- **DriveCoordinator.swift:219**: `"Route no longer exists; drive discarded."`. Rewrite: `"Route was deleted, so this drive wasn't saved."`
- **DriveCoordinator.swift:215**: `"Drive discarded (shorter than a minute)."`. Rewrite: `"Not saved: under a minute."`
- **DriveDetailView.swift:64**: `"Started automatically by the start geofence."` "Geofence" is dev wording. Rewrite: `"Auto-started when you left the start area."` (Also "geofence radius" at RouteEditorView:145. Use `"Start/end circle: \(r) m"`.)
- **DriveDetailView.swift:44**: `"No GPS breadcrumb was recorded for this drive."` "Breadcrumb" is internal wording. Rewrite: `"No route map for this drive."`
- **RouteEditorView.swift:65**: `"Set which point?"` reads awkwardly. Rewrite: `"Set point"`.
- **RouteEditorView.swift:227**: `"Search failed: \(error.localizedDescription)"`. This shows the raw system error. Acceptable. Optional: `"Search didn't work. Check your connection."`
- **SightingsView.swift:57**: the pattern rule explanation is long (`"…on at least 2 of the last 4 of the same weekday, within about an hour of each other."`). Rewrite: `"No patterns yet. A spot counts after 2 reports on the same weekday and time."` Check this against SightingAnalyzer before shipping; it must match the real rule (2 of the last 4).
- **SightingsView.swift:111**: `"Recent reports (swipe to delete)"`. Instructions in a section header. Rewrite: `"Recent reports"`, plus a footer hint.
- **RoutesView.swift:75**: `"Tip: …"`. The "Tip:" prefix is filler. Rewrite: `"Long-press a route to add the return trip with its own ghost."`
- **HistoryView.swift:80**: `"…or leave your start area with auto-detect on."` Fine.
- **README.md**: it's a build guide, not marketing. It has no slop. It uses en dashes as separators in the Features list (line 20: `"**Routes** – …"`). Consistent, low priority.
