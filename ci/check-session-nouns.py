#!/usr/bin/env python3
"""Fail on a hard-coded user-facing 'drive' string, or drive-only phrasing, in shared,
walk/run or track paths.

Session copy must go through SessionNoun (the session's mode, not the current tab).
Genuinely drive-only wording (the Drive tab name, inclusive lists of every mode)
is allowlisted. Drive-only verbs such as "pull over", "while driving" and
"keep driving" must not appear in walk/run/track paths; SessionNoun holds the
mode-aware variants.

    python3 ci/check-session-nouns.py
    python3 ci/check-session-nouns.py --self-test
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

DRIVE_WORD = re.compile(r"\bdrives?\b", re.IGNORECASE)

# Files that define the nouns, or are genuinely drive-only (the Drive tab name lives in AppMode).
ALLOW_FILES = {
    "GhostLane/Logic/SessionNoun.swift",
}

# User-facing literals that mention "drive" on purpose: the tab name, a list of every mode,
# or a drive-only feature.
ALLOWED_LITERALS = {
    "Drive",
    "Switch to Drive",
}

# Verbs and phrases that are only correct on a drive. Walks, runs and track sessions
# must use SessionNoun (for example "Stop when it's safe to...").
DRIVE_ONLY_PHRASES = re.compile(
    r"\bpull over\b"
    r"|\bwhile driving\b"
    r"|\bbehind the wheel\b"
    r"|\bkeep driving\b"
    r"|\bthe car\b"
    r"|\byour car\b"
    r"|\bpark the\b"
    r"|\bis driven\b",
    re.IGNORECASE,
)

# After \(interpolations) are stripped. Tab names and inclusive "drive, walk, run or track" copy.
ALLOWED_PATTERNS = [
    re.compile(r"^Drive$"),
    re.compile(r"^Switch to Drive$"),
    re.compile(r"-uitest-free-drive$"),
    re.compile(r"Drive tab"),
    re.compile(r"Drive, Walk/Run"),
    re.compile(r"Drive or Walk/Run"),
    re.compile(r"Drive, Plan and History"),
    re.compile(r"\bdrive, walk, run\b", re.I),
    re.compile(r"\bdrives, walks, runs\b", re.I),
    # Accessibility / launch identifiers, not shown as copy: driveStartButton, root.drive
    re.compile(r"^[\w.\-]*drive[\w.\-]*$", re.I),
]


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir() and (p / "GhostLaneTests").is_dir():
            return p
    sys.exit("check-session-nouns: could not find the Ghost Lane repo root")


def strip_interpolations(literal: str) -> str:
    """Replace Swift \\( ... ) interpolations with a space so identifiers like drive.foo are ignored."""
    out: list[str] = []
    i, n = 0, len(literal)
    while i < n:
        if literal.startswith("\\(", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if literal[i] == "(":
                    depth += 1
                elif literal[i] == ")":
                    depth -= 1
                i += 1
            out.append(" ")
            continue
        out.append(literal[i])
        i += 1
    return "".join(out)


def swift_string_literals(source: str) -> list[tuple[int, str]]:
    out: list[tuple[int, str]] = []
    i, n, line = 0, len(source), 1
    while i < n:
        c = source[i]
        if c == "\n":
            line += 1
            i += 1
        elif source.startswith("//", i):
            j = source.find("\n", i)
            i = n if j < 0 else j
        elif source.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if source.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif source.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    if source[i] == "\n":
                        line += 1
                    i += 1
        elif c == '"':
            i += 1
            start_line, buf = line, []
            while i < n and source[i] != "\n":
                if source[i] == "\\" and i + 1 < n:
                    buf.append(source[i:i + 2])
                    i += 2
                    continue
                if source[i] == '"':
                    i += 1
                    break
                buf.append(source[i])
                i += 1
            out.append((start_line, "".join(buf)))
        else:
            i += 1
    return out


def phrase_issue(literal: str) -> str | None:
    """None if the literal is allowed; otherwise a short reason to flag it."""
    if literal in ALLOWED_LITERALS:
        return None
    text = strip_interpolations(literal)
    allowed_pattern = any(pat.search(text) for pat in ALLOWED_PATTERNS)
    if DRIVE_ONLY_PHRASES.search(text):
        return "drive-only wording"
    if DRIVE_WORD.search(text):
        if allowed_pattern:
            return None
        return "hard-coded 'drive'"
    return None


def scan_source(rel: str, source: str) -> list[str]:
    if rel in ALLOW_FILES:
        return []
    errs: list[str] = []
    for line, literal in swift_string_literals(source):
        # Decode simple escapes so we compare the text a user would see.
        shown = literal.replace("\\n", "\n").replace("\\t", "\t").replace('\\"', '"')
        issue = phrase_issue(shown)
        if issue is None:
            continue
        errs.append(f"{rel}:{line}: {issue} in {shown!r}; use SessionNoun for the session's mode")
    return errs


def scan_repo(repo: Path) -> list[str]:
    errs: list[str] = []
    root = repo / "GhostLane"
    for path in sorted(root.rglob("*.swift")):
        if any(part in {".build", "DerivedData", "Assets.xcassets"} for part in path.parts):
            continue
        rel = str(path.relative_to(repo))
        errs += scan_source(rel, path.read_text(encoding="utf-8"))
    return errs


def self_test() -> int:
    fails: list[str] = []

    def expect(label: str, errs: list[str], needle: str | None) -> None:
        if needle is None and errs:
            fails.append(f"{label}: unexpected {errs}")
        elif needle is not None and not any(needle in e for e in errs):
            fails.append(f"{label}: expected {needle!r} in {errs}")

    expect("session noun file allowed", scan_source("GhostLane/Logic/SessionNoun.swift",
                                                    'let s = "Discard drive"\n'), None)
    expect("tab name allowed", scan_source("GhostLane/Views/ModeTabBar.swift",
                                           'let t = "Drive"\nlet a = "Switch to Drive"\n'), None)
    expect("interpolation ignored", scan_source("GhostLane/Views/HistoryView.swift",
                                                'Text("Left \\(drive.departure) · arrived")\n'), None)
    expect("accessibility id allowed", scan_source("GhostLane/Logic/AccessibilityID.swift",
                                                   'static let driveStartButton = "driveStartButton"\n'), None)
    expect("inclusive list allowed", scan_source("GhostLane/Logic/LocationAccessPolicy.swift",
                                                 'let n = "time a drive, walk, run or track session"\n'), None)
    expect("hard-coded discard flagged", scan_source("GhostLane/Views/DriveView.swift",
                                                     'Button("Discard drive", role: .destructive) {}\n'),
           "hard-coded 'drive'")
    expect("hard-coded saved flagged", scan_source("GhostLane/Views/DriveDetailView.swift",
                                                   'Text("Drive saved")\n'),
           "hard-coded 'drive'")
    expect("comment ignored", scan_source("GhostLane/Views/DriveView.swift",
                                          '// Discard drive\nlet ok = "Keep going"\n'), None)

    expect("pull over flagged", scan_source("GhostLane/Views/DriveView.swift",
                                            'Text("Pull over to discard this walk.")\n'),
           "drive-only wording")
    expect("while driving flagged", scan_source("GhostLane/Views/MarkersView.swift",
                                                'Text("don\'t use the app in ways that distract you while driving.")\n'),
           "drive-only wording")
    expect("keep driving flagged", scan_source("GhostLane/Views/DriveView.swift",
                                               'Button("Keep driving") {}\n'),
           "drive-only wording")
    expect("session noun file still allows pull over", scan_source(
        "GhostLane/Logic/SessionNoun.swift", 'return "Pull over to discard this drive."\n'), None)

    if fails:
        print("check-session-nouns --self-test: FAILED")
        for f in fails:
            print(f"  - {f}")
        return 1
    print("check-session-nouns --self-test: OK — flags a hard-coded 'Discard drive' or 'Pull over' in a shared view, "
          "allows SessionNoun.swift, the Drive tab name, inclusive mode lists, interpolations and comments.")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    if any(a.startswith("-") for a in sys.argv[1:]):
        print("Usage: python3 ci/check-session-nouns.py [--self-test]", file=sys.stderr)
        return 2
    errs = scan_repo(repo_root())
    if errs:
        print("check-session-nouns: FAILED")
        for e in errs:
            print(f"  - {e}")
        return 1
    print("check-session-nouns: OK — shared, walk/run and track copy goes through SessionNoun; "
          "the Drive tab name is allowlisted; drive-only verbs are flagged.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
