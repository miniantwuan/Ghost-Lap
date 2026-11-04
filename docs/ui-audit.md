# Ghost Lane UI audit: safe, glanceable use while driving

Reviewer: UI Auditor. Date: Nov 4, 2026 (America/New_York). Task 3a in TRACKER.md.

## Scope

**Static review only.** The app was not compiled, run, or opened in a simulator. I read `GhostLane/Views/*` (all 9 files) plus `DriveCoordinator.swift`, `TimeUtils.swift`, `GhostLaneApp.swift`, `Info.plist` and the two color assets for context. No code was changed.

What this means for confidence:

- **Contrast ratios are computed** from the literal RGB/opacity values in `Theme.swift` using the WCAG 2.x formula. They assume the sRGB values are what is displayed. Real screens, brightness and glare are not measured.
- **Tap-target and layout sizes are estimates** from frames, padding and default text styles. I did not measure rendered sizes. Where SwiftUI's default control sizing decides the result (`.borderedProminent` with no `.controlSize`), I say so.
- **Not verifiable without a device:** whether the report button is on screen without scrolling on a given iPhone, how system buttons color their labels on a mint tint, VoiceOver's actual spoken output, Dynamic Type breakage, and the Map and Chart views.
- Items marked **(unverified)** depend on one of those. Everything else is read directly from the code.
- Line numbers refer to the files as they stood on Nov 4, 2026.

## Summary

| Priority | Count |
|---|---|
| P0 (unsafe while driving or blocking) | 5 |
| P1 (high) | 10 |
| P2 (polish) | 8 |

Computed contrast, from `Theme.swift` (all text pairs pass WCAG AA 4.5:1):

| Pair | on `background` (0.04, 0.05, 0.08) | on `card` (0.08, 0.10, 0.15) |
|---|---|---|
| `textPrimary` (white 94%) | 17.1 | 15.5 |
| `textSecondary` (white 58%) | 6.9 | 6.6 |
| `accent` mint | 14.8 | 13.3 |
| `ghost` violet | 7.5 | 6.8 |
| `warning` red | 6.5 | 5.8 |
| `good` green | 13.8 | 12.4 |

Failing or weak pairs:

- White on `Theme.warning` (report button gradient start): **2.99:1**.
- White at 80% on `warning` (report button caption): **2.40:1**.
- White on the gradient's far end (`warning` at 65% over background): 5.9:1 for the title, 4.4:1 for the caption.
- White on `accent` mint (possible default label color of `.borderedProminent`): **1.31:1** (unverified, see P1-3).
- `card` against `background`: only 1.11:1. The 7%-white stroke on the card is 1.21:1.

---

## P0: unsafe while driving or blocking

### P0-1. "Discard" sits beside "Stop" on the active-drive card, same size, no confirmation
- **File:** `DriveView.swift:160-173` (calls `coordinator.cancelDrive()` at :162)
- **What's wrong:** Two equal-width `.bordered` / `.borderedProminent` buttons side by side. The destructive one deletes the in-progress drive with a single tap and no confirmation. Both are default control size with `.padding(.vertical, 6)`.
- **Why it matters:** The driver will reach for "Stop" at the end of a drive, usually in a hurry or while turning. A mis-tap throws away the whole run, which may be the new ghost.
- **Fix:** Put only a big Stop on the active card. Move Discard behind a "..." menu and a `confirmationDialog`. Block it while moving.
  ```swift
  Button { coordinator.finishDrive() } label: {
      Label("Stop", systemImage: "stop.fill")
          .font(.title2.weight(.bold))
          .frame(maxWidth: .infinity, minHeight: 72)
  }
  .buttonStyle(.borderedProminent)
  .controlSize(.large)
  // Discard: a small Menu in the card header, then
  // .confirmationDialog("Discard this drive?", isPresented: $confirmDiscard) { Button("Discard", role: .destructive) { coordinator.cancelDrive() } }
  ```
- **Effort:** S

