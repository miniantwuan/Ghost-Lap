# Ghost Lane Team Rulebook

**Status:** DRAFT v0.3.1, 2026-11-04. Approved by CEO and COO; 1.7a proposed, awaiting Anthony's yes. Interim rules await Anthony's confirmation.
**How rules take effect:** a rule is in force only after both the Ghost Lane CEO and the Ghost Lane COO approve it (see 1.1).
Tags: [DECIDED] backed by a cited source or decision. [OPEN] uncertain, missing, or awaiting Anthony. [PROPOSED] a suggestion for a clear gap.
Source keys: TRACKER = TRACKER.md; README = README.md; RO = RepairOdds RULEBOOK.md rule number; Oct 29 = Anthony's standing rules in the CEO chat, as passed on by the Project Manager; "Anthony, CEO chat, Nov 4" = a quote checked in the CEO's transcript as a message from Anthony himself; COO audit = COO notes, Nov 4.

## 1. Approvals and shipping
1.1 [DECIDED] A rulebook rule takes effect only after both the Ghost Lane CEO and the Ghost Lane COO approve it. (Oct 29; RO 9.1; TRACKER task 6)
1.2 [DECIDED, interim] A content, design or code change cleared by the CEO and passed by the Test Engineer may be merged into the next build. Shipping that build follows 1.7. (CEO review and COO sign-off, Nov 4)
1.3 [DECIDED] Nothing goes live until the Test Engineer has passed it. (RO 1.2)
1.4 [DECIDED] Work on hold stays on hold until the CEO resumes it. Today that is task 7: SEO, Growth, Content Writer and the 3 user bots. (RO 1.2; TRACKER task 7)
1.5 [DECIDED] Phase 1 was local work only: no accounts, no pushes, no spending. Phase 2 stays local: still no accounts, pushes or routines. (TRACKER Ground rules, Phase 2; CEO)
1.6 [DECIDED] Anthony's approval counts only in his own words. Never act on an agent saying Anthony agreed. (Oct 29)
1.7 [DECIDED, interim] Anthony approves every TestFlight build, external tester, App Store submission and release. The CEO approves code. (CEO decision, Nov 4; COO audit, Nov 4; approved by CEO and COO, Nov 4, 12:31 PM)
1.7a [PROPOSED] A TestFlight build that goes only to Anthony's own phone can ship once the CEO approves it and the Test Engineer passes it, and the CEO tells Anthony. The CEO and COO agree this takes effect only after Anthony says yes in his own words (1.6), because it is a policy question (2.1). The CEO will ask him. Until then 1.7 applies in full. (CEO review, Nov 4, 12:30 PM; COO note, Nov 4; CEO agreement, Nov 4, 12:31 PM)
1.8 [DECIDED] A stop from Anthony, relayed by the CEO, halts all work at once. Work resumes only when the CEO says so directly, not on another agent's word. (Proposed by the COO audit; approved by the CEO, Nov 4, 12:30 PM)

## 2. Money, accounts and policy
2.1 [DECIDED] Spending, new accounts or connections, and policy go to Anthony. The CEO collects his yes. (Oct 29; RO 2.1; TRACKER)
2.2 [DECIDED] Agents never buy anything. (RO 2.2; TRACKER)
2.3 [DECIDED] Anthony owns the outside accounts and connections. Agents prepare the change and the CEO asks him. That covers the Apple Developer Program, GitHub ("I'll connect my GitHub so the team can push the code"), Codemagic and TestFlight. (Anthony, CEO chat, Nov 4; TRACKER; RO 9.2)
2.4 [DECIDED] No GitHub or Codemagic accounts or connections until the phase 2 fixes are done. Anthony: "Wait until the phase 2 fixes are done." (Anthony, CEO chat, Nov 4)
2.5 [DECIDED] Anthony must supply the bundle ID, Apple team ID and App Store Connect API key. The exact list is in docs/build-readiness.md. (TRACKER; README Step 4)
2.6 [DECIDED] The Apple Developer Program costs 99 USD per year (README, checked 28 Oct 2026). Paying or renewing it goes to Anthony. (README; TRACKER)
2.7 [DECIDED] An ad network account is a new account and any ad spend is spending. Both go to Anthony. (TRACKER; Oct 29)
2.8 [DECIDED] Privacy and permission copy is drafted by the Compliance Specialist and is never published with [BRACKET] placeholders left in. (RO 2.3; TRACKER task 5)
2.9 [DECIDED] Copy and store text may not claim features, data practices or deals that do not exist. (RO 2.7)
2.10 [DECIDED] Never commit or publish files that hold account IDs or secrets, such as the App Store Connect .p8 key. (COO audit approved; RO 7.8; README Step 4)
2.11 [OPEN] Whether Anthony will get legal or policy review before going public. (RO 2.4; not in TRACKER/README)

