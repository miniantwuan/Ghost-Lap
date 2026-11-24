#!/usr/bin/env python3
"""Guard rails for ads, Remove Ads and privacy. Run from the repo root (or any cwd; the script finds the repo):

    python3 ci/check-ads.py            # normal CI check
    python3 ci/check-ads.py --self-test  # checks the StoreKit name-collision scanner on samples
    python3 ci/check-ads.py --release  # also requires Ghost Lap's real AdMob IDs behind the production path

Invoked by AdsConfigTests during `swift test`, and by the simulator-build workflow in codemagic.yaml.

Fails if:
  * anything asks for tracking: NSUserTrackingUsageDescription in Info.plist / project.yml, an
    `import AppTrackingTransparency`, ATTrackingManager, or advertisingIdentifier / ASIdentifierManager in app code;
  * GoogleMobileAds is imported outside Services/AdsSDK.swift and Views/AdBannerSlot.swift;
  * a banner (`.adBanner(` / `AdBannerSlot(`) appears outside History, Routes, Plan and the summary
    (DriveDetailView), e.g. on the live Drive / Track / walk-run screens;
  * the non-personalized extra (npa=1), personalization-disabled, tagForUnderAgeOfConsent=false, the
    coarse-location opt-out, or setPublisherFirstPartyIDEnabled(false) before start() is missing;
  * `-uitest-appstore-hide-ads` / hideAppStoreAds is reachable in Release code (it must be DEBUG-only
    and require `-uitest-demo`);
  * the AdMob app ID differs between AdConfig.swift, Info.plist and project.yml; the real banner unit is reachable
    other than through AdUnitSelector's production path (non-DEBUG + verified production AppTransaction), the
    test unit is not Google's, or AppTransaction.refresh() is called; or SKAdNetworkItems lacks
    Google's cstr6suwn9 or differs between Info.plist and project.yml;
  * the Remove Ads product ID differs between RemoveAdsEntitlement.swift and StoreKit/RemoveAds.storekit, the
    .storekit product is not a $0.99 non-consumable, or the scheme / project.yml do not reference it;
  * StoreKit's AppStore members are used bare (our SwiftData `AppStore` class shadows StoreKit's; write
    `StoreKit.AppStore.sync()` etc.), or StoreKit's Transaction streams are used bare in a file importing SwiftUI;
  * the privacy manifest declares tracking, tracking domains, Precise Location, or values that do not
    match the Nov 24 App Privacy answers (listing section 9): Device ID, Advertising Data, Product
    Interaction and Coarse Location must be linked and not tracking, with Third-Party Advertising,
    Developer Advertising and Analytics purposes; Performance Data and Other Diagnostic Data stay
    not linked with those same purposes; Crash Data stays not linked, Analytics only;
  * GADDelayInitialization is not true in both Info.plist and project.yml, or the Remove Ads launch gate is
    bypassed: MobileAds.shared.start() outside AdsSDK, AdsSDK.startIfNeeded without `guard gate.mayStartSDK(`
    first, a BannerView built anywhere but after `guard ... AdsSDK.startIfNeeded(gate: ...) else { return }`, the
    slot not gated on purchases.adsGate, or PurchaseStore not opening the gate only from refreshEntitlements()
    (pre-submit security check: no SDK activity until StoreKit has answered this launch).
Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import json
import plistlib
import re
import sys
from pathlib import Path

PRODUCT_ID = "com.ghostlane.mini.removeads"
PRIVACY_URL = "https://miniantwuan.github.io/ghostlap-privacy/"
GOOGLE_TEST_PUBLISHER = "ca-app-pub-3940256099942544"
# Anchored / inline adaptive banner test unit, not the fixed-size units
# (…/2934735716 or …/6300978111) which return 320x50 / 320x100 creatives.
GOOGLE_TEST_BANNER = "ca-app-pub-3940256099942544/2435281174"
GOOGLE_FIXED_SIZE_TEST_BANNERS = (
    "ca-app-pub-3940256099942544/2934735716",
    "ca-app-pub-3940256099942544/6300978111",
)
# Ghost Lap's real AdMob IDs (Release builds).
REAL_APP_ID = "ca-app-pub-7377182278016021~5835415952"
REAL_BANNER = "ca-app-pub-7377182278016021/2226188484"
CONTACT_EMAIL = "ahoudeshell+ghostlap@mail.grokbot.com"
GOOGLE_SKAN = "cstr6suwn9.skadnetwork"
ADS_IMPORT_ALLOWED = {"GhostLane/Services/AdsSDK.swift", "GhostLane/Views/AdBannerSlot.swift"}
BANNER_ALLOWED = {
    "GhostLane/Views/HistoryView.swift",
    "GhostLane/Views/RoutesView.swift",
    "GhostLane/Views/PlanView.swift",
    "GhostLane/Views/DriveDetailView.swift",
    "GhostLane/Views/AdBannerSlot.swift",  # defines the modifier
}
NEVER_BANNER = {
    "GhostLane/Views/DriveView.swift",
    "GhostLane/Views/TrackLiveView.swift",
    "GhostLane/Views/MarkersView.swift",
    "GhostLane/Views/RouteEditorView.swift",
    "GhostLane/Views/TrackEditorView.swift",
    "GhostLane/Views/ModeStartButton.swift",
}


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir() and (p / "project.yml").is_file():
            return p
    sys.exit("check-ads: could not find the repo root")


def strip_comments(src: str) -> str:
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    return re.sub(r"//[^\n]*", "", src)


# Our SwiftData `final class AppStore` (Services/AppStore.swift) shadows StoreKit's `AppStore`, so StoreKit's
# members must be written `StoreKit.AppStore.…` (503be8e failed: "type 'AppStore' has no member 'sync'").
# SwiftUI also has a `Transaction` type, so StoreKit's transaction streams need `StoreKit.Transaction.…` in any
# file that imports SwiftUI.
BARE_APPSTORE = re.compile(r"(?<![\w.])AppStore\.(sync|Environment|showManageSubscriptions|requestReview)\b")
BARE_TRANSACTION = re.compile(r"(?<![\w.])Transaction\.(currentEntitlements|updates|latest|all|unfinished)\b")


def storekit_name_errors(path: str, src: str) -> list[str]:
    """Bare StoreKit names that collide with our types (AppStore) or SwiftUI's (Transaction)."""
    out = []
    code = strip_comments(src)
    for m in BARE_APPSTORE.finditer(code):
        line = code.count("\n", 0, m.start()) + 1
        out.append(f"{path}:{line}: write StoreKit.AppStore.{m.group(1)} (our AppStore class shadows StoreKit's)")
    if re.search(r"^\s*import\s+SwiftUI\b", code, re.M):
        for m in BARE_TRANSACTION.finditer(code):
            line = code.count("\n", 0, m.start()) + 1
            out.append(f"{path}:{line}: write StoreKit.Transaction.{m.group(1)} (SwiftUI.Transaction is in scope)")
    return out


