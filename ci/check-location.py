#!/usr/bin/env python3
"""Location guard rails: background location only for a user-started session, When In Use only, never Always.

Ghost Lap keeps timing a drive, walk, run or track session the user started when they switch apps or lock the phone
(UIBackgroundModes `location` + `allowsBackgroundLocationUpdates` during the session only). This check fails if:

  * UIBackgroundModes in GhostLane/Info.plist or project.yml is anything other than exactly ["location"];
  * Info.plist / project.yml has an Always usage string (NSLocationAlwaysAndWhenInUseUsageDescription,
    NSLocationAlwaysUsageDescription);
  * NSLocationWhenInUseUsageDescription is missing, differs between the two files, or does not say the drive keeps
    being timed if you switch apps (wording may say session);
  * app Swift code asks for Always (`requestAlwaysAuthorization`) or starts background-capable tracking that is not
    tied to a session (`startMonitoringSignificantLocationChanges`, `startMonitoringVisits`, `CLBackgroundActivitySession`,
    `CLLocationUpdate.liveUpdates`);
  * `allowsBackgroundLocationUpdates` / `showsBackgroundLocationIndicator` is assigned anywhere except
    GhostLane/Services/DriveCoordinator.swift, or is assigned there other than from the session policy
    (`LocationAccessPolicy.backgroundUpdates(sessionActive:)`), i.e. never a literal `true`.

Comments and string literals in Swift are ignored.

    python3 ci/check-location.py              # check the repo
    python3 ci/check-location.py --self-test  # check the checker on built-in samples

Invoked by the simulator-build workflow in codemagic.yaml.
"""

from __future__ import annotations

import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLIST = ROOT / "GhostLane" / "Info.plist"
PROJECT = ROOT / "project.yml"
SWIFT_DIR = ROOT / "GhostLane"
COORDINATOR = "GhostLane/Services/DriveCoordinator.swift"

ALWAYS_KEYS = ("NSLocationAlwaysAndWhenInUseUsageDescription", "NSLocationAlwaysUsageDescription")
SWITCH_APPS = re.compile(r"switch(es|ing)? apps", re.I)

BANNED_SWIFT = [
    (re.compile(r"\brequestAlwaysAuthorization\b"), "requestAlwaysAuthorization (Always is never requested)"),
    (re.compile(r"\bstartMonitoringSignificantLocationChanges\b"), "significant-change monitoring"),
    (re.compile(r"\bstartMonitoringVisits\b"), "visit monitoring"),
    (re.compile(r"\bCLBackgroundActivitySession\b"), "CLBackgroundActivitySession"),
    (re.compile(r"\bliveUpdates\s*\("), "CLLocationUpdate.liveUpdates"),
]
BACKGROUND_PROPS = re.compile(r"\b(allowsBackgroundLocationUpdates|showsBackgroundLocationIndicator)\s*=(?!=)\s*([^\n;]*)")


def strip_swift(src: str) -> str:
    """Blank out comments and string literals (keeps line structure)."""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", src[i:j]))
            i = j
        elif src.startswith('"""', i):
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            out.append(re.sub(r"[^\n]", " ", src[i:j]))
            i = j
        elif c == '"':
            j = i + 1
            while j < n and src[j] != '"' and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            out.append(" " * (min(j + 1, n) - i))
            i = j + 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def yaml_background_modes(text: str) -> list[str] | None:
    """The `UIBackgroundModes:` list in project.yml (block or inline form), or None when absent."""
    lines = text.splitlines()
    for idx, line in enumerate(lines):
        m = re.match(r"^(\s*)UIBackgroundModes\s*:\s*(.*)$", line)
        if not m:
            continue
        indent, rest = len(m.group(1)), m.group(2).split("#")[0].strip()
        if rest.startswith("["):
            return [v.strip().strip("'\"") for v in rest.strip("[]").split(",") if v.strip()]
        values = []
        for nxt in lines[idx + 1:]:
            if not nxt.strip() or nxt.strip().startswith("#"):
                continue
            item = re.match(r"^(\s*)-\s*(.+)$", nxt)
            if item and len(item.group(1)) >= indent:
                values.append(item.group(2).split("#")[0].strip().strip("'\""))
                continue
            break
        return values
    return None


def yaml_value(text: str, key: str) -> str | None:
    m = re.search(rf"^\s*{key}\s*:\s*(.+)$", text, re.M)
    return m.group(1).strip().strip("'\"") if m else None


def check_config(plist: dict, project_text: str) -> list[str]:
    errors = []
    modes = plist.get("UIBackgroundModes")
    if modes != ["location"]:
        errors.append(f"Info.plist UIBackgroundModes must be exactly ['location'], found {modes!r}")
    ymodes = yaml_background_modes(project_text)
    if ymodes != ["location"]:
        errors.append(f"project.yml UIBackgroundModes must be exactly ['location'], found {ymodes!r}")
    for key in ALWAYS_KEYS:
        if key in plist:
            errors.append(f"Info.plist has {key}: Ghost Lap never asks for Always")
        if re.search(rf"^\s*{key}\s*:", project_text, re.M):
            errors.append(f"project.yml has {key}: Ghost Lap never asks for Always")
    usage = plist.get("NSLocationWhenInUseUsageDescription")
    yusage = yaml_value(project_text, "NSLocationWhenInUseUsageDescription")
    if not usage:
        errors.append("Info.plist has no NSLocationWhenInUseUsageDescription")
    elif not SWITCH_APPS.search(usage):
        errors.append("NSLocationWhenInUseUsageDescription must say the session keeps being timed if you switch apps")
    if usage and yusage != usage:
        errors.append("NSLocationWhenInUseUsageDescription differs between Info.plist and project.yml")
    return errors


