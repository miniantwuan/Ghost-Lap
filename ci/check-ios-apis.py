#!/usr/bin/env python3
"""Fail if app or test Swift code uses macOS-only Foundation/AppKit APIs outside an `#if os(macOS)` block.

The GhostLaneTests bundle is compiled with the iOS Simulator SDK, which has no `Foundation.Process`
(f20f9b7: "cannot find 'Process' in scope" in AdsConfigTests/BrandingTests). Any .swift under GhostLane/ or
GhostLaneTests/ that names Process, NSTask, NSWorkspace, NSApplication, Host/NSHost, NSAppleScript,
NSUserUnixTask, NSRunningApplication, NSPasteboard, NSScreen or imports AppKit/Cocoa must do so inside a
branch whose condition only allows macOS (and optionally Linux, where swift-corelibs-foundation has Process
for the ci/logic-tests package), e.g. `#if os(macOS) || os(Linux)` / `#if canImport(AppKit)`. The `#else`
branch of such a block is the iOS branch and is checked. Comments and string literals are ignored.

    python3 ci/check-ios-apis.py              # scan the repo
    python3 ci/check-ios-apis.py --self-test  # check the scanner on built-in samples

Invoked by the simulator-build workflow in codemagic.yaml.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SCAN_DIRS = ("GhostLane", "GhostLaneTests")
SKIP_DIR_NAMES = {".build", "DerivedData", ".git", "__pycache__", "build"}

BANNED = [
    (re.compile(r"\bProcess\s*\("), "Process("),
    (re.compile(r"\bProcess\s*\."), "Process."),
    (re.compile(r"(?::|->|\bas[?!]?)\s*Process\b(?!Info)"), "Process type"),
    (re.compile(r"\bNSTask\b"), "NSTask"),
    (re.compile(r"\bNSWorkspace\b"), "NSWorkspace"),
    (re.compile(r"\bNSApplication\b"), "NSApplication"),
    (re.compile(r"\bNSApp\b"), "NSApp"),
    (re.compile(r"(?<![\w.])Host\s*\.(current|name|names|address|addresses)\b"), "Host."),
    (re.compile(r"\bNSHost\b"), "NSHost"),
    (re.compile(r"\bNSAppleScript\b"), "NSAppleScript"),
    (re.compile(r"\bNSUserUnixTask\b"), "NSUserUnixTask"),
    (re.compile(r"\bNSUserScriptTask\b"), "NSUserScriptTask"),
    (re.compile(r"\bNSRunningApplication\b"), "NSRunningApplication"),
    (re.compile(r"\bNSPasteboard\b"), "NSPasteboard"),
    (re.compile(r"\bNSScreen\b"), "NSScreen"),
    (re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:AppKit|Cocoa)\b", re.M), "import AppKit/Cocoa"),
]

OS_TOKEN = re.compile(r"(!?)\s*(os|canImport|targetEnvironment)\s*\(\s*(\w+)\s*\)")
ALLOWED_OS = {("os", "macOS"), ("os", "Linux"), ("canImport", "AppKit"), ("canImport", "Cocoa")}


def _unwrap(expr: str) -> str:
    """Drop stray grouping parens around one term, e.g. `(os(macOS)` -> `os(macOS)`; keeps `os(macOS)` intact."""
    expr = expr.strip()
    while expr.startswith("(") :
        expr = expr[1:].strip()
    while expr.endswith(")") and expr.count(")") > expr.count("("):
        expr = expr[:-1].strip()
    return expr


def is_mac_only(cond: str) -> bool:
    """True when the #if condition can only be true off iOS: an `||` of os(macOS)/os(Linux)/canImport(AppKit)."""
    cond = cond.strip()
    if "&&" in cond:
        return any(is_mac_only(part) for part in cond.split("&&"))
    parts = [_unwrap(p) for p in cond.split("||")]
    if not parts:
        return False
    for p in parts:
        m = OS_TOKEN.fullmatch(p)
        if not m or m.group(1) or (m.group(2), m.group(3)) not in ALLOWED_OS:
            return False
    return True