def check_publisher_first_party_id(sdk: str) -> list[str]:
    """The publisher first-party ID must be turned off, and that call must run before start()."""
    code = strip_comments(sdk)
    enabled = re.search(r"setPublisherFirstPartyIDEnabled\s*\(\s*false\s*\)", code)
    if not enabled:
        return ["AdsSDK.swift: turn off the publisher first-party ID "
                "(setPublisherFirstPartyIDEnabled(false)) before start()"]
    starts = list(re.finditer(r"MobileAds\.shared\.start\s*\(", code))
    if not starts:
        return ["AdsSDK.swift: MobileAds.shared.start must be called"]
    if any(s.start() < enabled.start() for s in starts):
        return ["AdsSDK.swift: setPublisherFirstPartyIDEnabled(false) must run before MobileAds.shared.start()"]
    return []


HIDE_ADS_FLAG = "-uitest-appstore-hide-ads"


def release_only(src: str) -> str:
    """The code a Release build compiles: drops `#if DEBUG` regions (keeps their `#else` branch)."""
    out: list[str] = []
    stack: list[bool] = []
    for line in src.splitlines():
        t = line.strip()
        if t.startswith("#if"):
            stack.append(t == "#if DEBUG")
            out.append("")
            continue
        if t.startswith("#else") and stack:
            stack[-1] = False if stack[-1] else stack[-1]
            out.append("")
            continue
        if t.startswith("#endif") and stack:
            stack.pop()
            out.append("")
            continue
        out.append("" if any(stack) else line)
    return "\n".join(out)


def check_appstore_hide_ads(files: dict[str, str]) -> list[str]:
    """The App Store capture flag that hides banners must exist, require the demo launch,
    and never compile into a Release build (the 6.1-inch run still shows ads)."""
    errors: list[str] = []
    launch = files.get("GhostLane/Logic/UITestDemoData.swift", "")
    if "hideAdsArgument" not in launch or HIDE_ADS_FLAG not in launch:
        errors.append("UITestDemoData.swift: define -uitest-appstore-hide-ads for the App Store capture pass")
    compact = "".join(launch.split())
    if launch and "isDemo(arguments)&&arguments.contains(hideAdsArgument)" not in compact:
        errors.append("UITestDemoData.swift: hideAppStoreAds must require -uitest-demo")
    slot = files.get("GhostLane/Views/AdBannerSlot.swift", "")
    if "UITestLaunch.hideAppStoreAds" not in slot:
        errors.append("AdBannerSlot.swift: honor UITestLaunch.hideAppStoreAds inside #if DEBUG")
    for path, text in files.items():
        if not path.startswith("GhostLane/") or not path.endswith(".swift"):
            continue
        rel = release_only(text)
        if HIDE_ADS_FLAG in rel or "hideAppStoreAds" in rel:
            errors.append(f"{path}: App Store hide-ads flag must not compile into Release")
    return errors


DELAY_KEY = "GADDelayInitialization"


def check_delay_key(info: dict, project_yml: str) -> list[str]:
    """GADDelayInitialization must be true in Info.plist and in project.yml (so XcodeGen keeps it)."""
    out = []
    if info.get(DELAY_KEY) is not True:
        out.append(f"Info.plist: {DELAY_KEY} must be true (no SDK work before AdsSDK.startIfNeeded)")
    if not re.search(rf"^\s*{DELAY_KEY}:\s*(true|YES)\s*$", strip_comments_yaml(project_yml), re.M):
        out.append(f"project.yml info.properties: {DELAY_KEY}: true missing (XcodeGen would drop it)")
    return out


def strip_comments_yaml(text: str) -> str:
    return re.sub(r"#[^\n]*", "", text)


def _func_body(code: str, header: str) -> str | None:
    """Text of the first function whose declaration matches `header`, up to the matching closing brace."""
    m = re.search(header, code)
    if not m:
        return None
    i = code.find("{", m.end() - 1 if code[m.end() - 1] == "{" else m.end())
    if i < 0:
        return None
    depth = 0
    for j in range(i, len(code)):
        if code[j] == "{":
            depth += 1
        elif code[j] == "}":
            depth -= 1
            if depth == 0:
                return code[i + 1:j]
    return None


GATED_BANNER = re.compile(r"guard\b[^{]*?AdsSDK\.startIfNeeded\(gate:[^{]*?else\s*\{\s*return\b", re.S)


