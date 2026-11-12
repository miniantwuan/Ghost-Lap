# Ghost Lap device walkthrough

A short hands-on checklist for a new TestFlight build on Anthony’s iPhone. The user-facing name is Ghost Lap. The app tracks only while it is open (When In Use location, never Always). Written 11 Nov 2026 (America/New_York); summary heat map, stretch chips, leftover-space, and look-2 (palette, casing, highlight) notes updated 12 Nov 2026.

## First launch

- Open the app. It should go straight to the tabs, not sit on “Waiting for your phone to unlock...”. (A brief “Starting...” flash is fine.)
- The system location prompt should appear and ask for While Using the App. Do not expect an Always option.
- If location was already decided on an earlier build, the prompt will not appear again. The Drive tab still has an “Allow location” / “Open Settings” card if access is off.

## Layout (every screen)

- The tab bar is **History**, **Plan**, **Drive**, **Reports**, **Routes**, in that order. **Drive** is in the center, with a larger filled car icon, and is the tab the app opens on. Each tab has a compact inline title immediately under the status bar with those names. There must be no blank band (~100 pt of empty nav / large-title space) above the first content.
- Routes keeps its **+** on the same title row as “Routes”. The first route card sits a few points under that title row — there must not be a leftover ~50 pt empty band (rule 6.17(a)). History and Reports lists use the same tight list spacing.
- Sheets (new/edit route, start/destination point, after-drive summary) also use a compact inline title with no extra top spacer.
- Cards are fully visible: titles and values are not clipped against the card border. On History, Ghost / Average / Worst show their full padding, and there is no empty gap between “N drive(s) counted” and the **By departure time** / **Over time** toggle.
- No content is hidden behind the tab bar or the bottom safe area (home indicator).
- A single-purpose screen fits on one 6.1" iPhone (about 844 pt tall) without scrolling, unless that screen holds a list (History’s All drives, Routes, Reports, and the route editor / point-sheet forms).

## Add a route

- On Drive, Routes, Plan, or History, when there is no route yet, tap **Add your commute** (or + on Routes).
- Type a name. The field is labeled **Route name** (placeholder “Home to work”).
- Tap **Start**. Search an address, tap **Use my current location**, or touch and hold the map to drop a pin. If GPS is already available, the sheet opens with a pin on your current location so **Done** is enabled. **Done** stays off until a point is set. Drag the map to fine-tune; the pin’s position is what is saved.
- Tap **Destination** and do the same.
- Each row should then show the address, or “Dropped pin” / “Current location” / coordinates if there was no address.
- Save. Start/end circle size and auto-detect are in a compact section at the bottom; leave them if you do not need to change them.

## Edit a route and add a return trip

- On Routes, tap a row (not a radio circle — there aren’t any). The editor opens. Swipe left still deletes, after a confirmation that the route’s drives go with it.
- Change the name, start, or destination the same way as above. Past drives stay on the route and keep their times.
- **Checkpoints**: in the editor, tap **Add checkpoint**, then search, use your location, or touch and hold the map, same as Start and Destination. A checkpoint is a split on the drive summary (versus your ghost if you have one). Swipe to delete. Save stores them with the route.
- Tap **Add return trip**. It is only queued: **Cancel** leaves no extra route. After **Save**, a reversed copy named “<name> (return)” appears in the list. The row’s long-press menu still adds a return trip immediately (there is no Cancel there).
- A **Segments** section sits under the routes, including when it is empty. It explains: “Time any stretch of road. Ghost Lap times every drive that passes through it, so you can see which way is fastest.” Each row shows the name, the best time, and how many drives were timed. Tap a row for the ranked list of every saved drive that passed that stretch, with dates and routes. Rename in the detail; delete asks for confirmation. Rename and delete are locked while a drive is being timed; viewing is not.

## Switch route

- On Drive (and Plan / History) the routes are a horizontal row of chips. The selected chip is highlighted.
- Tap a chip to switch. That choice should stick for the rest of this session, even if you move closer to another start.
- After a fresh launch, with location on, the chip whose start is nearest you should be selected before you tap anything.
- With no location fix yet, the last selection (or the first route) stays until a fix arrives.

## Start a drive