def blank_comments_and_strings(src: str) -> str:
    """Replace comments and string-literal contents with spaces, keeping newlines (line numbers stay right)."""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i)); i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", src[i:j])); i = j
        elif src.startswith('"""', i):
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            out.append('"' + re.sub(r"[^\n]", " ", src[i + 1:j - 1]) + '"'); i = j
        elif c == '"':
            j = i + 1
            while j < n and src[j] != '"' and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            j = min(j + 1, n)
            out.append('"' + " " * max(0, j - i - 2) + '"'); i = j
        else:
            out.append(c); i += 1
    return "".join(out)


def findings(path: str, src: str) -> list[str]:
    code = blank_comments_and_strings(src)
    errors = []
    # Stack of (this_branch_guarded, block_has_mac_only_if) per open #if.
    stack: list[list[bool]] = []
    for lineno, line in enumerate(code.split("\n"), 1):
        s = line.strip()
        if s.startswith("#if "):
            g = is_mac_only(s[4:])
            stack.append([g, g])
            continue
        if s.startswith("#elseif "):
            if stack:
                stack[-1][0] = is_mac_only(s[8:])
            continue
        if s.startswith("#else"):
            if stack:
                stack[-1][0] = False  # the #else of a macOS-only #if is the iOS branch
            continue
        if s.startswith("#endif"):
            if stack:
                stack.pop()
            continue
        if any(frame[0] for frame in stack):
            continue
        for rx, label in BANNED:
            if rx.search(line):
                errors.append(f"{path}:{lineno}: {label} is macOS-only (not in the iOS SDK); "
                              f"wrap it in `#if os(macOS)` (optionally `|| os(Linux)`) with an `#else` "
                              f"that throws XCTSkip, or run it as a Codemagic step")
    return errors


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir():
            return p
    sys.exit("check-ios-apis: could not find the Ghost Lane repo root")


def self_test() -> int:
    bad = '''import Foundation
import AppKit
func f() throws {
    let p = Process()
    try Process.run(URL(fileURLWithPath: "/bin/ls"), arguments: [])
    let t = NSTask()
    NSWorkspace.shared.open(url)
    _ = NSApplication.shared
    _ = Host.current().name
    var q: Process? = nil
}
#if os(macOS)
let ok = Process()
#else
let notOk = Process()
#endif
#if os(iOS)
let alsoBad = NSPasteboard.general
#endif
'''
    good = '''import Foundation
// Process() in a comment is fine, and so is "NSTask" in a string.
let s = "Process() NSWorkspace"
let info = ProcessInfo.processInfo.environment
/// Process-noise settings for one kind of movement.
#if os(macOS) || os(Linux)
func run() throws { let p = Process(); try p.run() }
#else
func run() throws { throw XCTSkip("runs as a Codemagic step") }
#endif
#if canImport(AppKit)
import AppKit
let w = NSWorkspace.shared
#endif
'''
    failures = []
    got = findings("Bad.swift", bad)
    lines = sorted({int(e.split(":")[1]) for e in got})
    want = [2, 4, 5, 6, 7, 8, 9, 10, 15, 18]
    if lines != want:
        failures.append(f"bad sample: expected lines {want}, got {lines}: {got}")
    g = findings("Good.swift", good)
    if g:
        failures.append(f"good sample flagged: {g}")
    if failures:
        print("check-ios-apis --self-test: FAILED")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("check-ios-apis --self-test: OK — flags Process/NSTask/NSWorkspace/NSApplication/Host./AppKit outside "
          "macOS-only #if blocks (including their #else), allows guarded code, ProcessInfo, comments and strings.")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    repo = repo_root()
    errors = []
    count = 0
    for d in SCAN_DIRS:
        for p in sorted((repo / d).rglob("*.swift")):
            if any(part in SKIP_DIR_NAMES for part in p.parts):
                continue
            count += 1
            errors += findings(str(p.relative_to(repo)), p.read_text(encoding="utf-8"))
    if errors:
        print("check-ios-apis: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(f"check-ios-apis: OK — {count} Swift files in GhostLane/ and GhostLaneTests/ use no macOS-only "
          f"Foundation/AppKit API outside `#if os(macOS)`")
    return 0


if __name__ == "__main__":
    sys.exit(main())
