# Ghost Lane compliance review

> **Not legal advice.** This is an engineering and policy read of Apple's rules and a few public statutes, written by the Compliance Specialist for Anthony Houdeshell. It is not a lawyer's opinion. Laws change and vary by state and city. Get a lawyer before launching anything that shares police locations.

- Reviewed: Nov 4, 2026 (America/New_York). Task 5 in `TRACKER.md`.
- Scope: static read of `/workspace/GhostLane` only. No code was changed, nothing was run, nothing was sent.
- Apple's App Review Guidelines were fetched live on Nov 4, 2026 from <https://developer.apple.com/app-store/review/guidelines/> (page says "Last Updated: October 16, 2026"). Quotes below are copied from that page. Quotes from Apple's developer docs come from the page's own content feed at developer.apple.com. Where I paraphrase, I say so.

> **Update, Nov 10, 2026 (ET):** Anthony picked Option A. The app is now When In Use only and foreground-only. Always, `requestAlwaysAuthorization` and the background location mode are removed, so the Always and background findings in sections 1, 2 and 4 (F2, Option B, and the advice to keep `UIBackgroundModes: location`) are superseded. The new `NSLocationWhenInUseUsageDescription` ("Ghost Lane uses your location only while the app is open, to time your drives, draw them on the map, and place the police reports you log.") matches what the app does and passes 5.1.1. Police reports stay private, the copy becomes "beat your best", and the hands-free Siri intent ("Report police in Ghost Lane", group (e)) was checked against ORC 4511.204 and passes. The voice path falls under (B)(11). The caveat is that typing a passcode on a locked phone while driving is manual entry of numbers, which (B)(8)(a) excludes, so unlock with Face ID on a mounted phone or pull over first. Not legal advice.

## 1. Short version

1. **Today (personal use only):** low App Review risk, because Apple never reviews a personal build. The real-world risks are **distraction** and the **"racing" wording**, not App Store policy.
2. **If it goes public:** the police-report feature is the big one. Apple's only explicit rule is about DUI checkpoints, but anything shared or crowd-sourced would invite scrutiny. Keep it personal-only or drop it for the public build.
3. **Location permission:** the app asks for **Always** and runs a background mode. The drive-timing core does not need Always. **When In Use plus a background location session is enough** to time a drive the user starts. **Always is only needed** to auto-start a drive when the app is not running. Details and exact strings are in section 3.
4. **Guideline numbers in the brief:** 1.4.1 is medical apps and 1.4.3 is tobacco, drugs and alcohol. The rule that actually covers DUI checkpoints and speed is **1.4.4**. The rule on risky device use is **1.4.5**. I cite those below.

## 2. Findings at a glance

| # | Priority | Finding | Now | If public |
|---|----------|---------|-----|-----------|
| F1 | **High** | One-tap "Report police" and "police ahead" alerts are usable while driving, with no speed gate and no warning on the Drive tab | High | High |
| F2 | **High** | Always authorization and background mode are broader than the core design needs, and the UI pushes users to pick "Always" | Medium | High |
| F3 | **High (public only)** | Sharing or crowd-sourcing police sightings | None (not built) | High |
| F4 | **Medium** | "Race" / "best run" / mph framing could be read as encouraging speed | Medium | Medium |
| F5 | **Medium** | Purpose strings are decent but incomplete | Low | Medium |
| F6 | **Medium** | Safe-use warning only exists on the Police tab | Medium | Medium |
| F7 | **Low** | CarPlay: do not add it for this app | Low | Low |
| F8 | **Low** | State and local law on police-location apps | Low | Medium |
| F9 | **Low** | Future public-launch items: ads, ATT, privacy labels, $0.99 IAP | n/a | Medium |
| F10 | **Low** | Small data-handling notes (deletion, speed in breadcrumbs) | Low | Low |

## 3. What the project actually does today (evidence)

| Item | Result | Where |
|------|--------|-------|
| `NSLocationWhenInUseUsageDescription` | Present | `GhostLane/Info.plist:117-118`, `project.yml:36` |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | Present | `GhostLane/Info.plist:119-120`, `project.yml:37` |
| Other location keys (`NSLocationAlwaysUsageDescription`, `NSLocationTemporaryUsageDescriptionDictionary`, `NSLocationRequireExplicitServiceSession`) | None | n/a |
| `UIBackgroundModes` = `location` | Present | `Info.plist:126-129`, `project.yml:40-41` |
| Entitlements file / `CODE_SIGN_ENTITLEMENTS` | None found | searched the whole tree |
| `requestWhenInUseAuthorization` | Called when status is not determined | `Services/DriveCoordinator.swift:96` |
| `requestAlwaysAuthorization` | Called as soon as When In Use is granted | `DriveCoordinator.swift:97-99` |
| `allowsBackgroundLocationUpdates = true` | Set in `startTracking()`, reset to false when idle in background | `DriveCoordinator.swift:128`, `:136` |
| `showsBackgroundLocationIndicator = true` | Set | `DriveCoordinator.swift:129` |
| `pausesLocationUpdatesAutomatically = false`, `.automotiveNavigation`, best accuracy, 10 m filter | Set | `DriveCoordinator.swift:123-126` |
| `CLBackgroundActivitySession`, `CLServiceSession`, `CLMonitor`, `CLLocationUpdate` | **Not used** | searched `*.swift` |
| Geofences (`CLCircularRegion`, exit starts a drive, entry ends it) | Used | `DriveCoordinator.swift:143-168`, `:370-384` |
| Where permission is requested | On "Allow location", on **Start drive**, and on **saving any route** | `DriveView.swift:91`, `:117`; `RouteEditorView.swift:249` |
| Screen kept awake during a drive | Yes | `DriveCoordinator.swift:194` |