- On Drive, with a route selected and location allowed, tap **Start drive**. The screen becomes a live map that follows you and draws the path as you go. It does not pan or zoom while you are driving (so it stays glanceable). The saved route's start and destination stay on the map for the whole drive (the same start flag and checkered finish pin as the after-drive summary). Existing checkpoints and segment pins along the route are shown too, and any police report you have saved along this route (and any you log during this drive) appears as a shield pin in police red — only police markers use that red, and they stay on this phone. A report you place during the drive shows up at that spot right away and stays for the rest of the run. The pins are not tappable and do not sit over **Stop**, the ghost numbers, **Report police**, or a Siri / voice prompt; they are just marks on the map.
- If you start manually while still outside the start circle (or before GPS has a fix), the overlay shows **Waiting for start point**. Timing and the official track used for the ghost and the summary begin when the car first enters or passes the start, not at the button press. If you are already in the start circle, timing begins at the tap, as before. Auto-start is unchanged: it still begins when you leave the start circle. **Stop** while waiting discards the wait; nothing is saved. Waiting is not a pause and is not away time — leaving Ghost Lap or locking the phone does not cancel the wait or start a pause clock.
- The overlay at the top shows **Elapsed**, **Distance** so far, and **Ghost**. The Ghost number is the signed gap against your ghost at the same distance along the route (same alignment as the after-drive summary), smoothed so it updates about once a second without jitter. It reads “ahead of ghost” / “behind ghost” / “even with ghost”, plus a small up or down chevron when the current stretch is gaining or losing time. On a first run (no ghost yet) it shows “First run, setting your ghost” instead of a number. Type is large; no tapping is needed. Ahead and a gaining chevron are green; behind and a losing chevron are amber — never the same red as a police warning or **Report police**. VoiceOver speaks a meaningful change (including going from ahead to behind), not every GPS tick.
- **Stop** is the large button at the bottom of the map. **Report police** stays pinned above the tab bar.
- Once timing has begun, leaving Ghost Lap (true background) or locking the phone so the app is off-screen pauses or ends the run (under 15 s ignored; up to 5 min paused and not ghost-eligible; over 5 min discarded). While **Waiting for start point**, that rule does not apply. Brief on-screen interruptions — Control Center, banners, Notification Center, Siri, an incoming-call UI, or the auto-lock dim — do not pause the run. A short highway-speed gap between GPS fixes does not exclude the run either; a long hole in the path (about 5 minutes and a real jump) does.
- Stop saves a real arrival; away from the destination you get Save anyway / Discard / Keep driving.

## After a drive