def check_entitlement_gate(swift: dict[str, str]) -> list[str]:
    """SDK start and BannerView construction are reachable only through the AdsGate launch gate."""
    out = []
    sdk_path, slot_path = "GhostLane/Services/AdsSDK.swift", "GhostLane/Views/AdBannerSlot.swift"
    store_path, gate_path = "GhostLane/Services/PurchaseStore.swift", "GhostLane/Logic/AdsGate.swift"
    code = {p: strip_comments(src) for p, src in swift.items()}
    for path, c in code.items():
        if re.search(r"MobileAds\.shared\.start\s*\(", c) and path != sdk_path:
            out.append(f"{path}: MobileAds.shared.start() only in AdsSDK.startIfNeeded (behind AdsGate)")
        if re.search(r"\bBannerView\s*\(", c) and path != slot_path:
            out.append(f"{path}: BannerView may only be built in AdBannerSlot.swift, behind AdsGate")
        if re.search(r"AdsSDK\.startIfNeeded\(\s*\)", c):
            out.append(f"{path}: AdsSDK.startIfNeeded() must take the gate: startIfNeeded(gate:adsRemoved:sessionActive:)")
    sdk = code.get(sdk_path, "")
    body = _func_body(sdk, r"static func startIfNeeded\(gate: AdsGate[^)]*\)[^{]*\{")
    if body is None:
        out.append(f"{sdk_path}: static func startIfNeeded(gate: AdsGate, ...) not found")
    else:
        first = next((l.strip() for l in body.splitlines() if l.strip()), "")
        if not first.startswith("guard gate.mayStartSDK("):
            out.append(f"{sdk_path}: startIfNeeded must begin with `guard gate.mayStartSDK(...) else {{ return false }}`")
        start = re.search(r"MobileAds\.shared\.start\s*\(", body)
        if not start:
            out.append(f"{sdk_path}: MobileAds.shared.start() must be inside startIfNeeded(gate:)")
    if body is not None and re.search(r"MobileAds\.shared\.start\s*\(", sdk.replace(body, "")):
        out.append(f"{sdk_path}: MobileAds.shared.start() outside startIfNeeded(gate:)")
    slot = code.get(slot_path, "")
    builds = list(re.finditer(r"\bBannerView\s*\(", slot))
    if not builds:
        out.append(f"{slot_path}: no BannerView construction found")
    for m in builds:
        func_start = slot.rfind("func ", 0, m.start())
        before = slot[func_start:m.start()] if func_start >= 0 else ""
        if not GATED_BANNER.search(before):
            line = slot.count("\n", 0, m.start()) + 1
            out.append(f"{slot_path}:{line}: BannerView( must follow `guard ... AdsSDK.startIfNeeded(gate: ...) else {{ return }}` in the same function")
    if "purchases.adsGate.mayShowBanner(" not in slot:
        out.append(f"{slot_path}: the slot must be gated on purchases.adsGate.mayShowBanner(...)")
    if not re.search(r"if\s+allowed\b[^{]*\{\s*(//[^\n]*\s*)*BannerContainer\(", slot):
        out.append(f"{slot_path}: BannerContainer( must sit inside `if allowed, ...`")
    store = code.get(store_path, "")
    if "AdsGate(cachedOwned:" not in store:
        out.append(f"{store_path}: adsGate must start from AdsGate(cachedOwned:) at launch")
    refresh = _func_body(store, r"func refreshEntitlements\(\)[^{]*\{") or ""
    loop = refresh.find("currentEntitlements")
    rec = refresh.find("adsGate.recordEntitlementCheck(")
    if loop < 0 or rec < loop:
        out.append(f"{store_path}: refreshEntitlements() must call adsGate.recordEntitlementCheck(owned:) after reading currentEntitlements")
    if store.count("adsGate.recordEntitlementCheck(") != 1:
        out.append(f"{store_path}: only refreshEntitlements() may record the entitlement check")
    gate = code.get(gate_path, "")
    allows = _func_body(gate, r"func allowsAds\(adsRemoved: Bool\)[^{]*\{") or ""
    for needle in ["!adsRemoved", "!cachedOwnedAtLaunch", "!ownedSeenThisLaunch", "check == .finished(owned: false)"]:
        if needle not in allows:
            out.append(f"{gate_path}: allowsAds must require {needle}")
    return out