def check_swift(files: dict[str, str]) -> list[str]:
    errors = []
    for rel, src in sorted(files.items()):
        code = strip_swift(src)
        for pattern, what in BANNED_SWIFT:
            for m in pattern.finditer(code):
                line = code.count("\n", 0, m.start()) + 1
                errors.append(f"{rel}:{line}: {what}")
        for m in BACKGROUND_PROPS.finditer(code):
            line = code.count("\n", 0, m.start()) + 1
            if rel != COORDINATOR:
                errors.append(f"{rel}:{line}: {m.group(1)} may only be set in {COORDINATOR}")
            elif "true" in m.group(2) or not re.match(r"\s*\w+\s*\}?\s*$", m.group(2)):
                errors.append(f"{rel}:{line}: {m.group(1)} must be set from the session policy, not {m.group(2).strip()!r}")
    coordinator = files.get(COORDINATOR)
    if coordinator is not None and "LocationAccessPolicy.backgroundUpdates(sessionActive:" not in strip_swift(coordinator):
        errors.append(f"{COORDINATOR}: background updates must come from LocationAccessPolicy.backgroundUpdates(sessionActive:)")
    return errors


def repo_swift() -> dict[str, str]:
    files = {}
    for path in SWIFT_DIR.rglob("*.swift"):
        if any(part in {".build", "DerivedData", "build"} for part in path.parts):
            continue
        files[path.relative_to(ROOT).as_posix()] = path.read_text(encoding="utf-8")
    return files


def run_repo() -> int:
    with PLIST.open("rb") as fh:
        plist = plistlib.load(fh)
    errors = check_config(plist, PROJECT.read_text(encoding="utf-8")) + check_swift(repo_swift())
    if errors:
        print("check-location: FAIL")
        for e in errors:
            print("  " + e)
        return 1
    print("check-location: OK (UIBackgroundModes = [location], When In Use only, background updates only per session)")
    return 0


GOOD_USAGE = "Ghost Lap uses your location while the app is open. During a drive you started it keeps the drive timed if you switch apps."
GOOD_YAML = f"""info:
  properties:
    NSLocationWhenInUseUsageDescription: {GOOD_USAGE}
    UIBackgroundModes:
      - location
    SKAdNetworkItems:
      - SKAdNetworkIdentifier: x
"""
GOOD_COORD = """
    func applyLocationSettings() {
        let background = LocationAccessPolicy.backgroundUpdates(sessionActive: active != nil)
        // manager.allowsBackgroundLocationUpdates = true   (a comment is fine)
        if manager.allowsBackgroundLocationUpdates != background { manager.allowsBackgroundLocationUpdates = background }
        if manager.showsBackgroundLocationIndicator != background { manager.showsBackgroundLocationIndicator = background }
    }
"""


def self_test() -> int:
    good_plist = {"UIBackgroundModes": ["location"], "NSLocationWhenInUseUsageDescription": GOOD_USAGE}
    cases = [
        ("good config", check_config(good_plist, GOOD_YAML), 0),
        ("extra mode", check_config({**good_plist, "UIBackgroundModes": ["location", "audio"]}, GOOD_YAML), 1),
        ("no mode", check_config({k: v for k, v in good_plist.items() if k != "UIBackgroundModes"}, GOOD_YAML), 1),
        ("always key plist", check_config({**good_plist, "NSLocationAlwaysAndWhenInUseUsageDescription": "x"}, GOOD_YAML), 1),
        ("always key yaml", check_config(good_plist, GOOD_YAML + "    NSLocationAlwaysUsageDescription: x\n"), 1),
        ("yaml extra mode", check_config(good_plist, GOOD_YAML.replace("      - location\n", "      - location\n      - fetch\n")), 1),
        ("yaml inline", check_config(good_plist, GOOD_YAML.replace("UIBackgroundModes:\n      - location", "UIBackgroundModes: [location]")), 0),
        ("usage no switch", check_config({**good_plist, "NSLocationWhenInUseUsageDescription": "Uses location."},
                                         GOOD_YAML.replace(GOOD_USAGE, "Uses location.")), 1),
        ("usage mismatch", check_config(good_plist, GOOD_YAML.replace("Ghost Lap uses", "It uses")), 1),
        ("good swift", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/Views/A.swift": 'let s = "requestAlwaysAuthorization"'}), 0),
        ("always request", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "manager.requestAlwaysAuthorization()"}), 1),
        ("significant change", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "m.startMonitoringSignificantLocationChanges()"}), 1),
        ("visits", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "m.startMonitoringVisits()"}), 1),
        ("live updates", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "for try await u in CLLocationUpdate.liveUpdates() {}"}), 1),
        ("prop elsewhere", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "m.allowsBackgroundLocationUpdates = background"}), 1),
        ("literal true", check_swift({COORDINATOR: GOOD_COORD + "\n m.allowsBackgroundLocationUpdates = true\n"}), 1),
        ("comparison ok", check_swift({COORDINATOR: GOOD_COORD, "GhostLane/A.swift": "if m.allowsBackgroundLocationUpdates == true {}"}), 0),
        ("no policy", check_swift({COORDINATOR: "m.allowsBackgroundLocationUpdates = flag"}), 1),
    ]
    failed = 0
    for name, errors, want in cases:
        ok = (len(errors) == 0) == (want == 0)
        if not ok:
            failed += 1
            print(f"self-test FAIL: {name}: {errors}")
    if failed:
        return 1
    print(f"check-location self-test: OK ({len(cases)} cases)")
    return 0


if __name__ == "__main__":
    sys.exit(self_test() if "--self-test" in sys.argv[1:] else run_repo())
