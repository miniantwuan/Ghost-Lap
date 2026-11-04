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

Not done (not Mediums): finding 4 (lock-screen notification text) no longer applies, since group (a) removed notifications; finding 5 (`PrivacyInfo.xcprivacy`, Low) is still open and should be added before TestFlight (UserDefaults `CA92.1`, and the file-timestamp/disk-space categories if the compiler warns).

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
- No `default-data-protection` entitlement was added (there is no entitlements file); the folder-level class applies to new files. The default store from earlier builds (`default.store`) is not migrated: no earlier build is installed.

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
