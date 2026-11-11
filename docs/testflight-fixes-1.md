# TestFlight fixes (build 9dd9722)

Written 10 Nov 2026 (America/New_York) by the iOS developer. One local commit, pushed to `main` with `[skip ci]`. No Codemagic workflow was started.

## 1. Launch stuck on "Waiting for your phone to unlock..."

**Cause (before this fix).** `AppStore.init` in `GhostLane/Services/AppStore.swift` lines 33–39 checked `UIApplication.shared.isProtectedDataAvailable` during `App` initialization. That flag can read `false` before any scene is active, even on a phone that is already unlocked. When it did, the store subscribed only to `UIApplication.protectedDataDidBecomeAvailableNotification` and set `phase` to `waitingForUnlock`. That notification does not fire when protected data did not *become* available — it already was — so the UI stayed on "Waiting for your phone to unlock..." until Anthony locked and unlocked the phone.

File protection made that worse: the store and `ActiveDrive.json` used `NSFileProtectionComplete` / `FileProtectionType.complete` / `Data.WritingOptions.completeFileProtection`. Complete-protected files can be unreadable in that same early window, so an optimistic open would also fail.

**Fix.**
- `LaunchStorePolicy` (unit tested) decides when to try opening and when a failed open should wait rather than fall back to the in-memory store. During init (`sceneIsActive == false`) it always says "open immediately", even if the flag is false.
- `AppStore` always tries to open right away. It also retries on `didBecomeActive`, on `protectedDataDidBecomeAvailable`, and once on the next main-actor turn (in case a notification was missed). The waiting copy is "Starting..." unless the scene is active and protected data is still unavailable.
- A failed open while protected data is unavailable does *not* fall back to the in-memory store (that would show the misleading R4-L4 banner). It waits and retries.
- The in-memory fallback banner and the report lock guard ("Unlock your phone to log a report.") are unchanged.

**File protection change (this updates an earlier privacy-review decision).** The store folder, the recursive `reapply()`, and `ActiveDrive.json` now use `completeUntilFirstUserAuthentication` instead of Complete. After the first unlock since boot, files stay readable while the phone is later locked. Backup exclusion, no CloudKit, and "location never leaves the phone" are unchanged. Reports still refuse to write while `isProtectedDataAvailable` is false, so a locked-phone report is never silently dropped.

## 2. No location prompt on first launch

`LocationAccessPolicy.shouldRequestOnLaunch` is true only for `.notDetermined`. `RootView` calls the existing `DriveCoordinator.requestPermissions()` on first appear, which asks for When In Use only (never Always). The Drive tab's permission card is still there if access is denied or restricted.

## 3. No clear first step

The empty states on Drive, Routes, Leave, and History now have a prominent primary "Add your commute" button that opens the same `RouteEditorView` sheet as the Routes tab's +. The "Not enough data" empty state on Leave (a route exists, but no matching drives yet) is unchanged.

## 4. Routes could not be edited after creation

Tapping a route row opens `RouteEditorView` in edit mode (name, start, destination). Swipe to delete stays; swipe/context-menu Edit stays; a context-menu "Use this route" still selects it for the other tabs. Edits write to the existing `SavedRoute` (same id). Past drives stay attached and keep their `ghostEligible` / `savedAnyway` flags; they are not recomputed against the new points (`RouteEditPolicy`). The editor shows that note when changing an existing route.

## 5. Pin placement

After a search, "use my location", a tap, or a long-press, the map recenters on that point with a fixed center pin. Dragging the map moves the point; the pin's coordinate is what gets saved (the address label is kept when the pin is only being fine-tuned). Touch and hold the map (or tap it) to drop a pin with no address. The center-pin approach is used instead of dragging an `Annotation`, which is unreliable on the iOS 17 SwiftUI `Map`.

## 6. Keyboard could not be dismissed

The route editor form uses `.scrollDismissesKeyboard(.interactively)` and a keyboard toolbar Done button that clears focus.