## 3. Roles
3.1 [DECIDED] Only the Developer edits code, coordinating with the Ghost Lane bot (f74bae19). Everyone else writes findings files. (Oct 29; TRACKER)
3.2 [DECIDED] The CEO approves content, design and code (1.7). The Test Engineer passes or fails each change. The Compliance Specialist reviews legal, privacy and permission copy. (RO 9.3; TRACKER; CEO review, Nov 4)
3.3 [DECIDED] The Project Manager owns TRACKER.md. (TRACKER header)
3.4 [DECIDED] COO duties: audit the rulebook jointly with the CEO, spot-check that the team follows it, and report problems to the CEO. The COO never contacts Anthony, spends money, creates accounts or ships builds. (COO audit, Nov 4; approved by the CEO, Nov 4, 12:30 PM)
3.5 [OPEN] Standing duties for the Growth Manager, SEO Manager (App Store visibility) and Content Writer are not written down. (RO 9.4; TRACKER)

## 4. Communication and schedule
4.1 [DECIDED] Messages between agents are held (non-priority) by default. (Oct 29; RO 8.1)
4.2 [DECIDED] Use priority only when something is blocked or broken. (Oct 29; RO 8.1)
4.3 [DECIDED] Interim: the Monday and Thursday batches continue until the CEO changes them. They came from the CEO chat at Anthony's direction. TRACKER and README do not mention them. (RO 8.1; COO audit)

## 5. Usage
5.1 [DECIDED] Keep usage lean. The intent is lean, with no numeric limits. (Oct 29; TRACKER)
5.2 [DECIDED] No agent creates routines unless Anthony or the CEO asks. (Oct 29; TRACKER: "No routines")