def self_test() -> int:
    failures = []
    sample_bad = """import SwiftUI
import StoreKit
func f() async throws {
    try await AppStore.sync()
    let e: AppStore.Environment = .production
    AppStore.requestReview(in: scene)
    await AppStore.showManageSubscriptions(in: scene)
    for await _ in Transaction.updates {}
    for await _ in Transaction.currentEntitlements {}
    _ = await Transaction.latest(for: "x")
}
"""
    sample_good = """import SwiftUI
import StoreKit
// AppStore.sync() in a comment is fine
func f() async throws {
    try await StoreKit.AppStore.sync()
    let e: StoreKit.AppStore.Environment = .production
    for await _ in StoreKit.Transaction.updates {}
    let store = AppStore()          // our SwiftData class
    withTransaction(Transaction(animation: nil)) {}
}
"""
    sample_no_swiftui = """import Foundation
import StoreKit
func f() async { for await _ in Transaction.updates {} }
"""
    bad = storekit_name_errors("Bad.swift", sample_bad)
    if len(bad) != 7:
        failures.append(f"expected 7 findings in the bad sample, got {len(bad)}: {bad}")
    good = storekit_name_errors("Good.swift", sample_good)
    if good:
        failures.append(f"good sample flagged: {good}")
    if storekit_name_errors("NoSwiftUI.swift", sample_no_swiftui):
        failures.append("bare Transaction without SwiftUI must be allowed")

    good_sdk = """
        let configuration = MobileAds.shared.requestConfiguration
        configuration.tagForUnderAgeOfConsent = false
        configuration.setPublisherFirstPartyIDEnabled(false)
        MobileAds.shared.start(completionHandler: nil)
    """
    if check_publisher_first_party_id(good_sdk):
        failures.append(f"good SDK sample flagged: {check_publisher_first_party_id(good_sdk)}")
    missing = check_publisher_first_party_id("MobileAds.shared.start(completionHandler: nil)")
    if not any("setPublisherFirstPartyIDEnabled(false)" in e for e in missing):
        failures.append(f"missing first-party opt-out not flagged: {missing}")
    after = check_publisher_first_party_id("""
        MobileAds.shared.start(completionHandler: nil)
        MobileAds.shared.requestConfiguration.setPublisherFirstPartyIDEnabled(false)
    """)
    if not any("before MobileAds.shared.start" in e for e in after):
        failures.append(f"call after start() not flagged: {after}")
    commented = check_publisher_first_party_id("""
        // configuration.setPublisherFirstPartyIDEnabled(false)
        MobileAds.shared.start(completionHandler: nil)
    """)
    if not any("setPublisherFirstPartyIDEnabled(false)" in e for e in commented):
        failures.append(f"commented-out opt-out must not count: {commented}")
    enabled_true = check_publisher_first_party_id("""
        configuration.setPublisherFirstPartyIDEnabled(true)
        MobileAds.shared.start(completionHandler: nil)
    """)
    if not any("setPublisherFirstPartyIDEnabled(false)" in e for e in enabled_true):
        failures.append(f"setPublisherFirstPartyIDEnabled(true) must not satisfy the check: {enabled_true}")

    good_hide = {
        "GhostLane/Logic/UITestDemoData.swift": (
            "#if DEBUG\n"
            "static let hideAdsArgument = \"-uitest-appstore-hide-ads\"\n"
            "static func hideAppStoreAds(_ arguments: [String]) -> Bool {\n"
            "    isDemo(arguments) && arguments.contains(hideAdsArgument)\n"
            "}\n"
            "#endif\n"
        ),
        "GhostLane/Views/AdBannerSlot.swift": (
            "private var allowed: Bool {\n"
            "    #if DEBUG\n"
            "    if UITestLaunch.hideAppStoreAds { return false }\n"
            "    #endif\n"
            "    return true\n"
            "}\n"
        ),
    }
    hidden = check_appstore_hide_ads(good_hide)
    if hidden:
        failures.append(f"good hide-ads sample flagged: {hidden}")
    leak = check_appstore_hide_ads({
        **good_hide,
        "GhostLane/Views/AdBannerSlot.swift": "if UITestLaunch.hideAppStoreAds { return false }\n",
    })
    if not any("must not compile into Release" in e for e in leak):
        failures.append(f"unguarded hideAppStoreAds not flagged: {leak}")
    missing = check_appstore_hide_ads({
        "GhostLane/Logic/UITestDemoData.swift": "enum UITestLaunch {}",
        "GhostLane/Views/AdBannerSlot.swift": "struct AdBannerSlot {}",
    })
    if not any("define -uitest-appstore-hide-ads" in e for e in missing):
        failures.append(f"missing hide-ads flag not flagged: {missing}")

    # --- GADDelayInitialization
    if check_delay_key({DELAY_KEY: True}, "      properties:\n        GADDelayInitialization: true\n"):
        failures.append("delay key present in both must pass")
    if not check_delay_key({}, "        GADDelayInitialization: true\n"):
        failures.append("missing Info.plist delay key not flagged")
    if not check_delay_key({DELAY_KEY: "YES"}, "        GADDelayInitialization: true\n"):
        failures.append("string delay key must not count as true")
    if not check_delay_key({DELAY_KEY: True}, "        # GADDelayInitialization: true\n"):
        failures.append("commented-out project.yml delay key must not count")
    if not check_delay_key({DELAY_KEY: True}, "        GADDelayInitialization: false\n"):
        failures.append("project.yml delay key false not flagged")

    # --- entitlement gate
    gate_sdk = """
enum AdsSDK {
    static func startIfNeeded(gate: AdsGate, adsRemoved: Bool, sessionActive: Bool) -> Bool {
        guard gate.mayStartSDK(adsRemoved: adsRemoved, sessionActive: sessionActive) else { return false }
        configuration.setPublisherFirstPartyIDEnabled(false)
        MobileAds.shared.start(completionHandler: nil)
        return true
    }
}
"""
    gate_slot = """
    var allowed: Bool { rootTabIsActive && purchases.adsGate.mayShowBanner(on: screen, sessionActive: s, adsRemoved: r) }
    var body: some View {
        if allowed, let unitID = adUnits.bannerID {
            // comment
            BannerContainer(unitID: unitID)
        }
    }
    private func attach(to host: UIView) {
        guard coordinator.banner == nil,
              AdsSDK.startIfNeeded(gate: gate, adsRemoved: adsRemoved, sessionActive: sessionActive) else { return }
        let banner = BannerView(adSize: size)
    }
    func bannerViewDidReceiveAd(_ bannerView: BannerView) {}
"""
    gate_store = """
    init() { adsGate = AdsGate(cachedOwned: cached) }
    func refreshEntitlements() async {
        for await result in StoreKit.Transaction.currentEntitlements { records.append(result) }
        adsGate.recordEntitlementCheck(owned: owned)
    }
"""
    gate_logic = """
    func allowsAds(adsRemoved: Bool) -> Bool {
        guard !adsRemoved, !cachedOwnedAtLaunch, !ownedSeenThisLaunch else { return false }
        return check == .finished(owned: false)
    }
"""
    def gate_files(**over):
        files = {"GhostLane/Services/AdsSDK.swift": gate_sdk, "GhostLane/Views/AdBannerSlot.swift": gate_slot,
                 "GhostLane/Services/PurchaseStore.swift": gate_store, "GhostLane/Logic/AdsGate.swift": gate_logic}
        files.update(over)
        return files
    good_gate = check_entitlement_gate(gate_files())
    if good_gate:
        failures.append(f"good gate sample flagged: {good_gate}")
    gate_cases = [
        ("ungated start()", gate_files(**{"GhostLane/Services/AdsSDK.swift": gate_sdk.replace(
            "        guard gate.mayStartSDK(adsRemoved: adsRemoved, sessionActive: sessionActive) else { return false }\n", "")}),
         "must begin with"),
        ("bare startIfNeeded()", gate_files(**{"GhostLane/Views/AdBannerSlot.swift": gate_slot.replace(
            "AdsSDK.startIfNeeded(gate: gate, adsRemoved: adsRemoved, sessionActive: sessionActive)", "AdsSDK.startIfNeeded()")}),
         "must take the gate"),
        ("BannerView before the guard", gate_files(**{"GhostLane/Views/AdBannerSlot.swift": gate_slot.replace(
            "    private func attach(to host: UIView) {\n", "    private func attach(to host: UIView) {\n        let early = BannerView(adSize: size)\n")}),
         "must follow"),
        ("BannerView in another function", gate_files(**{"GhostLane/Views/AdBannerSlot.swift": gate_slot +
            "    func makeUIView(context: Context) -> BannerView { BannerView(adSize: size) }\n"}),
         "must follow"),
        ("BannerView in another file", gate_files(**{"GhostLane/Views/Other.swift": "let b = BannerView(adSize: s)"}),
         "only be built in AdBannerSlot"),
        ("start() in another file", gate_files(**{"GhostLane/Views/Other.swift": "MobileAds.shared.start(completionHandler: nil)"}),
         "only in AdsSDK"),
        ("slot not gated", gate_files(**{"GhostLane/Views/AdBannerSlot.swift": gate_slot.replace(
            "purchases.adsGate.mayShowBanner(", "AdPlacementPolicy.showsBanner(")}),
         "purchases.adsGate.mayShowBanner"),
        ("container outside if allowed", gate_files(**{"GhostLane/Views/AdBannerSlot.swift": gate_slot.replace(
            "if allowed, let unitID", "if let unitID")}),
         "inside `if allowed"),
        ("gate recorded before StoreKit answers", gate_files(**{"GhostLane/Services/PurchaseStore.swift": """
    init() { adsGate = AdsGate(cachedOwned: cached) }
    func refreshEntitlements() async {
        adsGate.recordEntitlementCheck(owned: false)
        for await result in StoreKit.Transaction.currentEntitlements { records.append(result) }
    }
"""}), "after reading currentEntitlements"),
        ("gate opened from the cache", gate_files(**{"GhostLane/Services/PurchaseStore.swift": gate_store.replace(
            "init() { adsGate = AdsGate(cachedOwned: cached) }",
            "init() { adsGate = AdsGate(cachedOwned: cached); adsGate.recordEntitlementCheck(owned: cached) }")}),
         "only refreshEntitlements"),
        ("cached false treated as permission", gate_files(**{"GhostLane/Logic/AdsGate.swift": gate_logic.replace(
            "        return check == .finished(owned: false)\n", "        return true\n")}),
         "check == .finished(owned: false)"),
        ("commented-out guard", gate_files(**{"GhostLane/Services/AdsSDK.swift": gate_sdk.replace(
            "        guard gate.mayStartSDK(", "        // guard gate.mayStartSDK(")}),
         "must begin with"),
    ]
    for name, files, expect in gate_cases:
        found = check_entitlement_gate(files)
        if not any(expect in e for e in found):
            failures.append(f"gate case {name!r} not flagged with {expect!r}: {found}")

    def _entry(t, linked, purposes):
        return {
            "NSPrivacyCollectedDataType": t,
            "NSPrivacyCollectedDataTypeLinked": linked,
            "NSPrivacyCollectedDataTypeTracking": False,
            "NSPrivacyCollectedDataTypePurposes": list(purposes),
        }

    good_manifest = {
        "NSPrivacyTracking": False,
        "NSPrivacyTrackingDomains": [],
        "NSPrivacyCollectedDataTypes": [
            _entry(t, linked, purposes) for t, (linked, purposes) in MANIFEST_TYPES.items()
        ],
    }
    if check_privacy_manifest(good_manifest):
        failures.append(f"good manifest flagged: {check_privacy_manifest(good_manifest)}")
    old_style = {
        "NSPrivacyTracking": False,
        "NSPrivacyTrackingDomains": [],
        "NSPrivacyCollectedDataTypes": [
            _entry("NSPrivacyCollectedDataTypeDeviceID", False, AD_PURPOSES),
            _entry("NSPrivacyCollectedDataTypeAdvertisingData", False, AD_PURPOSES),
            _entry("NSPrivacyCollectedDataTypeProductInteraction", False, AD_PURPOSES),
            _entry("NSPrivacyCollectedDataTypeCrashData", False, CRASH_PURPOSES),
            _entry("NSPrivacyCollectedDataTypePerformanceData", False, AD_PURPOSES),
            _entry("NSPrivacyCollectedDataTypeOtherDiagnosticData", False, AD_PURPOSES),
        ],
    }
    old_errs = check_privacy_manifest(old_style)
    if not any("CoarseLocation" in e or "Coarse Location" in e or "missing" in e for e in old_errs):
        failures.append(f"old unlinked manifest missing Coarse Location not flagged: {old_errs}")
    if not any("DeviceID" in e and "linked" in e for e in old_errs):
        failures.append(f"old unlinked Device ID not flagged: {old_errs}")
    tracked = dict(good_manifest)
    tracked["NSPrivacyTracking"] = True
    if not any("NSPrivacyTracking" in e for e in check_privacy_manifest(tracked)):
        failures.append("tracking true not flagged")
    precise = {
        "NSPrivacyTracking": False,
        "NSPrivacyTrackingDomains": [],
        "NSPrivacyCollectedDataTypes": good_manifest["NSPrivacyCollectedDataTypes"] + [
            _entry("NSPrivacyCollectedDataTypePreciseLocation", False, AD_PURPOSES)
        ],
    }
    if not any("PreciseLocation" in e or "Coarse Location" in e for e in check_privacy_manifest(precise)):
        failures.append("Precise Location not flagged")

    if failures:
        print("check-ads --self-test: FAILED")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("check-ads --self-test: OK — flags bare AppStore.sync/Environment/showManageSubscriptions/requestReview "
          "and bare Transaction streams in SwiftUI files; allows StoreKit.-qualified names, our AppStore() and comments; "
          "requires setPublisherFirstPartyIDEnabled(false) before MobileAds.shared.start(); requires -uitest-appstore-hide-ads to be DEBUG-only and demo-gated; requires "
          "GADDelayInitialization true in Info.plist and project.yml; SDK start and BannerView only behind the "
          "AdsGate launch gate opened by refreshEntitlements(); requires the privacy manifest to match "
          "the App Privacy answers (linked ad identifiers and Coarse Location, diagnostics not linked, no tracking).")
    return 0