### P0-2. The report button is the last item in a scrolling stack, so it moves and can fall off screen
- **File:** `DriveView.swift:19-53` (ScrollView/VStack; `reportButton` at :45; warnings at :42-44; result card at :39-41)
- **What's wrong:** The one-tap report is placed after the header, permission card, route picker, active/idle card, result card and every warning card. None of these are fixed. Cards above it appear and disappear: `lastResult` on arrival, and `coordinator.warnings`, which are inserted just before the button. Each one pushes the button down. A police-ahead warning is the moment the driver is most likely to reach for it. Whether it fits on one screen is **unverified**. Estimated heights: the active card is about 250 pt, the button about 130 pt, plus header, picker and large title. A warning card (about 110 pt), a result card, or any larger Dynamic Type size will likely push it below the fold.
- **Why it matters:** The key one-handed action must be in the same place every time, so the thumb can find it without looking. A layout that shifts can make the thumb land on something else.
- **Fix:** Pin it outside the scroll content, above the tab bar, so it never moves.
  ```swift
  ScrollView { /* cards */ }
      .safeAreaInset(edge: .bottom, spacing: 0) {
          reportButton
              .padding(.horizontal, 16)
              .padding(.vertical, 8)
              .background(Theme.background)   // don't let scrolled cards show behind it
      }
  ```
  Keep warnings inside the scroll area, or put them in a fixed banner above the button so nothing shifts under the thumb.
- **Effort:** S

### P0-3. The report has no undo, no debounce, and weak feedback
- **File:** `DriveView.swift:222-256` (action), `:57-67` (toast), `:228-231` (toast timer), `DriveCoordinator.swift:294-305` (`reportPolice`, no undo API)
- **What's wrong:**
  - A tap inserts a `PoliceSighting` and saves it immediately. Nothing can undo it: the only deletion is a swipe in the Police tab (`SightingsView.swift:104-109`), which you can't safely use while driving.
  - There is no debounce, so a double tap inserts two sightings at the same spot. That inflates the cluster counts and `totalReports` the app shows.
  - The confirmation toast appears at the **top** of the screen, far from the thumb and the button, on `.ultraThinMaterial` with `.subheadline` text. It disappears after 1.8 s.
  - The `Task.sleep` at :229 is never cancelled, so a second report within 1.8 s hides its own toast early.
  - The failure path (:232-234) gives only a haptic. The reason, "No GPS fix yet.", appears as a `.footnote` under the button (:46-50), likely off screen.
  - The toast is not announced to VoiceOver.
- **Why it matters:** A one-tap action needs a quick way back. A false report corrupts the pattern data, and the driver can't fix it until stopped. The driver also needs to know it worked without hunting at the top of the screen.
- **Fix:**
  - Add `coordinator.undoLastReport()` (delete the sighting just inserted, then `refreshPatterns()`). This is a new API.
  - Show a bottom snackbar directly above the report button for about 5 s, with a big "Undo" button (at least 60 pt tall).
  - Debounce taps within about 3 s.
  - On failure, show the same snackbar ("No GPS yet, nothing logged").
  - Post `AccessibilityNotification.Announcement("Police report logged. Double tap to undo.").post()`.
  - Replace the `Task.sleep` with a cancellable `@State` task or `.task(id:)`.
- **Effort:** M

### P0-4. Route editor, keyboard and map-tap editing are reachable while a drive is active
- **File:** `RoutesView.swift:56-63` (toolbar "+"), `:29-41` and `:43` (swipe/context "Edit"), `:65-73` (sheets); `RouteEditorView.swift:62` (name `TextField`), `:72-75` (search `TextField`), `:129-133` (map-tap), `:144` (`Stepper`). Nothing in `Views/` checks `coordinator.active` (grep: the only `speed` hit in Views is a label in `DriveDetailView`).
- **What's wrong:** The tab bar stays live during a drive, and drives can auto-start when you leave the start geofence, so the app may be recording while the driver is moving. Any tab is one tap away. In Routes the driver can open the editor, which pops the keyboard and runs a live address search. No gate is based on `coordinator.active` or GPS speed.
- **Why it matters:** Typing while moving is the most dangerous interaction in the app. The README says the app is for people who drive the same route daily, and it auto-starts, so this is a realistic path.
- **Fix:** Gate on drive state, and ideally speed too (`lastLocation?.speed > ~2 m/s`). Disable the entry points and say why.
  ```swift
  // RoutesView
  private var locked: Bool { coordinator.active != nil }
  Button { showingNew = true } label: { Image(systemName: "plus") }
      .disabled(locked)
      .accessibilityLabel("Add route")
  .safeAreaInset(edge: .top) {
      if locked { Text("Pull over to edit routes.").font(.callout).padding(8) }
  }
  // Apply the same guard to "Edit", "Create return trip" and "Delete" actions, and to RouteEditorView itself (dismiss if active becomes non-nil).
  ```
  Consider a dedicated driving mode that replaces the TabView with just Drive. Auto-start already knows when you're driving.