- When a run is saved, a summary sheet opens: the route drawn as a smooth speed heat map scaled to *this drive* (roughly the 5th–95th percentile of its speeds). Speeds are median-smoothed. For color, they then get a distance-based Gaussian (σ about 140 m, a 300–400 m window, no lag) so a few mph of GPS jitter does not flicker green and cyan along a cruise; a real slowdown longer than about 0.2 mi still shows as warm. The 5th–95th percentile scale uses those color-smoothed speeds so the ramp still spans the painted range. The tortoise slowest-stretch marker still uses a shorter 100 m average. The line is a true along-path gradient colored about every 50–100 m (or every GPS point). Colors are a classic high-contrast ramp: deep red-orange (`#E8501E`, more orange than the police red, which stays reserved for police) → orange → yellow → green → cyan → blue, interpolated in OKLab. Slow is warm, mid (around 65 on a typical commute) is green, fast is cyan/blue — 70 mph and 86 mph should look clearly different. The legend is the same ramp, a smooth gradient with miles per hour at each end, and the middle if it fits — not “Slow” / “Fast”. The line is thin, with a dark opaque casing (about 2 pt wider, #0B0F14) so it reads on the map. It is drawn in a view over the map, not as a MapKit overlay, so it stays sharp and the same width while you pinch and pan — it should not go fuzzy or shrink to “fit” the road. The base map is the muted standard style so terrain greens do not compete. Rounded ends only at real gaps, not between pieces. A small tortoise marker can sit on the slowest sustained stretch.
- The whole path fits on the map on load, with padding — a long drive should not run off the left, right, or top. **Time**, **Distance**, **Average**, **Top speed**, and the result vs the ghost (“New ghost”, “Vs ghost”, or “Not counted”) sit under the map. The map fills leftover height so there is no blank band under **Don't count this run** / **Count this run**, and nothing sits behind the tab bar (from History) or the home indicator (on the sheet).
- Under that result, a compact row of 4–8 stretch chips shows time gained or lost versus the ghost (or the previous ghost, if this run just became the new one). Alignment is by distance along the route, not by clock time. Ahead is green; behind is amber — not police red. Differences under half a second show as 0:00. Tap a chip to update the line under the row (for example “Stretch 3 · +0:22 behind ghost”), highlight that stretch on the map, and zoom the map to fit it. The selected stretch keeps its own per-point heat colors, at the same width or about 1 pt wider, with a thin white halo (not a flat periwinkle band, and not blobby ends). The rest of the drive dims to about 38% opacity, still visible. Tap the same chip again, or **Whole drive** on the map, to go back to the full path. The map should not blink or rebuild when a chip is tapped. The worst-losing stretch is selected for the readout by default but is not auto-zoomed — the first view is the whole drive.
- If this run is your first ghost, or there is no ghost (or not enough route) to compare, there is no empty chip row and no blank band: the standing line already says this is your ghost, or a short “No ghost to compare yet.” / “Not enough route to compare stretches.” line appears.
- If this run took a different turn from the usual path (a sustained departure of about 350 m, not a brief GPS wobble), a compact row under the standing card compares the time from the split to the rejoin against your best on the other branch: “Beat your best by 0:12” in green, “0:12 behind your best” in amber, or “Even with your best.” Ahead is green; behind is amber — never police red. The copy does not say “race” and does not mention mph. The row is one line, so the summary still fits one 6.1" screen without scrolling. If this run stayed on the usual path, the row is omitted (no blank band). Taking a different turn never replaces this route's ghost, its Ghost / Average / Worst, or its stretch comparison; the usual path's best is unchanged.
- A compact row under the stretch chips has **Make a segment** and **Segments**. Tap **Make a segment**: a one-line hint reads “Tap where the segment starts, then where it ends.” The first tap on the path sets a green Start pin (snapped to the drive's line); the second sets the End pin and highlights the stretch between them. Then a name field opens, prefilled (Segment 1, …), with **Save** or **Cancel**. Only one segment is in progress at a time. Taps are debounced so one tap is one pin — this is not a long-press. A tap off the line is ignored (“Pin needs to be on the drive's line.”); a second tap too close to the start stays in placing and asks you to tap farther along. **Cancel** leaves the mode without saving. VoiceOver has a “Drop a pin on the path” action at the map center, while placing. Pin placement is only on this summary map, not the live drive map.
- Tap **Segments** for every saved segment (name, best time, how many drives were timed) and checkpoint splits versus the ghost (ahead is green, behind is amber — never police red). The sheet explains: “Time any stretch of road. Ghost Lap times every drive that passes through it, so you can see which way is fastest.” Tapping a row shows the ranked times with dates and routes. Rename in the detail; delete asks for confirmation. Every saved segment appears in this list immediately, including ones this drive did not get a time for. The details open in a sheet so the summary itself still fits one screen and does not scroll.
- A “Count this run” action on a not-counted summary (with a short confirm) makes the run eligible — and the ghost, if it's the best. The reverse, “Don't count this run”, takes a bad run out. The screen still does not scroll.
- The screen does not scroll. The inline title is the date and leave–arrive times (for example “Wed, Nov 11 · 6:50–7:35 AM”). There is no “Started manually” line and nothing sits under the home indicator.
- The same summary is later available from History → **All drives** → tap a drive. It still does not scroll, and nothing sits under the tab bar. The map fills leftover height.
- Tap **Done** (or swipe down) to close the sheet. The Drive tab goes back to the ready card with no leftover “New ghost” card and no empty gap above **Report police**.
- A short status note on Drive (for example after a discarded run) uses readable text and clears on its own after a few seconds, or when you start the next drive.

## History

- The title is a compact inline “History”, with the route chips directly underneath. There should not be a large empty band above the chips.
- Ghost / Average / Worst cards sit fully inside their rounded rectangles (the times are not sitting on the bottom border). “1 drive counted” is directly above the **By departure time** / **Over time** toggle, with no empty gap.
- The chart and **All drives** follow below. On **By departure time**, weekdays are circles, weekends are diamonds, and the ghost is a plus; a short legend sits under the plot. **Worst** is amber (the same “slower” color as behind-ghost), not police red. Tapping a drive opens the speed-map summary (inline title with weekday, date and leave–arrive times; no scrolling; nothing under the tab bar; heat map, mph legend, and stretch chips as above). Swiping a drive to delete asks for confirmation (a full swipe does not delete it immediately). At very large text sizes the Ghost / Average / Worst tiles stack instead of clipping.
- If any counted drive on this route took a different turn, a **Paths** section lists the usual path and each alternate, with its best time and how many drives were timed. The section does not appear when every run stayed on the usual path (no blank band). An alternate is labeled **ALTERNATE** in **All drives**; only a usual-path best shows **GHOST**. Ghost / Average / Worst and the chart still use only usual-path counted drives, so a faster shortcut cannot become the ghost.

## Report police

- On Drive, tap **Report police**. A logged report shows a snackbar with Undo, and a police-red shield pin appears on the live map at that spot and stays there for the rest of the drive. The report stays on this phone. If location is off, the button is dimmed; VoiceOver explains that location is off.
- If the phone is locked in a way that blocks protected data, you should hear or see “Unlock your phone to log a report.” and nothing is written.
- Siri: “Report police in Ghost Lap”. Same rules as the button (the app opens, then logs). The spoken result should confirm or explain a refusal, without a coordinate.

## Reports tab

- The tab label and the screen title are **Reports** (this used to be Police). The map is tall (about half the screen). You can pan and zoom. The arrow control recenters on you. VoiceOver on the map is “Reports map”.
- Each of your reports is a shield pin. Tapping a row under **Recent reports** (or a recurring pattern) jumps the map to that spot. Swiping a report to delete asks for confirmation.

## Keyboard

- In the name field or the address search field, swipe down on the form to dismiss the keyboard, or tap the keyboard **Done** button.
- In a start/destination sheet, Done in the navigation bar closes the sheet; keyboard Done only dismisses the keyboard.