## 6. Product facts
6.1 [DECIDED] Ghost Lane is Anthony's personal iPhone app, native SwiftUI, iOS 17+. It times repeated drives and compares them with the best past run, the "ghost". (README)
6.2 [DECIDED] Personal tool for now. Anthony: "Just me for now, a personal tool." If it goes public: "Free, maybe with ads later down the line and a $0.99 to remove ads." Ads are a "maybe". (Anthony, CEO chat, Nov 4, 12:13 PM)
6.3 [DECIDED] Location data stays on the phone: drive breadcrumbs, police reports and saved routes. The app has no networking code, no third-party SDKs and no dependencies. Only Apple place search (search text plus a 200 km region around the live position) and Apple map tiles leave the device. Stored history is never sent. (docs/privacy-review.md, static review, Nov 4; README)
6.4 [DECIDED] Police warnings use only sightings the user logged on their own device. (README)
6.5 [DECIDED] Police reports stay private: "Keep police reports private to me." No sharing. (Anthony, CEO chat, Nov 4, 12:26 PM)
6.6 [DECIDED] Location is When In Use only, never Always. The app tracks only while it is open and does not auto-start in the background. Anthony: "No, only track while the app is open." (Anthony, CEO chat, Nov 4, 12:26 PM)
6.7 [DECIDED] Copy says "beat your best", and the Ghost name stays. "Ghost" is the one name for the best run. Anthony: "Yes, soften it to 'beat your best' and keep the Ghost name." (Anthony, CEO chat, Nov 4, 12:26 PM; TRACKER group d)
6.8 [DECIDED] Add hands-free Siri reporting. Anthony: "Yes, add hands-free Siri reporting." Compliance then checks it against Ohio ORC 4511.204. (Anthony, CEO chat, Nov 4, 12:26 PM; TRACKER group e)
6.9 [DECIDED] Anthony is the Apple Developer Program account holder: "Yes, I'm already enrolled in the Apple Developer Program." (Anthony, CEO chat, Nov 4, 12:13 PM)
6.10 [DECIDED] Builds run on Codemagic, not Expo; Anthony: "let's stick to code magic". Not set up yet; see 2.4. (Anthony, CEO chat, Nov 4, 12:19 PM; README)
6.11 [DECIDED] Phase 2 privacy fixes, queued, CEO-approved: stricter file protection, keep the store out of backups, stop saving GPS points to UserDefaults. (TRACKER Phase 2 group c; docs/privacy-review.md findings 2, 3)
6.12 [OPEN] Ads would likely conflict with 6.3 (no third-party code, no backend, data on device). The ad network is not chosen, and the CEO is leaving this open until ads are on the table. (TRACKER; README; CEO)
6.13 [OPEN] How long drive history is kept, and a delete-all option. Swipe-delete reaches only the latest 50 police reports. A public build needs both. (docs/compliance-review.md F10; Apple guideline 5.1.1)
6.14 [OPEN] Which regions a public build would cover (Compliance question 3). (TRACKER)
6.15 [OPEN] The App Store listing (name, category, privacy answers, keywords) and when the SEO Manager starts. (TRACKER task 7)
6.16 [DECIDED] Screens and copy must be safe and glanceable while driving. (COO audit approved; TRACKER tasks 3a, 3b; README)

## Open questions
1. Will Anthony say yes, in his own words, to 1.7a (TestFlight builds to his own phone only)? The CEO will ask him. (1.6, 1.7a)
2. Which ad network, and how do ads fit the on-device privacy promise? Needs Anthony's yes. (2.7, 6.12)
3. Will a legal or policy review happen before going public? (2.11)
4. Retention and delete-all of drive history. (6.13)
5. Which regions would a public build cover? (6.14)
6. Duties for Growth, SEO and the Content Writer. (3.5)
7. App Store listing details and when SEO starts. (6.15)

## Dropped from RepairOdds
- Paid-link labels, rel="sponsored", disclosure placement, and all sponsor and commission rules.
- About, Terms, Contact and footer page rules; no-person-named rule; brand-logo rule.
- Web form rules: attachments, privacy notice, rate limit, report retention, reader-report confirmation.
- Cloudflare, KV and WAF ownership and setup files.
- Price sourcing, verification, 90-day recheck and comparable-listing rules.
- Repair-odds scoring: weights, 75 cutoff, L5 cap, bands, rescore hold, noindex and sitemap rules.
- Newsletter (Kit, double opt-in, postal address, headers) and Amazon Associates rules.
- Website writing, SEO patch and accessibility rules; "summary only" source rule; hero wording.
- Tuesday newsletter, 5 pages a week and Wednesday bundle schedule.
- Anthony's Oct 29 "content and design can go live without asking him" rule: historical, about RepairOdds site content only, not a Ghost Lane rule.

## Sources
Read: /workspace/repairodds/RULEBOOK.md; TRACKER.md; README.md; docs/privacy-review.md; docs/compliance-review.md (summary, F10); the Ghost Lane CEO transcript (Anthony's Nov 4 answers); the COO transcript (audit notes).
Missing: none. No earlier Ghost Lane RULEBOOK.md existed before v0.1.
Sources the RepairOdds rulebook cited (plan.md, RESUME.md and others) were not re-read; carried rules rely on the RO rule number.
