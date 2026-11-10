# Phase 2, group (c): privacy Mediums (`docs/privacy-review.md`)

Nov 4, 2026 (ET). Local only, uncommitted (group (a) `f8302d5`, group (b) `299a01d`). Only the three Mediums. Logic tests: **106 pass**. Typecheck of coordinator, models and Logic against stubs: clean in Swift 5 and Swift 6 mode (the new SwiftData calls in `GhostLaneApp.swift` are not compiled here).

## What changed

| Finding | Change | Where |
|---|---|---|
| **2** store protection | The store moved to its own folder, `Application Support/GhostLane/GhostLane.store`, created with **`NSFileProtectionComplete`** on the folder (new files inherit it), re-applied to the folder's files after the store opens (SQLite makes `-wal`/`-shm` lazily). If the folder cannot be prepared, the app does **not** fall back to an unprotected location: it uses the temporary in-memory store with the banner. | `Logic/ProtectedStorage.swift`; `GhostLaneApp.swift:25-50` |
| **3a** backups | The folder (and every file in it) is marked `isExcludedFromBackup`, so the store and the drive snapshot stay out of iCloud and device backups. | `ProtectedStorage.prepare/reapply` |
| **3b** CloudKit | `ModelConfiguration(schema:url:cloudKitDatabase: .none)`, so the store can never sync (there was no CloudKit code or entitlement anyway). | `GhostLaneApp.swift` |
| **3c** UserDefaults | The drive-in-progress snapshot (GPS points) is no longer in UserDefaults. It is written atomically to `GhostLane/ActiveDrive.json` (complete file protection on iOS, backup-excluded). `ProtectedStorage.removeLegacyDefaults()` deletes the old `ghostlane.activeDrive` key on every launch (the old snapshot is dropped, not migrated: no build with it is installed). | `ProtectedStorage.swift`; `Services/DriveCoordinator.swift` `configure`, `persistActiveDrive`, `restoreActiveDrive`, `endActiveDriveState` |
| **1** place search | Only a rough area goes to Apple Maps: the search region centre is rounded to a 0.25 degree grid (about 25 km, still the right 200 km region), and the editor says so ("Search sends what you type and a rough area ... not your exact position"). Map tiles (MapKit) still load for the area shown; that is inherent to showing a map and is now stated only in this doc. | `Logic/ProtectedStorage.swift` (`SearchPrivacy`); `RouteEditorView.swift` `search`, note under the field |

Not done (not Mediums): finding 4 (lock-screen notification text) no longer applies, since group (a) removed notifications; finding 5 (`PrivacyInfo.xcprivacy`) was added in round R4 (see the R4 section below).

## Complete protection and a locked phone: is a running drive safe?

I kept **`NSFileProtectionComplete`**, because the app is foreground-only, with these guards. Reasoning:

- While a drive is timed the app is on screen and the phone is unlocked, so the store and the snapshot are readable and writable.
- When the user locks the phone, iOS reports `scenePhase` inactive/background first and the files become unreadable shortly after. The app is suspended anyway (no background mode), so nothing is tracked while locked; the existing lock/pause rules (15 s, 5 min) decide the run's fate when the user comes back. The data is not "broken": it is untouched until unlock.
- The one real risk is a **write in the few seconds around the lock**, which would fail silently (`try?`). I closed both paths:
  - `finishDrive` returns without doing anything if `UIApplication.shared.isProtectedDataAvailable` is false. The drive stays active and is finished by the 30 s guard or on the return to the screen, using the last GPS fix time as the arrival (`hasArrived`/`runGuard`), so the saved run is not lost or mistimed.
  - `persistActiveDrive` skips the write when protected data is unavailable; the previous snapshot stays. The snapshot is written at drive start, every 15 points, and once more on `UIApplication.protectedDataWillBecomeUnavailableNotification` (posted just before the lock, while the files are still writable). (`scenePhase` `.inactive` counts as on screen in this app, so the background hop alone could come after the lock.)