- **Effort:** S (gate) / M (driving mode)

### P0-5. The ghost delta is the smallest, dimmest text on the drive screen, and the stopwatch is the biggest
- **File:** `DriveView.swift:138-143` (stopwatch, `.system(size: 54, weight: .bold, design: .rounded)`), `:144-158` (distance + delta row at `.subheadline.weight(.medium)`, about 15 pt)
- **What's wrong:** The thing the app exists for, "am I ahead of or behind my ghost", is rendered at about 15 pt in the same row as distance, behind an inherited `textSecondary` modifier (the delta label overrides it with green or red). The elapsed stopwatch gets 54 pt and the app's strongest accent color. The delta shares an `HStack` with distance and a `Spacer`, so at large type it wraps or truncates. The tiny `timer` icon adds nothing.
- **Why it matters:** A driver gets about one second per glance. The number they want must be readable at that glance, with the biggest type and highest contrast on the screen. Today the glance lands on elapsed seconds that tick every second and tell the driver nothing about the ghost.
- **Fix:** Make the delta the hero and the stopwatch secondary. Keep the sign (the code already uses `+` and `-`, so it's not color-only, which is good).
  ```swift
  if let delta = coordinator.ghostDelta {
      Text(TimeUtils.signedDeltaString(delta))
          .font(.system(size: 72, weight: .heavy, design: .rounded))
          .monospacedDigit()
          .minimumScaleFactor(0.6).lineLimit(1)
          .foregroundStyle(delta <= 0 ? Theme.good : Theme.warning)
      Text(delta <= 0 ? "ahead of ghost" : "behind ghost")
          .font(.title3.weight(.semibold))
  }
  Text(stopwatch).font(.title.weight(.semibold)).monospacedDigit()   // demoted
  ```
  Use `Font.system(size:relativeTo:)` or `@ScaledMetric` for the big size (see P1-6). Move distance to a quiet footer line.
- **Effort:** S

---

## P1: high

### P1-1. Primary drive controls are default-sized buttons, not driving-sized
- **File:** `DriveView.swift:116-125` (Start drive), `:161-172` (Discard/Stop), `:91-92` (Allow location), `:183-187` (dismiss result), `RoutesView.swift:58-62` ("+")
- **What's wrong:** Start, Stop and Discard use `.buttonStyle(.bordered/.borderedProminent)` with no `.controlSize`, plus `.padding(.vertical, 6)` around a `.headline` label. My estimate is roughly 40-50 pt tall (unverified). That is around the 44 pt minimum, not the 60 pt or more wanted while driving. `.padding` is inside the label, so it is inside the tap area, which is fine. The "x" dismiss on the result card is an `Image(systemName: "xmark.circle.fill")` at default size (about 17-22 pt) with no padding or frame. It sits in the same card as the result time and is well under 44 pt. By contrast the report button is large (about 130 pt tall).
- **Why it matters:** A tap while the car moves has more error than a stationary tap, so the controls need more size.
- **Fix:** Give every in-drive control `.controlSize(.large)` plus `minHeight: 60` (72 for Stop), and add `.contentShape(Rectangle())` on custom labels. Give the dismiss button a 44 pt frame:
  ```swift
  Button { coordinator.dismissResult() } label: {
      Image(systemName: "xmark.circle.fill").font(.title2)
          .frame(width: 44, height: 44).contentShape(Rectangle())
  }
  .accessibilityLabel("Dismiss")
  ```
- **Effort:** S

### P1-2. Report button text contrast fails in places, and it uses small text
- **File:** `DriveView.swift:236-251`
- **What's wrong:**
  - White text over a gradient from `Theme.warning` (top-leading) to `warning` at 65% opacity. White on the start color is **2.99:1** and the 80%-white caption (`.caption`, `.opacity(0.8)`, :241-243) is **2.40:1**, so that caption fails. The title (`title3.bold`, about 20 pt bold) is just under the 3:1 large-text threshold at the start color.
  - The gradient makes the button lighter in one corner, which is the exact corner where the title sits.
  - The `.caption` line is the smallest text on the screen, and there's no need for it every time ("Logs your location and the time" is explained once in Police).
  - The disabled state (:254-255) is `opacity(0.4)` and does not tell the user why.
- **Why it matters:** The report button is the one control whose label must be legible in a moment of glare.
- **Fix:** Use a flat, darker red with white text, or use `Theme.background` text on the light red. Drop the caption or move it to the accessibility hint. Show a disabled reason ("Location off, tap Allow") instead of silent fading.
  ```swift
  .background(Color(red: 0.78, green: 0.10, blue: 0.20), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
  // white on (0.78, 0.10, 0.20) is about 6:1 (re-check when finalizing)
  ```
- **Effort:** S

### P1-3. `.borderedProminent` buttons on a mint tint likely have unreadable labels (unverified)
- **File:** `GhostLaneApp.swift:31` (`.tint(Theme.accent)`), buttons at `DriveView.swift:92`, `:125`, `:172`
- **What's wrong:** The app tints globally with light mint (`accent`, luminance about 0.8). On iOS, a `.borderedProminent` button's label defaults to white. White on this mint is **1.31:1**. I can't run it to confirm, and the system may adapt the label color. If it doesn't, Start drive and Stop, the two main controls, are close to invisible.
- **Why it matters:** Primary control legibility.
- **Fix:** Set the label color explicitly so it doesn't depend on the system. `Theme.background` on mint is 14.8:1.
  ```swift
  Label("Start drive", systemImage: "play.fill")
      .foregroundStyle(Theme.background)
  ```
  Or define one shared `PrimaryDriveButtonStyle` that sets background, foreground, `minHeight`, corner radius and pressed state, and use it everywhere.
- **Effort:** S

### P1-4. Dark-only palette, hardcoded colors, and no sunlight or contrast adaptation
- **File:** `Theme.swift:5-13` (all literal RGB), `GhostLaneApp.swift:30` (`.preferredColorScheme(.dark)`), `Info.plist` (`UIUserInterfaceStyle = Dark`), plus literals at `DriveView.swift:245` (`.white`), `SightingsView.swift:33,36`, `PlanView.swift:134,144`, `HistoryView.swift:181`, `RouteEditorView.swift` (system Form colors)
- **What's wrong:**
  - Nothing adapts. The app is locked to dark, so there is no light/day mode. Every color in `Theme` is a literal `Color(red:green:blue:)` or `Color.white.opacity(...)`, not an asset color with Any/Dark/High-contrast variants.
  - This is consistent (no half-adapted states), but it means no day mode and no response to the Increase Contrast setting (`colorSchemeContrast` is not read anywhere in `Views/`).
  - Computed text contrast is fine on paper (6.6 to 17:1). In direct sun, though, a dark UI with 58%-white secondary text and a card that differs from the background by only 1.11:1 will wash out, and the surfaces are separated only by a 1.21:1 stroke. Glance text should be well above AA.
  - The chart grid lines are `Color.white.opacity(0.08)`, nearly invisible.
- **Why it matters:** Glare is the main legibility threat in a car. Darkness is a fair choice for night driving, but the glance elements need maximum contrast, not minimum AA.
- **Fix:**
  - Keep the dark identity if intended, but move the palette to a color set or `Color(uiColor:)` with high-contrast variants.
  - Raise `textSecondary` to about 0.72 (about 9:1 on card).
  - On the Drive tab, use `textPrimary` for anything the driver must read.
  - Offer a high-brightness "sun" variant (black on white, or white on solid black with bold) via a setting or `@Environment(\.colorSchemeContrast)`.
  - Lighten card separation (`card` closer to (0.12, 0.14, 0.20), or a stroke at 0.15).
- **Effort:** M

### P1-5. The drive screen shows too much while driving
- **File:** `DriveView.swift:20-50`, `:55` (large "Ghost Lane" navigation title), `:73-83` (header), `:32` (route picker), `:127-130`, `:206-220`, `:46-50`
- **What's wrong:** During an active drive the screen can contain: large navigation title, a ghost logo with a tagline ("Race your best run."), permission card, route picker menu, the active card (section title, stopwatch, distance, delta, 2 buttons), a result card, warning cards (3 text styles each, a full sentence from `analyzer.summary`), the report button with its own caption, and a `.footnote` status line. That's about 6 to 8 separate blocks and 10 or more text items. The tagline, the logo and the route picker have no job once a drive is running (changing the picked route mid-drive does nothing to the active drive). The stopwatch ticks every second (`TimelineView(.periodic(from: .now, by: 1))` at :138), which is a constant eye magnet. `"0:12:05"` always shows a leading "0:" hour (`TimeUtils.swift:54-60`).
- **Why it matters:** Each extra element costs glance time, and a driver gets about one 1 to 2 s glance at a time.
- **Fix:** When `coordinator.active != nil`, switch to a driving layout:
  - Show only: delta (hero), elapsed time (secondary), pinned Report, pinned Stop.
  - Hide the header, route picker, tagline and distance.
  - Use `.navigationBarTitleDisplayMode(.inline)` or hide the bar.
  - Keep warnings as one short line ("Police reported ~300 m ahead, Tue 7-8 AM") with a bold distance.
  - Show minutes:seconds under an hour; update the delta only when the displayed value changes.
- **Effort:** M

### P1-6. Dynamic Type: fixed sizes, truncating tiles, cramped rows
- **File:** `DriveView.swift:140` (`.system(size: 54)`), `:190` (`size: 34`), `:238` (`size: 34`), `Theme.swift:87` (`size: 40`); `Theme.swift:72-73` (`StatTile` value: `minimumScaleFactor(0.7)` + `lineLimit(1)`); `HistoryView.swift:52-56` (three StatTiles in an `HStack`); `DriveDetailView.swift:55` (two flexible columns); `DriveView.swift:144-158` and `RoutesView.swift:96-104` (multi-item `HStack`s)
- **What's wrong:**
  - Fixed point sizes on the stopwatch, result time, report icon and empty-state icon. None use `relativeTo:` or `@ScaledMetric`, so they ignore the Dynamic Type setting. (Some of this is intentional for a hero number, but it should still scale in a controlled way.)
  - `StatTile` and the History best/average/worst row force one line and shrink to 70%. Three tiles side by side with values like "1h 12m" will truncate at accessibility sizes, and the value text is the data.
  - `RoutesView` packs drive count, best time and distance into a single `HStack` of three `caption2` items. It will wrap badly or truncate at large sizes.
  - Section titles and tiles use `caption` and `caption2` (11-12 pt), uppercase with tracking, which is hard to read at a glance and bad at small sizes.
  - Not verifiable here: whether the Drive screen is still usable at AX3 and above.
- **Why it matters:** A large-type user, or a driver who sets larger text because they're reading from a mount, gets clipped numbers.
- **Fix:**
  ```swift
  @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 72
  Text(...).font(.system(size: heroSize, weight: .heavy, design: .rounded))
  // Tiles: let the layout adapt
  @Environment(\.dynamicTypeSize) private var type
  let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
  // and drop lineLimit(1) on values, or use ViewThatFits.
  ```
  Use `.caption` as the smallest on screens read in a car, and `.footnote` or larger on the Drive tab.
- **Effort:** M

### P1-7. VoiceOver: there are no accessibility modifiers anywhere in `Views/`
- **File:** all of `Views/` (grep for `accessibility`, `AccessibilityNotification`, `reduceMotion`, `dynamicTypeSize`, `ScaledMetric`, `colorSchemeContrast`, `contentShape` returns nothing). Specific spots:
  - `DriveView.swift:183-187` (icon-only dismiss, no label)
  - `RoutesView.swift:58-62` (icon-only "+" button)
  - `RoutesView.swift:86-88` and `:108-110` (selection radio and auto-detect icon with no label or selected trait)
  - `RootView.swift:53`, `:59`, `SightingsView.swift:124`, `Theme.swift:86` (decorative symbols not hidden)
  - `DriveView.swift:138-143` (stopwatch reads as "0:12:05")
  - `DriveView.swift:147-155` (delta changes never announced)
  - `DriveView.swift:236-244` (report button with an unhidden symbol)
  - `SightingsView.swift:37` and `:75` (`onTapGesture` on a map marker and a row, which are not buttons for VoiceOver); `:28` (`Annotation("", ...)` has an empty title)
  - Charts at `PlanView.swift:113-151` and `HistoryView.swift:171-203` (no accessibility summary)
- **What's wrong:** SwiftUI gives buttons with text a free label, but icon-only buttons have none, decorative icons are read out as symbol names, taps via `onTapGesture` are not announced as buttons, and live changes are silent. There is no `AccessibilityNotification` anywhere, so a VoiceOver or Voice Control driver gets no delta updates, and the report toast is not announced.
- **Why it matters:** Voice Control and VoiceOver are the real eyes-free route while driving, and the report action should work with both.
- **Fix (examples):**
  ```swift
  // Report
  reportButton
      .accessibilityLabel("Report police")
      .accessibilityHint("Logs your location and the time. You can undo it for a few seconds.")
  // Decorative
  Image(systemName: "signpost.right.fill").accessibilityHidden(true)
  // Stopwatch
  .accessibilityLabel("Elapsed")
  .accessibilityValue(TimeUtils.durationString(elapsed))   // "12m 5s", not "0:12:05"
  .accessibilityAddTraits(.updatesFrequently)
  // Delta: announce only on a sign flip or every 15 s / 5 s change, not every GPS fix
  .onChange(of: deltaBucket) { _, _ in
      AccessibilityNotification.Announcement("\(abs(Int(delta))) seconds \(delta <= 0 ? "ahead of" : "behind") ghost").post()
  }
  // Route row
  .accessibilityElement(children: .combine)
  .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  // Pattern row: make it a Button, not onTapGesture
  ```
  Also give charts `.accessibilityLabel`/`.accessibilityChartDescriptor` summaries.
- **Effort:** M

### P1-8. Destructive deletes happen without confirmation, and deleting a route silently kills an active drive
- **File:** `HistoryView.swift:93-98` (`.onDelete`, full swipe by default), `SightingsView.swift:104-109`, `RoutesView.swift:29-34` (swipe Delete, no confirmation), `:47` (context-menu Delete), `:114-119` (`delete` calls `coordinator.cancelDrive()` when the route is the active one)
- **What's wrong:** One swipe or tap deletes a drive, a sighting or a whole route (and its drives, if the model cascades; not verified). Deleting the active route discards the current drive with no warning. The Delete button sits next to Edit in the swipe actions.
- **Why it matters:** Mis-swipes in a bumpy car lose history that is the whole point of the ghost.
- **Fix:** Add `.confirmationDialog` before `modelContext.delete`. Disable route delete while active. Set `allowsFullSwipe: false` on History and Sightings rows via `.swipeActions` instead of `.onDelete`.
- **Effort:** S

### P1-9. Stale and silent status messages
- **File:** `DriveView.swift:46-50`; `DriveCoordinator.swift:49, 215, 219, 243, 296`
- **What's wrong:** `statusMessage` is set at five places and never cleared (no `statusMessage = nil` anywhere in the coordinator). So "No GPS fix yet." or "Drive discarded (shorter than a minute)." stays under the report button until something else overwrites it. It is `.footnote` size in secondary color, at the bottom of the scroll view. The failed-report reason is the same message.
- **Why it matters:** Stale warnings train the driver to ignore the footnote, so a real "nothing logged" message gets missed too.
- **Fix:** Auto-clear after a few seconds, or replace with the snackbar from P0-3 and clear on the next drive start.
- **Effort:** S

### P1-10. No hands-free route to the police report
- **File:** project-wide. `grep` finds no `AppIntent`, `WidgetKit` or Shortcuts code. The only report entry point is `DriveView.swift:222`.
- **What's wrong:** To report, the driver must wake the phone, unlock it, open the app on the Drive tab and find the button. Reports are only possible with the app in the foreground on that tab.
- **Why it matters:** The fastest safe report is voice or a hardware button, with no glance at the screen.
- **Fix:** Add an `AppIntent` "Report police" plus an `AppShortcutsProvider` phrase, so "Hey Siri, report police in Ghost Lane" works and can be bound to the Action Button or a Lock Screen control. The intent calls the same `reportPolice()` and returns a short spoken confirmation ("Logged. Say undo to remove it.").
- **Effort:** M

---

## P2: polish

### P2-1. Reduce Motion is not respected
- **File:** `DriveView.swift:227`, `:230` (`withAnimation`), `:64` (`.transition(.move...)`); no use of `accessibilityReduceMotion`
- **What's wrong:** The toast slides in. It's a small motion, but it is never conditional. The 1 s `TimelineView` redraw is not animated.
- **Fix:** `@Environment(\.accessibilityReduceMotion) var reduceMotion`, then use `.opacity` only when it is set.
- **Effort:** S

### P2-2. Looks like a stock dark-mode card template
- **File:** `Theme.swift:16-29` (`GhostCard`), used on nearly every block (`DriveView.swift:94, 132, 175, 203, 219`, `RootView.swift:63`, etc.)
- **What's wrong:**
  - Everything is the same rounded dark card with the same 16 pt padding: permission, idle, active, result, warning and picker all look alike, and weight comes only from a 50%-alpha colored stroke.
  - Mint on blue-black with violet accents, uppercase letter-spaced section titles, and gradient CTAs are the stock "AI dark UI" look.
  - Default tab bar, default `.bordered` buttons, default Form and List chrome.
  - On the Drive tab the active-drive card has no more presence than the idle card.
  - The hand-drawn `GhostShape` (`Theme.swift:103-128`) is the one distinctive element, and it's used at 24 x 28 pt next to a tagline. Give it a bigger role (for example, the ghost literally trailing or leading in a progress strip).
- **Fix:** Reserve the card treatment for secondary info. Give the active state a full-bleed layout with a custom color field (for example the whole screen tints green when ahead and red when behind), and design 1 or 2 signature components instead of reusing `GhostCard` everywhere.
- **Effort:** L

### P2-3. Inconsistent spacing and radii
- **File:** `DriveView.swift:100` (VStack spacing 12), `:136` (14), `:179` (8), `:208` (6); radii `Theme.swift:23` (20) vs `DriveView.swift:251` (24) vs `DriveDetailView.swift:41` (20); stray literals 16/10/8/4 across files.
- **What's wrong:** Card internals use four different stack spacings and two corner radii with no named scale. Section titles use `.caption` in `SectionTitle` but `.caption2` in `StatTile` (`Theme.swift:52` vs `:66`).
- **Fix:** Add `Theme.Spacing` (8/12/16/24) and `Theme.Radius` (16/24) constants and use them.
- **Effort:** S

### P2-4. Route editor uses unthemed system Form chrome
- **File:** `RouteEditorView.swift:60-153`
- **What's wrong:** Other lists set `.listRowBackground(Theme.card)` (`RoutesView.swift:28`, `HistoryView.swift:91`, `SightingsView.swift:74`). The editor's `Form` sets only `scrollContentBackground(.hidden)` and the page background (:152-153), so its rows use the system's default dark grouped color. It reads as a different app. The "Home to work" `TextField` placeholder (:62) is also the only label VoiceOver gets, which reads as an example, not a field name.
- **Fix:** Apply `.listRowBackground(Theme.card)` to each section; use `TextField("Route name", text: $name, prompt: Text("Home to work"))`.
- **Effort:** S

### P2-5. Charts rely on color alone and are hard to read
- **File:** `HistoryView.swift:174` (accent vs ghost violet for weekday vs weekend; green for best), `PlanView.swift:113-128`
- **What's wrong:** Weekday and weekend points differ only by color, with no legend and no shape change. Gridlines are 8% white. Axis labels use `textSecondary`. Fixed heights (220/240 pt) don't flex with type size. These aren't used while driving, so it's polish.
- **Fix:** Add `.symbol(by:)` or `.foregroundStyle(by:)` with a legend, and raise gridline opacity.
- **Effort:** S

### P2-6. Police tab: small map targets and gesture-only taps
- **File:** `SightingsView.swift:35-37` (26 x 26 pt marker with `onTapGesture`), `:75-80` (row tap), `:46` (fixed 300 pt map)
- **What's wrong:** The cluster marker is 26 pt, under the 44 pt minimum. Row tap isn't a Button (also in P1-7).
- **Fix:** Use a 44 pt frame with `contentShape(Circle())` wrapped in a `Button`.
- **Effort:** S

### P2-7. Hidden affordances and orientation
- **File:** `RoutesView.swift:42-50` (return trip only in a context menu), `:74-80` (tip text explains it at `.caption`); `Info.plist` (`UIInterfaceOrientationPortrait` only)
- **What's wrong:** "Create return trip" is discoverable only by long-press, with a `.caption` tip. A portrait-only lock rules out a landscape dash mount, which is a common way to use a drive timer.
- **Fix:** Add a visible swipe action or button for return trip. Allow landscape on the Drive tab with a side-by-side layout (delta left, report right).
- **Effort:** S (return trip), M (landscape)

### P2-8. Same red means three different things
- **File:** `Theme.swift:10` (`warning`), used for "behind ghost" (`DriveView.swift:151`), "worst" (`HistoryView.swift:55`), police alerts (`DriveView.swift:209-211`) and the report button (:249)
- **What's wrong:** One red for "you're slower", "worst run", "police ahead" and the Report action. A driver seeing red cannot tell "slow" from "police".
- **Fix:** Use amber for "behind ghost" and keep red only for police/report, or add a distinct `behind` token.
- **Effort:** S

---

## What's already done well

- **The report button is large, full width, and one tap.** Estimated about 130 pt tall (22 pt padding top and bottom, 34 pt symbol, two text lines), with no confirmation dialog or multi-step flow (`DriveView.swift:222-256`). It works whether or not a drive is active.
- **Haptic feedback on success and failure** (`UINotificationFeedbackGenerator`, :226, :233), so the driver gets some non-visual confirmation.
- **Screen stays awake during a drive** (`isIdleTimerDisabled = true` at `DriveCoordinator.swift:196` and `:288`), so the phone doesn't dim mid-drive.
- **The delta is not color-only.** `signedDeltaString` includes a `+` or `-` as well as green/red.
- **No thin weights.** No `.ultraLight`, `.thin` or `.light` appears in `Views/`. The stopwatch is bold and uses `monospacedDigit`, so digits don't jitter.
- **Text contrast is good on paper.** Every text pair computed above clears AA (lowest 5.8:1, `warning` on `card`), and primary text is 15 to 17:1.
- **Mostly semantic text styles** (`.title3`, `.headline`, `.subheadline`), so most text scales with Dynamic Type.
- **One consistent theme.** The dark scheme is forced the same way in the plist and app (no half-dark states), and all colors live in `Theme.swift`.
- **SF Symbols throughout, no emoji-as-icons**, and a hand-drawn `GhostShape` instead of a stock glyph.
- **Warnings don't use modal alerts.** They appear as inline cards, with a local notification in the background, so nothing blocks the screen.
- **Location-aware copy and disclaimers** are present: "Based only on your own reports", and "don't use the app in ways that distract you while driving" (`SightingsView.swift:126`).
- **A mistaken report can be deleted later** by swipe in the Police tab (`SightingsView.swift:104-109`). It just needs a faster path while driving (P0-3).