def run(repo: Path, release: bool) -> list[str]:
    errors: list[str] = []
    rel = lambda p: str(p.relative_to(repo))
    swift = {rel(p): p.read_text(encoding="utf-8") for p in sorted((repo / "GhostLane").rglob("*.swift"))}

    # --- no tracking
    plist_path = repo / "GhostLane/Info.plist"
    info = plistlib.loads(plist_path.read_bytes())
    project_yml = (repo / "project.yml").read_text(encoding="utf-8")
    if "NSUserTrackingUsageDescription" in info or "NSUserTrackingUsageDescription" in project_yml:
        errors.append("NSUserTrackingUsageDescription must not exist (non-personalized ads only, no ATT)")
    for path, src in swift.items():
        errors.extend(storekit_name_errors(path, src))
    for path, src in swift.items():
        code = strip_comments(src)
        if re.search(r"^\s*import\s+AppTrackingTransparency\b", code, re.M) or "ATTrackingManager" in code:
            errors.append(f"{path}: App Tracking Transparency is not allowed")
        if "advertisingIdentifier" in code or "ASIdentifierManager" in code:
            errors.append(f"{path}: the IDFA must never be read")
        if re.search(r"^\s*import\s+GoogleMobileAds\b", code, re.M) and path not in ADS_IMPORT_ALLOWED:
            errors.append(f"{path}: import GoogleMobileAds only in {sorted(ADS_IMPORT_ALLOWED)}")
        uses_banner = re.search(r"\.adBanner\(|AdBannerSlot\(", code)
        if uses_banner and path not in BANNER_ALLOWED:
            errors.append(f"{path}: banners are only allowed on History, Routes, Plan and the summary")
    for path in NEVER_BANNER:
        if path in swift and re.search(r"\.adBanner\(|AdBannerSlot\(", strip_comments(swift[path])):
            errors.append(f"{path}: live/idle session screens must never show a banner")
    for path, screen in [("GhostLane/Views/HistoryView.swift", ".adBanner(.history)"),
                         ("GhostLane/Views/RoutesView.swift", ".adBanner(.routes)"),
                         ("GhostLane/Views/PlanView.swift", ".adBanner(.plan)"),
                         ("GhostLane/Views/DriveDetailView.swift", ".adBanner(AdPlacementPolicy.summaryScreen(for: mode)")]:
        if screen not in swift.get(path, ""):
            errors.append(f"{path}: expected {screen}")

    # --- non-personalized request configuration
    sdk = strip_comments(swift.get("GhostLane/Services/AdsSDK.swift", ""))
    config = swift.get("GhostLane/Config/AdConfig.swift", "")
    for needle, why in [("tagForUnderAgeOfConsent = false", "tagForUnderAgeOfConsent false"),
                        ("publisherPrivacyPersonalizationState = .disabled", "personalization disabled"),
                        ("coarseLocationCollectionEnabled = false", "SDK coarse location off"),
                        ("AdConfig.nonPersonalizedExtras", "npa extra on every request")]:
        if needle not in sdk:
            errors.append(f"AdsSDK.swift: missing {why} ({needle})")
    if not re.search(r'nonPersonalizedExtras[^=]*=\s*\["npa":\s*"1"\]', config):
        errors.append('AdConfig.swift: nonPersonalizedExtras must be ["npa": "1"]')
    errors.extend(check_publisher_first_party_id(sdk))
    errors.extend(check_appstore_hide_ads(swift))
    errors.extend(check_delay_key(info, project_yml))
    errors.extend(check_entitlement_gate(swift))

    # --- IDs: one app ID in three files; the banner unit is chosen at runtime by AdUnitSelector
    app_id = re.search(r'static let applicationID = "([^"]+)"', config)
    selector = swift.get("GhostLane/Logic/AdUnitSelector.swift", "")
    store = strip_comments(swift.get("GhostLane/Services/AdUnitStore.swift", ""))
    slot = strip_comments(swift.get("GhostLane/Views/AdBannerSlot.swift", ""))
    test_unit = re.search(r'static let testBannerID = "([^"]+)"', selector)
    real_unit = re.search(r'static let productionBannerID = "([^"]+)"', selector)
    if not app_id:
        errors.append("AdConfig.swift: applicationID not found")
    elif not test_unit or not real_unit:
        errors.append("AdUnitSelector.swift: testBannerID / productionBannerID not found")
    else:
        if info.get("GADApplicationIdentifier") != app_id.group(1):
            errors.append("Info.plist GADApplicationIdentifier != AdConfig.applicationID")
        m = re.search(r"^\s*GADApplicationIdentifier:\s*(\S+)\s*$", project_yml, re.M)
        if not m or m.group(1) != app_id.group(1):
            errors.append("project.yml GADApplicationIdentifier != AdConfig.applicationID")
        if not re.fullmatch(r"ca-app-pub-\d{16}~\d{10}", app_id.group(1)):
            errors.append(f"AdConfig.applicationID looks malformed: {app_id.group(1)}")
        for unit in (test_unit.group(1), real_unit.group(1)):
            if not re.fullmatch(r"ca-app-pub-\d{16}/\d{10}", unit):
                errors.append(f"banner unit looks malformed: {unit}")
        if test_unit.group(1) != GOOGLE_TEST_BANNER:
            errors.append(f"AdUnitSelector.testBannerID must be Google's anchored adaptive test banner {GOOGLE_TEST_BANNER}")
        for fixed in GOOGLE_FIXED_SIZE_TEST_BANNERS:
            if fixed in selector:
                errors.append(f"AdUnitSelector.swift still references the fixed-size test unit {fixed}; use {GOOGLE_TEST_BANNER}")
        if real_unit.group(1).startswith(GOOGLE_TEST_PUBLISHER):
            errors.append("AdUnitSelector.productionBannerID must not be a Google test ID")
        if real_unit.group(1).split("/")[0] != app_id.group(1).split("~")[0]:
            errors.append("AdUnitSelector.productionBannerID and AdConfig.applicationID belong to different AdMob publishers")
        # The real unit is reachable only through the production path of the pure selector.
        body = re.search(r"static func bannerID\(for environment: AdEnvironment, isDebug: Bool\) -> String \{(.*?)\n    \}",
                         selector, re.S)
        expected = ["guard !isDebug, environment == .production else { return testBannerID }", "return productionBannerID"]
        lines = [l.strip() for l in (body.group(1) if body else "").strip().splitlines() if l.strip()]
        if lines != expected:
            errors.append("AdUnitSelector.bannerID must be exactly: guard !isDebug, environment == .production else "
                          "{ return testBannerID }; return productionBannerID")
        for path, src in swift.items():
            code = strip_comments(src)
            if real_unit.group(1) in code and path != "GhostLane/Logic/AdUnitSelector.swift":
                errors.append(f"{path}: the real banner unit may only appear in AdUnitSelector.swift")
            if "productionBannerID" in code and path != "GhostLane/Logic/AdUnitSelector.swift":
                errors.append(f"{path}: productionBannerID may only be used inside AdUnitSelector (via bannerID(for:isDebug:))")
            if re.search(r"AppTransaction\.refresh", code):
                errors.append(f"{path}: never call AppTransaction.refresh() (it can prompt for sign-in)")
        if "AppTransaction.shared" not in store:
            errors.append("AdUnitStore.swift: must read AppTransaction.shared")
        if "case .unverified:\n                return .error" not in store.replace("\r", "") or "return .error" not in store.split("catch")[-1]:
            errors.append("AdUnitStore.swift: unverified results and thrown errors must map to .error")
        if "AdUnitSelector.launchBannerID(cached:" not in store or "AdUnitSelector.storeEnvironment(" not in store:
            errors.append("AdUnitStore.swift: must start from the cache and re-store each launch")
        if "let unitID = adUnits.bannerID" not in slot or "banner.adUnitID = unitID" not in slot:
            errors.append("AdBannerSlot.swift: the banner must wait for AdUnitStore.bannerID and use it")
        if re.search(r"#if DEBUG", config):
            errors.append("AdConfig.swift: banner selection moved to AdUnitSelector; no #if DEBUG banner here")
        if release:
            if app_id.group(1) != REAL_APP_ID:
                errors.append(f"release: AdMob app ID must be the real {REAL_APP_ID}")
            if real_unit.group(1) != REAL_BANNER:
                errors.append(f"release: the production banner must be the real {REAL_BANNER}")
            if "TODO(release)" in config + selector + project_yml + plist_path.read_text(encoding="utf-8"):
                errors.append("release: TODO(release) markers remain")
    plist_skan = [d.get("SKAdNetworkIdentifier") for d in info.get("SKAdNetworkItems", [])]
    yml_skan = re.findall(r"SKAdNetworkIdentifier:\s*(\S+)", project_yml)
    if GOOGLE_SKAN not in plist_skan:
        errors.append(f"Info.plist SKAdNetworkItems must include {GOOGLE_SKAN}")
    if len(plist_skan) != len(set(plist_skan)):
        errors.append("Info.plist SKAdNetworkItems has duplicates")
    if plist_skan != yml_skan:
        errors.append("SKAdNetworkItems differ between Info.plist and project.yml")

    # --- StoreKit
    ent = swift.get("GhostLane/Logic/RemoveAdsEntitlement.swift", "")
    if f'static let productID = "{PRODUCT_ID}"' not in ent:
        errors.append(f"RemoveAdsEntitlement.productID must be {PRODUCT_ID}")
    sk_path = repo / "StoreKit/RemoveAds.storekit"
    try:
        sk = json.loads(sk_path.read_text(encoding="utf-8"))
        products = {p.get("productID"): p for p in sk.get("products", [])}
        p = products.get(PRODUCT_ID)
        if not p:
            errors.append(f"StoreKit/RemoveAds.storekit: no product {PRODUCT_ID}")
        elif p.get("type") != "NonConsumable" or p.get("displayPrice") != "0.99":
            errors.append("StoreKit/RemoveAds.storekit: Remove Ads must be a NonConsumable at 0.99")
    except (OSError, ValueError) as e:
        errors.append(f"StoreKit/RemoveAds.storekit: unreadable ({e})")
    scheme = repo / "GhostLane.xcodeproj/xcshareddata/xcschemes/GhostLane.xcscheme"
    if 'identifier = "../../StoreKit/RemoveAds.storekit"' not in (scheme.read_text(encoding="utf-8") if scheme.is_file() else ""):
        errors.append("shared scheme does not reference StoreKit/RemoveAds.storekit")
    if "storeKitConfiguration: StoreKit/RemoveAds.storekit" not in project_yml:
        errors.append("project.yml scheme run: storeKitConfiguration missing")
    if "swift-package-manager-google-mobile-ads" not in project_yml:
        errors.append("project.yml: Google Mobile Ads package missing")
    pbx = (repo / "GhostLane.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    if "XCRemoteSwiftPackageReference" not in pbx or "productName = GoogleMobileAds;" not in pbx:
        errors.append("project.pbxproj lacks the GoogleMobileAds package (run tools/generate_xcodeproj.py)")

    # --- privacy (listing section 9)
    try:
        manifest = plistlib.loads((repo / "GhostLane/PrivacyInfo.xcprivacy").read_bytes())
    except Exception as e:
        errors.append(f"PrivacyInfo.xcprivacy: not a valid plist ({e})")
    else:
        errors.extend(check_privacy_manifest(manifest))
    if PRIVACY_URL not in config:
        errors.append(f"AdConfig.privacyPolicyURL must be {PRIVACY_URL}")
    if "AdConfig.privacyPolicyURL" not in swift.get("GhostLane/Views/RemoveAdsSection.swift", ""):
        errors.append("RemoveAdsSection.swift: in-app Privacy Policy link missing")
    if "Restore Purchases" not in swift.get("GhostLane/Views/RemoveAdsSection.swift", ""):
        errors.append("RemoveAdsSection.swift: Restore Purchases row missing (App Review requires it)")
    policy = repo / "docs/privacy-policy.md"
    text = policy.read_text(encoding="utf-8") if policy.is_file() else ""
    if "[CONTACT EMAIL]" in text or CONTACT_EMAIL not in text:
        errors.append(f"docs/privacy-policy.md: contact must be {CONTACT_EMAIL}")
    for needle in ["While", "non-personalized", "policies.google.com", "Apple", "account"]:
        if needle.lower() not in text.lower():
            errors.append(f"docs/privacy-policy.md: missing {needle!r}")
    return errors



# App Privacy answers (listing section 9 / Compliance, Nov 24). All types are not used for tracking.
AD_PURPOSES = [
    "NSPrivacyCollectedDataTypePurposeThirdPartyAdvertising",
    "NSPrivacyCollectedDataTypePurposeDeveloperAdvertising",
    "NSPrivacyCollectedDataTypePurposeAnalytics",
]
CRASH_PURPOSES = ["NSPrivacyCollectedDataTypePurposeAnalytics"]
# type -> (linked, purposes)
MANIFEST_TYPES = {
    "NSPrivacyCollectedDataTypeDeviceID": (True, AD_PURPOSES),
    "NSPrivacyCollectedDataTypeAdvertisingData": (True, AD_PURPOSES),
    "NSPrivacyCollectedDataTypeProductInteraction": (True, AD_PURPOSES),
    "NSPrivacyCollectedDataTypeCoarseLocation": (True, AD_PURPOSES),
    "NSPrivacyCollectedDataTypePerformanceData": (False, AD_PURPOSES),
    "NSPrivacyCollectedDataTypeCrashData": (False, CRASH_PURPOSES),
    "NSPrivacyCollectedDataTypeOtherDiagnosticData": (False, AD_PURPOSES),
}


def check_privacy_manifest(manifest) -> list[str]:
    """Validate PrivacyInfo.xcprivacy against the App Privacy answers in listing section 9."""
    errors: list[str] = []
    if manifest.get("NSPrivacyTracking") is not False:
        errors.append("PrivacyInfo.xcprivacy: NSPrivacyTracking must be false")
    domains = manifest.get("NSPrivacyTrackingDomains")
    if domains:
        errors.append("PrivacyInfo.xcprivacy: tracking domains must be empty")
    entries = manifest.get("NSPrivacyCollectedDataTypes")
    if not isinstance(entries, list):
        errors.append("PrivacyInfo.xcprivacy: NSPrivacyCollectedDataTypes missing")
        return errors
    found: dict[str, dict] = {}
    for entry in entries:
        t = entry.get("NSPrivacyCollectedDataType", "")
        if t in found:
            errors.append(f"PrivacyInfo.xcprivacy: duplicate {t}")
        found[t] = entry
        if "Location" in t and t != "NSPrivacyCollectedDataTypeCoarseLocation":
            errors.append(f"PrivacyInfo.xcprivacy: only Coarse Location may be declared ({t})")
        if entry.get("NSPrivacyCollectedDataTypeTracking") is not False:
            errors.append(f"PrivacyInfo.xcprivacy: {t} must not be used for tracking")
    missing = [t for t in MANIFEST_TYPES if t not in found]
    extra = [t for t in found if t not in MANIFEST_TYPES]
    if missing:
        errors.append("PrivacyInfo.xcprivacy: missing " + ", ".join(missing))
    if extra:
        errors.append("PrivacyInfo.xcprivacy: unexpected " + ", ".join(extra))
    for t, (linked, purposes) in MANIFEST_TYPES.items():
        entry = found.get(t)
        if not entry:
            continue
        if entry.get("NSPrivacyCollectedDataTypeLinked") is not linked:
            want = "linked" if linked else "not linked"
            errors.append(f"PrivacyInfo.xcprivacy: {t} must be {want}")
        got = list(entry.get("NSPrivacyCollectedDataTypePurposes") or [])
        if set(got) != set(purposes):
            errors.append(f"PrivacyInfo.xcprivacy: {t} purposes must be {purposes}, got {got}")
    return errors


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    release = "--release" in sys.argv[1:]
    errors = run(repo_root(), release)
    if errors:
        print("check-ads: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print("check-ads: OK — no ATT/IDFA/NSUserTrackingUsageDescription; GoogleMobileAds only in AdsSDK/AdBannerSlot; "
          "banners only on History, Routes, Plan and the summary; npa=1, personalization off, TFUA false, "
          "SDK coarse location off, publisher first-party ID off before start(); App Store hide-ads flag is DEBUG-only; GADDelayInitialization on; "
          "SDK start and BannerView only after the Remove Ads launch gate (AdsGate); AdMob IDs and SKAdNetworkItems agree; Remove Ads $0.99 non-consumable in "
          "StoreKit/RemoveAds.storekit and the scheme; privacy manifest matches the App Privacy answers "
          "(no tracking; Coarse Location and linked ad identifiers; diagnostics not linked)"
          + "; StoreKit names qualified; one AdMob app ID in AdConfig/Info.plist/project.yml; real banner only via the production path, test banner for DEBUG/TestFlight/Xcode/errors"
          + ("; release IDs verified." if release else "."))
    return 0


if __name__ == "__main__":
    sys.exit(main())
