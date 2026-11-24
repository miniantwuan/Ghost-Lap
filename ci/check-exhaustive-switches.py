#!/usr/bin/env python3
"""Fail if a switch over a DEBUG launch-scene enum is missing a case and has no default.

The ios-ui-screenshots build on b7e3eeb failed at UITestHarness.swift:278 because
`switch appStoreScene` was not updated when AppStoreScene gained plan, summary,
markers and history. This check is macOS-free: it parses the scene enums and
every switch over them in GhostLane/, GhostLaneTests/ and GhostLaneUITests/.

    python3 ci/check-exhaustive-switches.py
    python3 ci/check-exhaustive-switches.py --self-test

Linux `swiftc -typecheck` cannot cover UITestHarness or BannerContainer (they
import SwiftData, UIKit and GoogleMobileAds), so this scanner is the guard.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SCAN_DIRS = ("GhostLane", "GhostLaneTests", "GhostLaneUITests")
SKIP_DIR_NAMES = {".build", "DerivedData", ".git", "__pycache__", "build"}

# Enums whose cases must be listed (or defaulted) on every switch over them.
WATCH_ENUM = re.compile(r"^AppStoreScene$|.+Scene$")

ENUM_START = re.compile(r"\benum\s+([A-Za-z_]\w*)\s*(?::[^{]*)?")
SWITCH_START = re.compile(r"\bswitch\b")
CASE_LINE = re.compile(r"\bcase\b|\bdefault\b|@unknown\s+default\b")
CASE_NAME = re.compile(r"(?:[A-Za-z_]\w*\.)?\.([A-Za-z_]\w*)")


def repo_root() -> Path:
    here = Path(__file__).resolve().parent.parent
    if (here / "GhostLane").is_dir() and (here / "ci").is_dir():
        return here
    sys.exit("check-exhaustive-switches: could not find the Ghost Lane repo root")


def blank_comments_and_strings(src: str) -> str:
    """Replace comments and string-literal contents with spaces, keeping newlines."""
    out: list[str] = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if c == "/" and nxt == "/":
            while i < n and src[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if c == "/" and nxt == "*":
            out.extend("  ")
            i += 2
            while i < n and not (src[i] == "*" and i + 1 < n and src[i + 1] == "/"):
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            if i < n:
                out.extend("  ")
                i += 2
            continue
        if c == "#":
            # Keep #if / #endif structure but blank #if DEBUG so we still see the body.
            out.append(c)
            i += 1
            continue
        if c in "\"'":
            quote = c
            out.append(c)
            i += 1
            raw = False
            if quote == '"' and i >= 2 and src[i - 2] == "#":
                raw = True
            while i < n:
                ch = src[i]
                if not raw and ch == "\\":
                    out.append(" ")
                    if i + 1 < n:
                        out.append(" " if src[i + 1] != "\n" else "\n")
                        i += 2
                        continue
                    i += 1
                    break
                if ch == quote:
                    out.append(ch)
                    i += 1
                    break
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def line_of(src: str, index: int) -> int:
    return src.count("\n", 0, index) + 1


def matching_brace(src: str, open_at: int) -> int:
    depth = 0
    i = open_at
    n = len(src)
    while i < n:
        if src[i] == "{":
            depth += 1
        elif src[i] == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def iter_braced(src: str, start_re: re.Pattern[str]):
    for m in start_re.finditer(src):
        i = m.end()
        n = len(src)
        while i < n and src[i] != "{":
            if src[i] == "\n" and "{" not in src[i:i + 80] and "\n" in src[i + 1:i + 80]:
                # Allow a newline before the brace; abort if none is nearby.
                pass
            i += 1
            if i - m.end() > 400:
                break
        if i >= n or src[i] != "{":
            continue
        end = matching_brace(src, i)
        if end < 0:
            continue
        yield m, i, end


def enum_cases(body: str) -> set[str]:
    cases: set[str] = set()
    for m in re.finditer(r"\bcase\s+([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)", body):
        for name in m.group(1).split(","):
            name = name.strip()
            if name and name != "nil":
                cases.add(name)
    return cases


def discover_scene_enums(src: str) -> dict[str, set[str]]:
    found: dict[str, set[str]] = {}
    for m, open_at, end in iter_braced(src, ENUM_START):
        name = m.group(1)
        if not WATCH_ENUM.match(name):
            continue
        cases = enum_cases(src[open_at + 1:end])
        if cases:
            found[name] = cases
    return found


def split_case_labels(payload: str) -> list[str]:
    """Split a case payload on top-level commas."""
    parts: list[str] = []
    buf: list[str] = []
    depth = 0
    for ch in payload:
        if ch in "({[":
            depth += 1
            buf.append(ch)
        elif ch in ")}]":
            depth = max(0, depth - 1)
            buf.append(ch)
        elif ch == "," and depth == 0:
            parts.append("".join(buf).strip())
            buf = []
        else:
            buf.append(ch)
    if buf:
        parts.append("".join(buf).strip())
    return [p for p in parts if p]


def parse_switch_cases(body: str) -> tuple[set[str], bool, bool]:
    """Return (case names, has_nil, has_default)."""
    names: set[str] = set()
    has_nil = False
    has_default = False
    i, n = 0, len(body)
    while i < n:
        if body.startswith("@unknown", i):
            j = body.find("default", i)
            if j != -1 and not re.search(r"\S", body[i + len("@unknown"):j]):
                has_default = True
                i = j + len("default")
                continue
        if body.startswith("default", i) and (i == 0 or not (body[i - 1].isalnum() or body[i - 1] == "_")):
            after = body[i + 7] if i + 7 < n else ""
            if after in ":\t\n {":
                has_default = True
                i += 7
                continue
        if body.startswith("case", i) and (i == 0 or not (body[i - 1].isalnum() or body[i - 1] == "_")):
            j = i + 4
            while j < n and body[j].isspace():
                j += 1
            k = j
            depth = 0
            while k < n:
                if body[k] in "({[":
                    depth += 1
                elif body[k] in ")}]":
                    depth = max(0, depth - 1)
                elif body[k] == ":" and depth == 0:
                    break
                k += 1
            payload = body[j:k]
            if " where " in payload:
                payload = payload.split(" where ", 1)[0]
            for label in split_case_labels(payload):
                if label == "nil" or label.endswith(" nil"):
                    has_nil = True
                    continue
                if label == "_":
                    has_default = True
                    continue
                m = CASE_NAME.search(label)
                if m:
                    names.add(m.group(1))
            i = k + 1 if k < n else n
            continue
        i += 1
    return names, has_nil, has_default


def expression_looks_optional(expr: str) -> bool:
    text = " ".join(expr.split())
    if text.rstrip().endswith("?"):
        return True
    # UITestLaunch.appStoreScene and the stored appStoreScene are Optional.
    if re.search(r"\bappStoreScene\b", text) and "appStoreScene(" not in text.replace(" ", ""):
        # appStoreScene(_ arguments) returns optional too; both are optional.
        return True
    if "AppStoreScene?" in text:
        return True
    return False


def distinctive_for(enum_name: str, cases: set[str]) -> set[str]:
    # Cases that are unlikely to appear on an unrelated switch.
    preferred = {"driveGhost", "trackLive", "walkLap"}
    return (cases & preferred) or cases


def classify_switch(expr: str, used: set[str], enums: dict[str, set[str]]) -> str | None:
    compact = " ".join(expr.split())
    for name, cases in enums.items():
        if name in compact or name[:1].lower() + name[1:] in compact:
            return name
    for name, cases in enums.items():
        hits = used & cases
        if not hits:
            continue
        distinctive = distinctive_for(name, cases)
        if hits & distinctive:
            return name
        if len(hits) >= 2:
            return name
    return None


def iter_switches(src: str):
    for m in SWITCH_START.finditer(src):
        # Don't treat `switch` inside a comment — src is already blanked.
        expr_start = m.end()
        i = expr_start
        n = len(src)
        while i < n and src[i] != "{":
            i += 1
            if i - expr_start > 400:
                break
        if i >= n or src[i] != "{":
            continue
        end = matching_brace(src, i)
        if end < 0:
            continue
        expr = src[expr_start:i]
        body = src[i + 1:end]
        yield m.start(), expr, body


def scan_source(rel: str, src: str, enums: dict[str, set[str]] | None = None) -> list[str]:
    cleaned = blank_comments_and_strings(src)
    local = discover_scene_enums(cleaned)
    merged = dict(enums or {})
    merged.update(local)
    if not merged:
        return []
    errs: list[str] = []
    for start, expr, body in iter_switches(cleaned):
        used, has_nil, has_default = parse_switch_cases(body)
        name = classify_switch(expr, used, merged)
        if name is None:
            continue
        required = set(merged[name])
        missing = sorted(required - used)
        needs_nil = expression_looks_optional(expr)
        missing_nil = needs_nil and not has_nil
        if has_default:
            continue
        if not missing and not missing_nil:
            continue
        loc = f"{rel}:{line_of(src, start)}"
        bits = []
        if missing:
            bits.append("missing " + ", ".join(f".{c}" for c in missing))
        if missing_nil:
            bits.append("missing nil")
        errs.append(f"{loc}: switch over {name} is not exhaustive ({'; '.join(bits)})")
    return errs


def scan_repo(repo: Path) -> list[str]:
    texts: list[tuple[str, str]] = []
    for folder in SCAN_DIRS:
        root = repo / folder
        if not root.is_dir():
            continue
        for path in sorted(root.rglob("*.swift")):
            if any(part in SKIP_DIR_NAMES for part in path.parts):
                continue
            texts.append((str(path.relative_to(repo)), path.read_text(encoding="utf-8")))
    enums: dict[str, set[str]] = {}
    for _, src in texts:
        enums.update(discover_scene_enums(blank_comments_and_strings(src)))
    errs: list[str] = []
    for rel, src in texts:
        errs.extend(scan_source(rel, src, enums))
    return errs, enums


def self_test() -> int:
    fails: list[str] = []

    def expect(label: str, src: str, needle: str | None) -> None:
        errs = scan_source("sample.swift", src)
        if needle is None and errs:
            fails.append(f"{label}: unexpected {errs}")
        elif needle is not None and not any(needle in e for e in errs):
            fails.append(f"{label}: expected {needle!r} in {errs}")

    enum = """
    enum AppStoreScene: String {
        case driveGhost, trackLive, walkLap
        case plan
        case summary
        case markers
        case history
    }
    """
    complete = enum + """
    func f(_ scene: AppStoreScene?) {
        switch scene {
        case .driveGhost: break
        case .trackLive: break
        case .walkLap: break
        case .plan, .summary, .markers, .history: break
        case nil: break
        }
    }
    """
    expect("complete switch allowed", complete, None)

    missing_gallery = enum + """
    func f(_ appStoreScene: AppStoreScene?) {
        switch appStoreScene {
        case .driveGhost: break
        case .trackLive: break
        case .walkLap: break
        case nil: break
        }
    }
    """
    expect("missing gallery cases flagged", missing_gallery,
           "missing .history, .markers, .plan, .summary")

    missing_nil = enum + """
    func f(_ appStoreScene: AppStoreScene?) {
        switch appStoreScene {
        case .driveGhost, .trackLive, .walkLap, .plan, .summary, .markers, .history: break
        }
    }
    """
    expect("optional missing nil flagged", missing_nil, "missing nil")

    with_default = enum + """
    func f(_ appStoreScene: AppStoreScene?) {
        switch appStoreScene {
        case .driveGhost: break
        default: break
        }
    }
    """
    expect("default allowed", with_default, None)

    non_optional = enum + """
    func f(_ scene: AppStoreScene) {
        switch scene {
        case .driveGhost, .trackLive, .walkLap, .plan, .summary, .markers, .history: break
        }
    }
    """
    expect("non-optional complete allowed", non_optional, None)

    unrelated = """
    enum AppStoreScene { case driveGhost, plan }
    func f(_ mode: AppMode) {
        switch mode {
        case .drive: break
        case .track: break
        }
    }
    """
    expect("unrelated switch ignored", unrelated, None)

    comment = enum + """
    func f(_ scene: AppStoreScene) {
        // switch scene { case .driveGhost: break }
        switch scene {
        case .driveGhost, .trackLive, .walkLap, .plan, .summary, .markers, .history: break
        }
    }
    """
    expect("comment ignored", comment, None)

    if fails:
        print("check-exhaustive-switches --self-test: FAILED")
        for f in fails:
            print(f"  - {f}")
        return 1
    print("check-exhaustive-switches --self-test: OK — flags a switch over AppStoreScene that "
          "drops .plan/.summary/.markers/.history or nil; allows a complete list or a default; "
          "ignores comments and unrelated switches.")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    if any(a.startswith("-") for a in sys.argv[1:]):
        print("Usage: python3 ci/check-exhaustive-switches.py [--self-test]", file=sys.stderr)
        return 2
    repo = repo_root()
    errs, enums = scan_repo(repo)
    if errs:
        print("check-exhaustive-switches: FAILED")
        for e in errs:
            print(f"  - {e}")
        return 1
    names = ", ".join(f"{n} ({len(c)} cases)" for n, c in sorted(enums.items())) or "no scene enums"
    print("check-exhaustive-switches: OK — every switch over " + names
          + " lists every case or has a default.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