- Report taps and Undo need the screen on, so they cannot happen locked. Cancel (a delete) does not need the file key.
- **Why not `completeUntilFirstUserAuthentication`:** it would make the lock-timing issue disappear, but it leaves the data readable on a locked phone after the first unlock (finding 2's own complaint), which is the weakest option for GPS history. With the design foreground-only, Complete costs nothing in function. If a device test shows SQLite errors around locking (`disk I/O error` in the store while the app is closing), fall back to `completeUnlessOpen` (open files keep working, closed files are protected) before `completeUntilFirstUserAuthentication`; change the one constant in `ProtectedStorage.applyProtection`/`writeActiveDrive`.
- Not verifiable here: real behavior of SQLite WAL files under Complete when the phone locks mid-use (DT/field test below).
- No `default-data-protection` entitlement was added (there is no entitlements file); the folder-level class applies to new files. The default store from earlier builds (`default.store`) is not migrated: no earlier build was ever installed (Anthony confirmed 2026-11-10; R5-L7 closed).

## Conflicts with the open-app-only design

- Finding 2 said Complete "would break background GPS writes". That premise is gone (no background location), so Complete is allowed. Finding 6 ("Always/background setup matches") is obsolete, and finding 4 (notifications) is gone. These two should be marked superseded in `privacy-review.md` (the Security Tester's file; not edited).
- No finding conflicts otherwise.

## Tests (`GhostLaneTests/ProtectedStorageTests.swift`, 6)

Folder creation and the store/snapshot paths inside it; prepare is repeatable and covers files created later; the snapshot round trip through a file (write, overwrite, read, delete twice); writing works when the folder is missing; the legacy UserDefaults key is removed and other keys are left alone; the search centre is rounded (stays in the area, nearby points collapse to one cell, clamped at the poles). Backup-exclusion assertions are compiled only on Apple platforms (`#if canImport(Darwin)`); the `.complete` assertion only on iOS. **So the Linux run does not prove the exclusion or protection flags; the Codemagic simulator run does the Darwin part, and only a real device proves protection.**

## Re-check

- DT: install on a device, run a drive, lock the phone for 20 s, unlock: the drive carries on as a paused run (not saved as ghost), no store errors. Repeat locking right as a drive arrives at the destination: it finishes after unlock with the arrival time of the last fix.
- Check the files: in a debug build print `ProtectedStorage.standard().directory`, confirm `GhostLane.store`, `-wal`, `-shm`, `ActiveDrive.json` are there, flagged excluded from backup, class Complete (`FileManager.attributesOfItem` -> `.protectionKey`).
- Make a backup (or Xcode "Devices" container download) and confirm nothing from `Application Support/GhostLane/` is in it; confirm UserDefaults has no `ghostlane.activeDrive`.
- Force a store failure: banner plus blocked drives, and no files created outside `GhostLane/`.
- Route editor search: the request region centre is a grid point.
- `swift test` 106/106, SC1/SC2.

---

# R4 section: re-check Mediums and Lows (`docs/recheck-group-c.md`)

Nov 4, 2026 (ET). Local only, uncommitted on top of `bba7566` (group (c) + R3). Logic tests: **120 pass** (106 before; 14 new in `GhostLaneTests/R4FixesTests.swift`, plus changed assertions in `DriveSafetyTests`/`ProtectedStorageTests`), identical in Swift 5 and Swift 6 mode. `swiftc -typecheck` of the coordinator, models and Logic against stubs: clean in Swift 5 and 6 (stubs gained `protectedDataDidBecomeAvailableNotification` and `ModelContext.didSave`). **Not compiled here (need real SwiftUI/SwiftData): `GhostLaneApp.swift`, `Services/AppStore.swift`, `Views/DriveView.swift`, `Models/GhostLaneSchema.swift`, and the `@Model` macros on the nested models.** `project.pbxproj` regenerated (31 app sources, 9 test sources) and `cmp`-identical on a second run.

## Mediums

| # | Change | Where |
|---|---|---|
| **M1** finish across a lock | `finishDrive` no longer just returns when protected data is unavailable: it stores a `PendingFinish` (arrival time, Save-anyway flag, status text) plus the **last fix at that moment**, keeping the EARLIER arrival if asked twice. `runPendingFinish()` runs (a) first thing in `setForeground(true)`, **before `applyReturn`** (which also refuses to run while a finish is pending), (b) from a new `protectedDataDidBecomeAvailable` observer, (c) from `runGuard` (no other verdict applies to a drive that already arrived). The saved run uses the pending arrival and the stored fix, drops track points recorded after the arrival, and **ignores pauses that began at or after the arrival** (`DrivePolicy.pausesBefore`, used for both ghost eligibility and distance). A pause that began before the arrival still counts. So: away 15 s to 5 min after arriving no longer makes the run ineligible, and away over 5 min no longer cancels it. Cancel/end clears the pending state. | `Logic/PendingFinish.swift` (new), `Logic/DrivePolicy.swift:~213-231`; `DriveCoordinator.swift` `init` observers, `runPendingFinish` (~161), `setForeground` (~228), `finishDrive` (~405-450), `runGuard` (~572) |
| **M2** Discard lock in the coordinator | `cancelDrive(reason:byUser:)` now returns Bool. With `byUser: true` it refuses while `isMovingNow` (same `DriveSafety.isMoving` rule: 2 m/s, fix at most 10 s old), closes the Save-anyway offer, and shows "Pull over to discard this drive." in the report snackbar. Both Discard buttons (Discard dialog and Save-anyway dialog) call it with `byUser: true`. The app's own cancels (false start, tracking gap, runaway) are never refused. In `DriveView`, `moving` is set on appear (`refreshMoving()`), and when it flips to true the Discard dialog closes and the Save-anyway offer is dismissed. | `DriveCoordinator.swift:~527`; `DriveView.swift:75-90, 183, 234, 244`; `DriveSafety.pullOverToDiscardMessage` |
| **M3** schema V1 | Standard Apple pattern: the three `@Model` classes are now NESTED in `GhostLaneSchemaV1` (`extension GhostLaneSchemaV1 { @Model final class ... }` in their own files), and the app's names are `typealias SavedRoute = GhostLaneCurrentSchema.SavedRoute` etc., with `typealias GhostLaneCurrentSchema = GhostLaneSchemaV1`. So V1 holds the real classes and the live names resolve to the latest version. To change a model: leave V1 alone, add V2 with edited copies, move `GhostLaneCurrentSchema`, add a stage. Comment rewritten (the "migrates automatically" claim is gone; it now says even a defaulted property should be a new version once V1 has shipped). The container is opened from `Schema(versionedSchema: GhostLaneCurrentSchema.self)`. | `Models/GhostLaneSchema.swift`, `Models/SavedRoute.swift`, `Drive.swift`, `PoliceSighting.swift`, `Services/AppStore.swift` |
| **M4** old store | After the NEW store opened and was re-protected, `ProtectedStorage.removeLegacyDefaultStore(in: Application Support)` deletes `default.store`, `default.store-wal`, `default.store-shm` and the `.default_SUPPORT` folder if present, and touches nothing else. **Defensive only**: no build has ever been installed, so nothing is expected to be there. It is skipped when the temporary store is in use. | `Logic/ProtectedStorage.swift:~128-148`; `AppStore.open()` |

## Lows

| # | Change | Where |
|---|---|---|
| **L1** | A duplicate tap with no snackbar showing (6 to 10 s after the report) shows a quiet "Already logged" (`ReportNotice.Kind.info`, 2.5 s, no Undo, no haptic, no VoiceOver announcement). While the "logged + Undo" snackbar is still up, nothing changes. | `DriveSafety.swift` (`duplicateNotice`, `isQuiet`); `DriveCoordinator.swift:~693`; `DriveView.swift:~380` |
| **L2** | `reapply` is recursive (it walks `.GhostLane_SUPPORT/_EXTERNAL_DATA/...` and everything else) and returns `(visited, failed)`. `prepare()` reports `failedItems` and `Report.isSecure`: on a real iPhone it needs `completeProtection && excludedFromBackup` and no failed item (simulator: exclusion; macOS: exclusion; Linux: folder only). `AppStore` uses the store only if `isSecure` (before and after opening), otherwise the in-memory fallback with `StoreRecoveryPolicy.insecureBannerText`. Protection is re-applied after saves via `ModelContext.didSave`, throttled to once a minute (`Throttle`); a failure shows in the Drive tab's warning cards (`protectionIssue`). | `ProtectedStorage.swift:~25-100`; `AppStore.swift`; `DriveCoordinator.swift:~147, 631` |
| **L3** | `persistActiveDrive` resets `pointsSincePersist` only after a successful write. `rebuildGeofences` and `refreshPatterns` return early while locked (a failed read is no longer "no routes" or "no sightings") and set `needsRefreshAfterUnlock`; the unlock observer persists the snapshot, rebuilds geofences (if no drive is open) and refreshes patterns. | `DriveCoordinator.swift:~170-178, 324, 619-628, 760` |
| **L4** | `AppStore` waits for protected data before opening the store (observes `protectedDataDidBecomeAvailable`), showing "Waiting for your phone to unlock..." until then; `GhostLaneApp` no longer opens the store in `init`. Also means `RootView` (and `setForeground`) only exist after `configure`. | `Services/AppStore.swift` (new), `GhostLaneApp.swift` |
| **L5** | `stopAction` returns `.blockedMoving` for every decision except `.save` while moving (so `impossiblyFast` and `tooShort` discards wait too, with the "Pull over to stop" snackbar). | `DriveSafety.swift:47-52` |
| **L6** | The 2 s `moving` timer only computes anything while a drive is active; `moving` resets to false when the drive ends. | `DriveView.swift:244-248` |
| **L7** | `ProtectedStorage.removeLegacyDefaults()` runs once in `AppStore.init`, whichever container opens (removed from `configure`). | `AppStore.swift` |
| **L8** | `SearchPrivacy.note` now also says "The map itself loads its tiles from Apple, which sees the area you are viewing." Test guard is `#if os(iOS) && !targetEnvironment(simulator)`. | `ProtectedStorage.swift:186`; `ProtectedStorageTests.swift` |
| **Privacy finding 5** | `GhostLane/PrivacyInfo.xcprivacy` (valid plist): `NSPrivacyTracking` false, `NSPrivacyTrackingDomains` empty, collected type **Precise Location**, not linked to identity, not used for tracking, purpose App Functionality; required-reason API **UserDefaults `CA92.1`** only (the code uses `@AppStorage`/`UserDefaults` for the selected route and the legacy-key delete). No file-timestamp, disk-space or boot-time APIs are called (checked by grep for `creationDate`, `modificationDate`, `attributesOfItem`, `volumeAvailable`, `systemUptime`: none), so none are declared. The generator now bundles any `*.xcprivacy` in `GhostLane/` in the app's Resources phase (pbxproj diff: one file reference, one build file, one group entry). `project.yml` needs no new entry: its `sources: GhostLane` folder already includes the file and XcodeGen bundles `.xcprivacy` as a resource; a comment says so. | `GhostLane/PrivacyInfo.xcprivacy`, `tools/generate_xcodeproj.py`, `project.yml` |

Note on the manifest: Apple's definition of "collected" is data sent off the device; Ghost Lane keeps GPS data on the phone, and only the coarse search region goes to Apple Maps. **Update (group (d)): Anthony decided location is not collected, so the manifest now has an empty `NSPrivacyCollectedDataTypes`** (see `docs/phase2-group-d.md`).

## Tests (`GhostLaneTests/R4FixesTests.swift`, 14)

Pause after arrival ignored; pause before (or spanning) arrival still counts; a pending finish is judged before the "away over 5 min ends the run" rule; `shouldRun` only unlocked with an open drive; two finish requests keep the earlier arrival; points after arrival dropped; the discard rule at 2 m/s with a fresh fix; legacy default store removal (present, absent, new store and other files untouched, second launch no-op); "Already logged" only with no snackbar; recursive `reapply` over `.GhostLane_SUPPORT/_EXTERNAL_DATA`; `isSecure` rules; throttle; privacy note text. `DriveSafetyTests` changed: `noTrack`/`impossiblyFast`/`tooShort` discards are blocked while moving.

## Not verifiable here (needs Xcode / a device)

- The `@Model` macro inside `extension GhostLaneSchemaV1 { ... }`. If Xcode rejects a macro on a nested type declared in an extension, move the three class bodies into the `enum GhostLaneSchemaV1 { }` body (Apple's own sample layout); the typealiases stay as they are.
- Everything that depends on real protection: the lock tests below, the file classes of `.GhostLane_SUPPORT/_EXTERNAL_DATA/*`, backup contents.
- `isSecure` on a device: if the real phone ever reports false, the app falls back to the temporary store with the "could not protect" banner (look for that on first launch).

## Re-check (R4)

- DT, M1: start a drive, drive (or simulate) to the destination, lock the phone right at arrival, wait 20 s and 6 minutes in separate runs, unlock: the run is SAVED, ghost-eligible, with the arrival time, never "paused" or cancelled.
- DT, M2: with the phone moving at 2 m/s or more, the Discard dialog (open already) closes; tapping Discard in an open dialog is refused with "Pull over to discard this drive."; at standstill Discard works. Open the Drive tab mid-drive while moving: Discard is disabled at once (not after 2 s).
- DT, M3/L4: first launch on a device; kill and relaunch while locked (after a reboot) and unlock: "Waiting for your phone to unlock..." then the normal app with no store-failure banner.
- DT, L2: list `Application Support/GhostLane/` recursively; all items Complete and excluded from backup; the "could not protect" banner must NOT appear.
- DT, L1: tap report, wait 7 s, tap again: quiet "Already logged", no haptic.
- Xcode build: compile `GhostLaneApp.swift`, `AppStore.swift`, `DriveView.swift` and the nested models; Privacy report (Product > Archive > Generate Privacy Report) should list the manifest.
- `swift test` 120/120, SC1/SC2.
