# Ghost Lap device walkthrough

A short hands-on checklist for a new TestFlight build on Anthony’s iPhone. The user-facing name is Ghost Lap. The app tracks only while it is open (When In Use location, never Always). Written 10 Nov 2026 (America/New_York).

## First launch

- Open the app. It should go straight to the tabs, not sit on “Waiting for your phone to unlock...”. (A brief “Starting...” flash is fine.)
- The system location prompt should appear and ask for While Using the App. Do not expect an Always option.
- If location was already decided on an earlier build, the prompt will not appear again. The Drive tab still has an “Allow location” / “Open Settings” card if access is off.

## Add a route

- On Drive, Routes, Leave, or History, when there is no route yet, tap **Add your commute** (or + on Routes).
- Type a name.
- Tap **Start**. Search an address, tap **Use my current location**, or touch and hold the map to drop a pin. Drag the map to fine-tune; the pin’s position is what is saved. Tap **Done**.
- Tap **Destination** and do the same.
- Each row should then show the address, or “Dropped pin” / coordinates if there was no address.
- Save. Radius and auto-detect are in a compact section at the bottom; leave them if you do not need to change them.

## Edit a route and add a return trip

- On Routes, tap a row (not a radio circle — there aren’t any). The editor opens. Swipe left still deletes.
- Change the name, start, or destination the same way as above. Past drives stay on the route and keep their times.
- Tap **Add return trip** (also available from a long-press context menu on the row). A reversed copy appears in the list, named “<name> (return)”.

## Switch route

- On Drive (and Leave / History) the routes are a horizontal row of chips. The selected chip is highlighted.
- Tap a chip to switch. That choice should stick for the rest of this session, even if you move closer to another start.
- After a fresh launch, with location on, the chip whose start is nearest you should be selected before you tap anything.
- With no location fix yet, the last selection (or the first route) stays until a fix arrives.

## Start a drive

- On Drive, with a route selected and location allowed, tap **Start drive**. The stopwatch (and ghost delta, if you already have a ghost) should run.
- Leaving Ghost Lap or locking the phone pauses or ends the run per the existing away rules (under 15 s ignored; up to 5 min paused and not ghost-eligible; over 5 min discarded).
- Stop saves a real arrival; away from the destination you get Save anyway / Discard / Keep driving.

## Report police

- On Drive, tap **Report police**. A logged report shows a snackbar with Undo. The report stays on this phone.
- If the phone is locked in a way that blocks protected data, you should hear or see “Unlock your phone to log a report.” and nothing is written.
- Siri: “Report police in Ghost Lap”. Same rules as the button (the app opens, then logs). The spoken result should confirm or explain a refusal, without a coordinate.

## Keyboard

- In the name field or the address search field, swipe down on the form to dismiss the keyboard, or tap the keyboard **Done** button.
- In a start/destination sheet, Done in the navigation bar closes the sheet; keyboard Done only dismisses the keyboard.