### Police-report feature (how it works)

- **Trigger:** a large "Report police" button at the **bottom of the Drive tab's scroll view**, after the route picker, drive card, result card and warning cards (`Views/DriveView.swift:45`, button at `:222-256`). One tap, no confirm, haptic and toast.
- **When it works:** whenever location is authorized, **including while moving**. It is not gated on speed or on a stopped car. It is disabled only when location is not authorized (`DriveView.swift:254`). It needs a GPS fix (`DriveCoordinator.swift:295-298`).
- **What is stored:** `PoliceSighting` = id, latitude, longitude, timestamp (`Models/PoliceSighting.swift:6-17`), saved to the on-device SwiftData store (`DriveCoordinator.swift:299-301`). No text, no photo, no category, no user ID, no network code anywhere.
- **What it does with it:** clusters reports within about 300 m, finds weekday and time patterns, shows them on the Police tab map (`Views/SightingsView.swift`), and shows a card plus a local notification titled **"Police reported ahead? (N m)"** when the driver nears a matching spot (`DriveCoordinator.swift:314-329`, `DriveView.swift:206-220`). Warnings run only while the app is in the foreground or a drive is active.
- **Existing safeguards:** a footnote on the Police tab: *"Based only on your own reports. Ghost Lane has no shared or live data, so no warning does not mean no police. Obey posted limits and local laws, and don't use the app in ways that distract you while driving."* (`SightingsView.swift:150`). The warning card says "Based only on your own reports." (`DriveView.swift:215`). Swipe-to-delete exists for the latest 50 reports (`SightingsView.swift:117-133`).

## 4. (a) Location permission wording

### 4.1 Current strings (verbatim)

`GhostLane/Info.plist:117-118` (same text in `project.yml:36`):

> NSLocationWhenInUseUsageDescription: "Ghost Lane uses your location to time your drive, show it on the map, and log police reports where you are."

`GhostLane/Info.plist:119-120` (same text in `project.yml:37`):

> NSLocationAlwaysAndWhenInUseUsageDescription: "Ghost Lane uses your location in the background to notice when you leave your start point and arrive at your destination, record your route, and warn you about spots where you have reported police before."

No other location or notification purpose strings exist.

### 4.2 The rules

- **Guideline 5.1.1(ii)** (<https://developer.apple.com/app-store/review/guidelines/>): *"Ensure your purpose strings clearly and completely describe your use of the data."*
- **Guideline 5.1.1(iii):** *"Apps should only request access to data relevant to the core functionality of the app and should only collect and use data that is required to accomplish the relevant task."*
- **Guideline 5.1.1(iv):** *"Apps must respect the user's permission settings and not attempt to manipulate, trick, or force people to consent to unnecessary data access."* and *"if a user declines to share Location, offer the ability to manually enter an address."*
- **Guideline 5.1.5:** *"Use Location Services in your app only when it is directly relevant to the features and services provided by the app."* and *"Ensure that you notify and obtain consent before collecting, transmitting, or using location data."*
- **Guideline 2.5.4:** *"Multitasking apps may only use background services for their intended purposes: VoIP, audio playback, location, task completion, local notifications, etc."* Timing a drive is a legitimate use of the `location` background mode. The rule is met as long as updates run only during a drive (the code already stops them when idle, `DriveCoordinator.swift:133-137`).
- **Apple's guidance on levels** (<https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services>):
  - *"When in Use authorization makes location updates available only when someone uses your app. This authorization is the preferred choice, because it has better privacy and battery life implications."*
  - *"Always authorization makes location updates available at any time, and lets the system launch your app quietly to handle some updates. Request this access level only when necessary..."*
  - *"If you enable background location updates, an app with When in Use authorization continues to run in the background when location services are active; if location services aren't running, the normal suspension rules apply. If the system terminates the app or the app isn't running, the system doesn't launch an app with When in Use authorization to deliver new updates; it does launch an app with Always authorization for some types of location updates."*
  - Table row "Launches a terminated app automatically": When in Use = *"No. The user must launch the app."* Always = *"Yes for significant location change, visits, and region monitoring services; no for others."*
- **Apple's background guidance** (<https://developer.apple.com/documentation/corelocation/handling-location-updates-in-the-background>): *"Consider carefully whether your app really needs background location updates. Most apps need location data only while someone actively uses the app."* It also says to create a `CLBackgroundActivitySession` *"while your app is in the foreground"* and, *"If your app terminates, you must recreate the [session] immediately upon launch in the background."*
- **`NSLocationAlwaysAndWhenInUseUsageDescription`** (<https://developer.apple.com/documentation/bundleresources/information-property-list/nslocationalwaysandwheninuseusagedescription>): *"Use this key if your iOS app accesses location information while running in the background."*
- **Apple's WWDC23 session "Discover streamlined location updates"** (<https://developer.apple.com/videos/play/wwdc2023/10180/>), quoted from the session text: *"Many of you might already be familiar with this blue background location indicator, which is displayed when an app authorized as While Using gets updates in the background. CLBackgroundActivitySession uses the same indicator to provide background location capability to your app."* and *"CLBackgroundActivitySession supports the app's authorization as a whole. So it will enable your app not only to receive updates while in the background, but also to monitor for events using CLMonitor."*
- **HIG on purpose strings** (<https://developer.apple.com/design/human-interface-guidelines/privacy>): *"Aim for a brief, complete sentence that's straightforward, specific, and easy to understand. Use sentence case, avoid passive voice, and include a period at the end."*

### 4.3 Do the strings pass?

- **When In Use string: mostly passes, incomplete.** It names timing, the map and police logging. It does not say that location keeps running **with the screen locked or while using other apps** during a drive (the app does this, `DriveCoordinator.swift:128-129`), and it does not say that the route is **recorded and saved**.
- **Always string: passes on honesty, fails on necessity.** It describes the background behaviour accurately (geofences start and end drives, route is recorded, saved spots trigger warnings). It does not say the warnings only fire while a drive is running, and it does not say data is saved on the phone. The bigger issue is whether Always should be requested at all (below).
- **The in-app wording around the prompt is a problem.** `DriveView.swift:88` says *"Choose "Always" so it can detect when you leave and arrive, even with the app closed."* `RouteEditorView.swift:147` says auto-detect *"Needs "Always" location access."* The `README.md` (lines 54-55, 138) tells the user to pick Always. Steering the user toward Always when the app's main feature works without it sits badly with 5.1.1(iii) and (iv) and the HIG advice not to push consent. It is also slightly inaccurate: iOS does not offer a plain "Always" button on the first prompt. It grants provisional Always and asks again later (<https://developer.apple.com/documentation/corelocation/cllocationmanager/requestalwaysauthorization()>).
- **Timing of the request.** `requestPermissions()` runs on every route save and every Start drive tap (`DriveView.swift:117`, `RouteEditorView.swift:249`) and also asks for notification permission (`DriveCoordinator.swift:103`). Apple says to ask *"only when someone engages a part of your app that requires that data"*. Asking once, in context, is better than on every save.

### 4.4 Is background or Always actually needed?

| Capability | When In Use only | When In Use plus `CLBackgroundActivitySession` (or `allowsBackgroundLocationUpdates`) | Always |
|---|---|---|---|
| Time a drive the user starts in the app (tap Start, then lock the phone or switch apps) | Foreground only | **Yes**, with the blue location indicator | Yes |
| Record the route and detect arrival (GPS check at `DriveCoordinator.swift:358-365`) | Foreground only | **Yes** | Yes |
| Ghost comparison during the drive | Foreground only | **Yes** | Yes |
| Warn about saved police spots during a drive | Foreground only | **Yes** | Yes |
| Auto-start a drive when the app is not running (geofence exit relaunches the app) | No | **No** (Apple: "the system doesn't launch an app with When in Use authorization") | **Yes** |
| Resume after the system kills the app mid-drive | No | No | Partly (region events can relaunch it) |

**Conclusion:**

- For the drive-timing design, **When In Use plus a background location session is enough.** The app already needs the user to open it; the stopwatch and ghost delta are on screen. The existing code (`allowsBackgroundLocationUpdates` plus the `location` background mode) already works with When In Use. `CLBackgroundActivitySession` (iOS 17, matches the deployment target) is Apple's newer, simpler way to do the same thing and shows the same blue indicator.
- **Always is only needed for hands-free auto-start with the app closed.** That is a convenience feature, not the core. I could not verify on a device whether geofence exit events are delivered to a When In Use app that holds a background session. Apple's session text says a session supports `CLMonitor` events. Treat "auto-start with When In Use if the app was opened first" as **unverified until tested on a real phone**.
- **Recommendation:** make When In Use the default and Always an **optional upgrade** that is only requested when the user turns on "Detect drive start and end" for a route. If Anthony wants zero friction for himself, he can keep Always in his own personal build. For a public build, an App Review note explaining why Always is needed is wise.

### 4.5 Suggested replacement strings

These are suggestions only. Developer applies them. Keep them in sync in `Info.plist` and `project.yml`.

**Option A (recommended: When In Use only, plus a background session during drives). Replace `NSLocationWhenInUseUsageDescription` with:**

```
Ghost Lane uses your location while a drive is in progress, even if the screen is locked or you switch apps, to time your drive, record your route, and compare it with your best run. When you tap Report police, it saves your location and the time on this iPhone.
```

With Option A, **remove** `NSLocationAlwaysAndWhenInUseUsageDescription` and the `requestAlwaysAuthorization()` call (`DriveCoordinator.swift:97-99`). Keep `UIBackgroundModes: location`.

**Option B (keep optional auto-start). Keep the Always key and use these two strings:**

`NSLocationWhenInUseUsageDescription`:
```
Ghost Lane uses your location while a drive is in progress, even if the screen is locked or you switch apps, to time your drive, record your route, and compare it with your best run. When you tap Report police, it saves your location and the time on this iPhone.
```

`NSLocationAlwaysAndWhenInUseUsageDescription`:
```
Allow Always so Ghost Lane can start timing when you leave a saved start point and stop when you arrive, even if the app is closed. During a drive it records your route and can alert you near spots where you logged a police report. Your routes and reports stay on this iPhone.
```

**Notes on these strings:**

- Both are active-voice, specific, end with a period, and describe background behaviour, saving, and the police logging, as 5.1.1(ii) asks.
- "stay on this iPhone" is true of the code today (no network code found; the Security Tester's `privacy-review.md` covers the details). MapKit search and map tiles still talk to Apple. **Delete that sentence the day an ad SDK, analytics or sync is added.**
- Matching in-app copy to change (suggested text, not applied): `DriveView.swift:88` -> `Ghost Lane needs your location to time your drives. You can turn on automatic start and stop later in a route's settings.` `RouteEditorView.swift:147` -> `Starts timing when you leave the start circle and stops when you enter the destination circle. Works best with Always location access, which you can allow when asked.` Also fix README lines 54-55, 138 and 198.

## 5. (b) Police-report feature

### 5.1 What Apple actually says

There is **no guideline that names "police sightings" or "speed traps."** The relevant text, verbatim from <https://developer.apple.com/app-store/review/guidelines/>:

- **1.4 Physical Harm:** *"If your app behaves in a way that risks physical harm, we may reject it."*
- **1.4.4:** *"Apps may only display DUI checkpoints that are published by law enforcement agencies, and should never encourage drunk driving or other reckless behavior such as excessive speed."*
- **1.4.5:** *"Apps should not urge customers to participate in activities (like bets, challenges, etc.) or use their devices in a way that risks physical harm to themselves or others."*
- **1.7 Reporting Criminal Activity:** *"Apps for reporting alleged criminal activity must involve local law enforcement, and can only be offered in countries or regions where such involvement is active."* A "police seen here" tap is not a report of a crime to anyone, so 1.7 probably does not apply. I am flagging it because a reviewer could read a "Report police" button that way. The label could be "Log police sighting" to avoid the confusion.
- **1.2 User-Generated Content** (if anything is shared): the app must have *"A method for filtering objectionable material from being posted to the app"*, *"A mechanism to report offensive content and timely responses to concerns"*, *"The ability to block abusive users from the service"* and *"Published contact information"*.
- **Intro:** *"You are responsible for making sure everything in your app complies with these guidelines, including ad networks, analytics services, and third-party SDKs."* And on personal apps: *"If you build an app that you just want to show to family and friends, the App Store isn't the best way to do that. Consider using Xcode to install your app on a device for free or use Ad Hoc distribution..."*

**The 2011 DUI-checkpoint policy.** In June 2011 Apple added a rule (then numbered 22.8) that read: *"Apps which contain DUI checkpoints that are not published by law enforcement agencies, or encourage and enable drunk driving, will be rejected."* (Macworld, <https://www.macworld.com/article/212709/apple_bans_dui_apps.html>; MacRumors, <https://www.macrumors.com/2011/06/08/apple-bans-dui-checkpoint-apps/>.) It followed a March 22, 2011 letter from Senators Reid, Schumer, Lautenberg and Udall asking Apple, Google and RIM to pull apps that show DUI checkpoints (<https://udall.unm.edu/press_releases/2011/03/22/senators-call-on-smartphone-makers-to-remove-apps-that-help-drunk-drivers-evade-police>). That rule is today's **1.4.4**. The press noted that crowd-sourced apps were the hard case, because users, not developers, supply the checkpoint locations (Autoblog, <https://www.autoblog.com/2011/06/08/apple-to-reject-apps-that-include-dui-checkpoints/>). I did not find a primary Apple page for the 2011 text; the quote above is from press reports of it.

### 5.2 Risk now (personal, not shared)

- **App Review:** no review happens for an app installed from Xcode. If it moves to TestFlight, check whether the build goes to external testers (needs Beta App Review) or only to Anthony as an internal tester. Guideline 2.2 says builds on TestFlight *"should be intended for public distribution and should comply with the App Review Guidelines."* I did not verify Apple's current TestFlight page on internal-versus-external review, so confirm it.
- **Content risk:** low. The app has no checkpoint data, publishes nothing, and says so on the Police tab. A user's private notes about where they saw a patrol car are not "DUI checkpoints published or unpublished." However, a user can tap the button at a checkpoint, and the app will then warn them near that spot on matching days. **Nothing in the app tells a driver not to drive impaired.** Add one line to the safe-use text (see F6).
- **Wording risk:** the notification title "Police reported ahead?" and the Police tab's "no warning does not mean no police" read as **avoiding enforcement**. Neutral wording is safer (F4).

### 5.3 Risk if the app goes public

- **Sharing or crowd-sourcing police locations** is the line. It would trigger 1.4.4 scrutiny (the 2011 history), 1.2 UGC duties (filtering, reporting, blocking, contact details), a backend and accounts, privacy-policy duties (5.1.1(i)), and 5.1.2 data-sharing rules. Waze and Google Maps carry user-reported police and are on the App Store (widely known; I did not verify the live listings this turn), so Apple does not ban the idea outright. Those are large products with moderation teams. A reviewer can still reject a small app whose main pitch is evading police. **Recommendation: no sharing, no "live" or "nearby reports from others," no checkpoint terms, ever, without a lawyer.**
- **Safest public path:** ship the public app **without** the police feature (keep it in Anthony's personal build), or keep it purely private and still describe it neutrally ("log a note at your location").
- **Ads (2.5.18):** *"Ads displayed in an app must be appropriate for the app's age rating, allow the user to see all information used to target them for that ad (without requiring the user to leave the app)..."*, *"Display advertising should be limited to your main app binary, and should not be included in extensions, App Clips, widgets, notifications..."*, and interstitials *"must provide easily accessible and visible close/skip buttons large enough for people to easily dismiss the ad."* Never show ads on the Drive screen while a drive is active (distraction, 1.4.5), and never pass location or police data to an ad SDK. 5.1.2(ii): *"Data collected for one purpose may not be repurposed without further consent..."*
- **$0.99 remove-ads (3.1.1):** *"If you want to unlock features or functionality within your app... you must use in-app purchase."* and *"Any credits or in-game currencies purchased via in-app purchase may not expire, and you should make sure you have a restore mechanism for any restorable in-app purchases."* Use a **non-consumable** product, add a **Restore Purchases** button, describe it in the metadata (2.3.2) and make it visible and working for the reviewer (2.1(b)). 5.1.1(ii): *"Paid functionality must not be dependent on or require a user to grant access to this data."* So ad removal must not depend on any permission.

### 5.4 Driving distraction

- **Apple:** 1.4 and 1.4.5 above. No guideline mandates a "do not use while driving" screen, but a reviewer reading a one-tap button on a driving timer will ask about it. A first-run notice, a reachable but not tap-hungry design, and a hands-free path are the sort of evidence that helps.
- **Ohio law, ORC 4511.204** (<https://codes.ohio.gov/ohio-revised-code/section-4511.204/4-4-2023>, effective April 4, 2023). (A) bars driving *"while using, holding, or physically supporting with any part of the person's body an electronic wireless communications device."* Exceptions that matter here:
  - (B)(8): *"A person using a feature or function of the electronic wireless communications device with a single touch or single swipe, provided that the person does not do either of the following during the use: (a) Manually enter letters, numbers, or symbols into the device; (b) Hold or support the device with any part of the person's body."*
  - (B)(7): navigation use, if the person does not manually enter text or hold the device.
  - (B)(3): the car is stationary outside a lane of travel or at a stop signal.
  - (B)(11): voice-operated or hands-free use.
  - Penalties (from the Ohio Department of Public Safety, <https://publicsafety.ohio.gov/who-we-are/resources/digest-of-motor-vehicle-laws/section-3-be-alert>): first offense in two years, 2 points and up to $150 (a course can avoid fine and points); second, 3 points and up to $250; third or more, 4 points, up to $500 and a possible 90-day suspension; fines doubled in work zones. The Ohio Attorney General's newsletter notes that the law is enforced as a primary offense (<https://www.ohioattorneygeneral.gov/Media/Newsletters/Criminal-Justice-Update/August-2023/How-to-report-violations-under-Ohio-new-distract>).
  - **What this means for Ghost Lane:** a single tap on a **mounted** phone is arguably inside (B)(8); a tap on a **held** phone is not. The button sits at the bottom of a **scrolling** screen (`DriveView.swift:19`, `:45`), so while a drive card, a result card and warning cards show, the driver may need to **scroll first**, which is more than "a single touch or single swipe." The big stopwatch is glanceable, but the screen stays on (`DriveCoordinator.swift:194`).
  - Other states differ. I did not research each one. LegalClarity reports that more than 30 states ban handheld use, and that tapping to mark a police location could count as an illegal app interaction (<https://legalclarity.org/is-it-illegal-to-warn-others-of-a-speed-trap/>). That is a secondary source.
- **CarPlay (F7):** CarPlay needs a category entitlement. Apple's CarPlay Developer Guide (<https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf>) lists audio, communication, driving task, EV charging, fueling, navigation, parking, public safety, quick food ordering, video and voice-based conversational. Driving-task apps *"must enable tasks people need to do while driving. Tasks must actually help with the drive, not just be tasks that are done while driving."* "Public safety" is for *"public safety organizations"*, not for civilians logging police. Ghost Lane has no CarPlay entitlement or code today. **Do not add a CarPlay report button or a CarPlay timer for this app.** A request would likely be refused and would invite attention to the police feature.
- **Better hands-free route (suggestion):** App Intents / Siri Shortcut for "Log police sighting" that works from the Action Button or a voice command, instead of a screen tap. Guideline 2.5.11 allows SiriKit and Shortcuts for intents the app really handles. Confirm that the intent works with the phone locked and mounted.

### 5.5 State and local laws on police-location apps

- I found **no Ohio statute that specifically bans a personal log or app that records where police were seen.** I did not do an exhaustive search of Ohio law or any city ordinance. Ohio treats radar detectors in private cars as legal (secondary source: <https://cityrulelookup.com/states/ohio/vehicle-equipment/radar-detectors>). Ohio has no equivalent of Virginia's ban.
- **Virginia** bans devices that *"detect or purposefully interfere with or diminish the measurement capabilities of any radar, laser, or other device or mechanism employed by law-enforcement personnel"* (Va. Code 46.2-1079, <https://law.lis.virginia.gov/vacode/title46.2/chapter10/section46.2-1079/>). A tap-to-log app does not detect radar, so it likely falls outside it; Volokh's analysis (<https://volokh.com/2009/10/13/are-smartphone-apps-that-record-police-speed-traps-radar-detectors/>) says the same of crowd-sourced speed-trap apps, but he is not a court. **Washington, D.C.** has a similar radar-detector ban (secondary source above). **Federal rule for large commercial vehicles:** 49 CFR 392.71 bans radar detectors in covered commercial vehicles (cited by LegalClarity; the app has no radar-detection feature, so it should not apply).
- **Flag for counsel:** any feature that **helps drivers avoid DUI checkpoints, or records impaired-driving enforcement,** and any state that treats "interfering with law enforcement" broadly. This review does not settle those.

### 5.6 Speed and "racing" framing

- **Apple:** 1.4.4: apps *"should never encourage... reckless behavior such as excessive speed."* 1.4.5 covers challenges that risk harm. (The brief cited 1.4.1/1.4.3; those are the medical and substance rules, so they do not apply.)
- **In the app:** `DriveView.swift:78` *"Race your best run."*; `DriveView.swift:29` *"time every run and race your best one."*; `README.md:4` *"best one as your ghost to race against"*; "New personal best" (`DriveView.swift:181`); a live **"-0:12 vs ghost"** delta coloured green when ahead (`DriveView.swift:149`); an "Avg speed ... mph" tile (`Views/DriveDetailView.swift:62`, `:87-90`).
- **Ohio ORC 4511.251** (<https://codes.ohio.gov/ohio-revised-code/section-4511.251>, effective Oct 24, 2024) defines street racing to include *"the operation of one or more vehicles over a common selected course, from the same point to the same point, wherein timing is made of the participating vehicles involving competitive accelerations or speeds."* It also says *"Persons rendering assistance in any manner to street racing... shall be equally charged as the participants."* The statute is aimed at competitive racing with "participating vehicles," and a solo commuter checking their own time is not obviously within it. **But "race," "personal best" and a live ahead-or-behind counter on a public road is language a prosecutor, an insurer or a reviewer can quote back.** Ask counsel before any public launch.
- **Recommendation:** reword so the goal is **consistency and trip planning**, not speed; do not show mph on the live screen; do not rank users or share times; add the safe-use line from F6.

## 6. Detailed findings

### F1 (High): one-tap police report and alerts while driving

- **Evidence:** `DriveView.swift:45`, `:222-256` (button, always enabled when authorized, below the scroll fold); `DriveCoordinator.swift:294-305` (no speed or motion check); `DriveCoordinator.swift:322-328` (notification "Police reported ahead?" while driving); `DriveCoordinator.swift:194` (screen kept on).
- **Rules:** Guidelines 1.4, 1.4.5; ORC 4511.204(A), (B)(8), (B)(11).
- **Recommendation:**
  1. Pin the report button in a fixed place so it needs **one touch and no scrolling**.
  2. Add a hands-free way (Siri/App Intent, section 5.4) so nobody has to touch the phone.
  3. Show the first-run safe-use notice (F6).
  4. Keep the interface glanceable: no text entry, no maps or lists on the Drive tab while a drive is active.
  5. Make warnings **short and neutral**, for example "Saved spot nearby", and do not speak or vibrate beyond one cue.
  6. Do not add anything that needs more than one tap while the car moves.
- Coordinate with the UI Auditor (`docs/ui-audit.md`) on layout.

### F2 (High for public, Medium today): Always and background scope

- **Evidence:** section 3, section 4.3, section 4.4.
- **Rules:** 5.1.1(iii), 5.1.1(iv), 5.1.5, 2.5.4; Apple's authorization and background guidance quoted in 4.2.
- **Recommendation:** Option A or B in 4.5. Ask for permission once, in context, with a single "Continue" style pre-prompt (the HIG says a pre-prompt screen should have one button and no cancel). Do not tell users to pick "Always". Use `CLBackgroundActivitySession` while a drive is active and recreate it on a background relaunch if Always is kept.

### F3 (High if public): sharing police locations

- **Evidence:** none today. `PoliceSighting` has no network path; SwiftData is on-device (`GhostLaneApp.swift:13`). README says all data stays on the device.
- **Rules:** 1.4.4, 1.2, 1.7 (possible misread), 5.1.1(i), 5.1.2; section 5.3.
- **Recommendation:** do not build sharing, accounts, "nearby reports," or any checkpoint language. If the idea comes back, stop and get legal advice first. This is a policy decision for Anthony via the CEO.

### F4 (Medium): racing and speed wording

- **Evidence:** section 5.6 list of lines.
- **Rules:** 1.4.4, 1.4.5; ORC 4511.251 (for counsel).
- **Recommendation:** suggested neutral copy:
  - `DriveView.swift:78` "Race your best run." -> `Know your usual time.`
  - `DriveView.swift:29` "...race your best one." -> `Ghost Lane will time every drive and compare it with your usual best.`
  - Rename "ghost" shown on the live screen as a **comparison**, show elapsed time only, and never colour "ahead" as a win while moving. A calmer option is to show the comparison only **after** the drive ends.
  - Keep "New personal best" off the live screen. Replace with `Drive saved. Usual best: 0:00.`
  - Add under the stopwatch or on arrival: `Follow posted speed limits and traffic laws. Ghost Lane times trips. It is not for racing.`
  - Police alert title: `Police reported ahead? (N m)` -> `Saved spot nearby (N m)`.

### F5 (Medium): purpose strings

- See 4.3 to 4.5. Replace with Option A or B.

### F6 (Medium): safe-use warning only on the Police tab

- **Evidence:** the only safety text is `SightingsView.swift:150`. The Drive tab, where the button and the stopwatch live, has none.
- **Rules:** 1.4, 1.4.5; ORC 4511.204.
- **Recommendation:** one first-launch notice, then a short footer on the Drive tab. Suggested text:
  - First launch (single "I understand" button): `Ghost Lane is for use by a driver only when it is safe and legal. Mount your phone, don't hold it, and don't touch it while the car is moving unless the law in your state allows it. Never drive while impaired. Follow posted speed limits and traffic laws.`
  - Drive-tab footer: `Don't use your phone while driving unless it is hands-free and legal where you are.`
  - Police tab line to add to `SightingsView.swift:150`: `Never drive while impaired.`

### F7 (Low): CarPlay

- See 5.4. No action beyond "do not add it."

### F8 (Low now, Medium if public): state and local laws

- See 5.5. Recommendation: get a lawyer's one-page review before any public launch, especially if the police feature stays. List the states you plan to release in; the App Store default is worldwide, and you can **limit availability by country in App Store Connect** (confirm in Apple's docs before relying on it).

### F9 (Low, future): ads, ATT, privacy labels, IAP

- **ATT:** (<https://developer.apple.com/documentation/apptrackingtransparency>) *"Your app needs to use the App Tracking Transparency framework if it collects data about people and shares it with other companies to track them across apps and websites."* Guideline 5.1.2(i): *"You must receive explicit permission from users via the App Tracking Transparency APIs to track their activity."* If the ad SDK tracks, add `NSUserTrackingUsageDescription` and show the ATT prompt. Non-personalised ads with no tracking may avoid the prompt, depending on the SDK; check the SDK's docs.
- **Privacy details ("nutrition labels"):** Apple's HIG says you *"must provide details about your privacy practices and the privacy-relevant data you collect"* when you submit (<https://developer.apple.com/design/human-interface-guidelines/privacy>). Today (no network, no SDK) the likely answer is "Data Not Collected", but with any ad SDK, analytics, or crash reporter the label must list what the SDK collects (device ID, coarse location, usage data). Check the SDK's own privacy manifest. I did not fetch Apple's App Privacy Details page this turn.
- **Location plus ads (5.1.2):** location may be shared with third parties *"to improve the app or serve advertising"* only with disclosure and permission; configure the SDK for no precise location; keep police and route data out of it.
- **Privacy policy (5.1.1(i)):** required in App Store Connect and inside the app for a public release. It must say what data is kept, how long, and how to delete it.
- **Other:** `ITSAppUsesNonExemptEncryption` is already false (`Info.plist:113-114`); re-check if any SDK adds encryption. Answer the age-rating questions honestly (2.3.6). Do not enter the Kids Category (1.3 bans third-party ads there).

### F10 (Low): data-handling notes

- Swipe-to-delete only reaches the **latest 50** reports (`SightingsView.swift:117`, `:129`). A public release needs a way to delete **all** location history (5.1.1(i): retention and deletion).
- Breadcrumbs include speed per point (`DriveCoordinator.swift:347`) and an in-progress trail is kept in `UserDefaults` (`:272-273`). That is the Security Tester's area; I note it only because a speed history is sensitive and the strings say "stays on this iPhone."

## 7. Open questions for Anthony (via the CEO)

1. Is hands-free auto-start with the app closed a must-have, or is "open the app, tap Start" fine? That decides Option A or B.
2. Will the police feature ever be shared, crowd-sourced, or included in the public build? Recommendation: no.
3. Which states or countries would a public release cover? That sets how far a lawyer needs to look.
4. Is the "race the ghost" idea a core brand, or can it become "compare with your usual best"? It affects F4.
5. Will the personal build go through TestFlight (internal only) or just be installed from Xcode? That affects whether Apple ever reviews it.
6. Does Anthony want a hands-free way to log a sighting (Siri/Action Button)? It is the best answer to F1.

## 8. What I could not confirm

- Whether geofence exit events reach a When In Use app holding a `CLBackgroundActivitySession` after the app has been opened (needs a real-device test; Test Engineer's plan).
- TestFlight internal-versus-external review rules (not fetched).
- Apple's App Privacy Details page and the CLBackgroundActivitySession reference page (the doc page did not return its text to my fetch; I used Apple's WWDC23 session text and the Core Location guides instead).
- Laws in states other than Ohio and Virginia, and any city ordinance. State summaries come from secondary sources and are labelled so.

## 9. Source list

- App Review Guidelines: <https://developer.apple.com/app-store/review/guidelines/>
- Requesting authorization: <https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services>
- Background updates: <https://developer.apple.com/documentation/corelocation/handling-location-updates-in-the-background>
- `requestAlwaysAuthorization`: <https://developer.apple.com/documentation/corelocation/cllocationmanager/requestalwaysauthorization()>
- `allowsBackgroundLocationUpdates`: <https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates>
- Region monitoring: <https://developer.apple.com/documentation/corelocation/monitoring-the-user-s-proximity-to-geographic-regions>
- Info.plist keys: <https://developer.apple.com/documentation/bundleresources/information-property-list/nslocationwheninuseusagedescription> and <https://developer.apple.com/documentation/bundleresources/information-property-list/nslocationalwaysandwheninuseusagedescription>
- WWDC23 "Discover streamlined location updates": <https://developer.apple.com/videos/play/wwdc2023/10180/>
- HIG, Privacy: <https://developer.apple.com/design/human-interface-guidelines/privacy>
- App Tracking Transparency: <https://developer.apple.com/documentation/apptrackingtransparency>
- CarPlay Developer Guide: <https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf>
- 2011 DUI policy: <https://www.macworld.com/article/212709/apple_bans_dui_apps.html>, <https://www.macrumors.com/2011/06/08/apple-bans-dui-checkpoint-apps/>, <https://www.autoblog.com/2011/06/08/apple-to-reject-apps-that-include-dui-checkpoints/>, <https://udall.unm.edu/press_releases/2011/03/22/senators-call-on-smartphone-makers-to-remove-apps-that-help-drunk-drivers-evade-police>
- Ohio ORC 4511.204: <https://codes.ohio.gov/ohio-revised-code/section-4511.204/4-4-2023>; penalties: <https://publicsafety.ohio.gov/who-we-are/resources/digest-of-motor-vehicle-laws/section-3-be-alert>; AG note: <https://www.ohioattorneygeneral.gov/Media/Newsletters/Criminal-Justice-Update/August-2023/How-to-report-violations-under-Ohio-new-distract>
- Ohio ORC 4511.251: <https://codes.ohio.gov/ohio-revised-code/section-4511.251>
- Virginia Code 46.2-1079: <https://law.lis.virginia.gov/vacode/title46.2/chapter10/section46.2-1079/>
- Secondary: <https://legalclarity.org/is-it-illegal-to-warn-others-of-a-speed-trap/>, <https://volokh.com/2009/10/13/are-smartphone-apps-that-record-police-speed-traps-radar-detectors/>, <https://cityrulelookup.com/states/ohio/vehicle-equipment/radar-detectors>
