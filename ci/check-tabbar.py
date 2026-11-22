#!/usr/bin/env python3
"""Fail if a SwiftUI view under GhostLane/Views/ uses a system TabView or .tabItem.

iOS 26 draws a Liquid Glass tab bar for TabView even when `.toolbar(.hidden, for: .tabBar)`
is applied on the TabView itself (abcba7d: Anthony saw two bars). RootView must use a custom
container only. The one exception is the tutorial's PAGE-style TabView (TutorialView.swift,
`.tabViewStyle(.page`, no .tabItem): a paging TabView draws page dots, never a tab bar. This check also requires every `glassEffect(` in those files to sit inside
an `#available(iOS 26`, and that ModeTabBar.swift uses `Theme.background` for the
opaque band behind the pill (comments / string literals are ignored).

    python3 ci/check-tabbar.py              # scan GhostLane/Views
    python3 ci/check-tabbar.py --self-test  # check the scanner on built-in samples

Invoked by the simulator-build workflow in codemagic.yaml.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SCAN_DIR = "GhostLane/Views"

TABVIEW = re.compile(r"\bTabView\b")
TABITEM = re.compile(r"\btabItem\b")
GLASS = re.compile(r"\bglassEffect\s*\(")
AVAILABLE_IOS_26 = re.compile(r"#available\s*\(\s*iOS\s*26")
PAGE_STYLE = re.compile(r"\.tabViewStyle\s*\(\s*\.page\b")
PAGED_TABVIEW_FILES = ("TutorialView.swift",)


def paged_tabview_allowed(path: str, cleaned: str) -> bool:
    """Only the tutorial may use a TabView, and only in page style (no tab bar is drawn)."""
    return (path.endswith(PAGED_TABVIEW_FILES) and PAGE_STYLE.search(cleaned) is not None
            and not TABITEM.search(cleaned) and not re.search(r"\.tabViewStyle\s*\(\s*\.(automatic|sidebarAdaptable|tabBarOnly)", cleaned))


def repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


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
        if c in "\"'":
            quote = c
            out.append(c)
            i += 1
            while i < n:
                ch = src[i]
                if ch == "\\":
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


def findings(path: str, src: str) -> list[str]:
    cleaned = blank_comments_and_strings(src)
    errors: list[str] = []
    paged_ok = paged_tabview_allowed(path, cleaned)
    for i, line in enumerate(cleaned.splitlines(), 1):
        if TABVIEW.search(line) and not paged_ok:
            errors.append(f"{path}:{i}: system TabView is banned in Views (use RootView's custom container)")
        if TABITEM.search(line):
            errors.append(f"{path}:{i}: .tabItem is banned in Views (it belongs to TabView)")
    if GLASS.search(cleaned) and not AVAILABLE_IOS_26.search(cleaned):
        # Report the first glassEffect line for a useful path:line.
        for i, line in enumerate(cleaned.splitlines(), 1):
            if GLASS.search(line):
                errors.append(
                    f"{path}:{i}: glassEffect must be inside #available(iOS 26, *) "
                    "(and #if compiler(>=6.2) so older Xcode can compile)"
                )
                break
    if path.endswith("ModeTabBar.swift") and "Theme.background" not in cleaned:
        errors.append(
            f"{path}: the tab band must use Theme.background so content cannot show through or around the pill"
        )
    return errors


def self_test() -> int:
    failures: list[str] = []
    bad_tab = '''
import SwiftUI
struct RootView: View {
    var body: some View {
        TabView {
            Text("Hi").tabItem { Label("Home", systemImage: "house") }
        }
        .toolbar(.hidden, for: .tabBar)
    }
}
'''
    got = findings("BadTab.swift", bad_tab)
    if len(got) < 2 or not any("TabView" in e for e in got) or not any("tabItem" in e for e in got):
        failures.append(f"bad TabView sample not fully flagged: {got}")

    paged = '''
import SwiftUI
struct TutorialView: View {
    var body: some View {
        TabView(selection: $page) { Text("1").tag(0) }
            .tabViewStyle(.page(indexDisplayMode: .always))
    }
}
'''
    got = findings("GhostLane/Views/TutorialView.swift", paged)
    if got:
        failures.append(f"tutorial page-style TabView flagged: {got}")
    got = findings("GhostLane/Views/HistoryView.swift", paged)
    if not any("TabView" in e for e in got):
        failures.append(f"page-style TabView outside the tutorial not flagged: {got}")
    got = findings("GhostLane/Views/TutorialView.swift", paged.replace(".tabViewStyle(.page(indexDisplayMode: .always))", ""))
    if not any("TabView" in e for e in got):
        failures.append(f"tutorial TabView without page style not flagged: {got}")
    got = findings("GhostLane/Views/TutorialView.swift", paged.replace('Text("1")', 'Text("1").tabItem { Text("x") }'))
    if not any("tabItem" in e for e in got):
        failures.append(f"tutorial tabItem not flagged: {got}")

    bad_glass = '''
import SwiftUI
extension View {
    func chrome() -> some View {
        self.glassEffect(.regular, in: Capsule())
    }
}
'''
    got = findings("BadGlass.swift", bad_glass)
    if not any("glassEffect" in e for e in got):
        failures.append(f"ungarded glassEffect not flagged: {got}")

    good = '''
import SwiftUI
// A comment about why we do not use TabView or .tabItem.
struct RootView: View {
    var body: some View {
        ZStack { Text("Hi") }
        let note = "TabView and tabItem stay banned"
    }
}
extension View {
    @ViewBuilder
    func tabBarGlassChrome() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
        #else
        self.background(.ultraThinMaterial, in: Capsule())
        #endif
    }
}
'''
    got = findings("Good.swift", good)
    if got:
        failures.append(f"good sample flagged: {got}")

    bare_band = """
import SwiftUI
struct ModeTabBar: View {
    var body: some View { pill }
}
"""
    got = findings("GhostLane/Views/ModeTabBar.swift", bare_band)
    if not any("Theme.background" in e for e in got):
        failures.append(f"ModeTabBar without Theme.background not flagged: {got}")

    good_bar = """
import SwiftUI
struct ModeTabBar: View {
    var body: some View {
        pill
            .background(Theme.background.ignoresSafeArea(edges: .bottom))
    }
}
"""
    got = findings("GhostLane/Views/ModeTabBar.swift", good_bar)
    if got:
        failures.append(f"ModeTabBar with Theme.background flagged: {got}")

    if failures:
        print("check-tabbar --self-test: FAILED")
        for f in failures:
            print(f"  - {f}")
        return 1
    print(
        "check-tabbar --self-test: OK — flags TabView and tabItem in Views (only the tutorial's page-style TabView is allowed), glassEffect "
        "without #available(iOS 26, and ModeTabBar missing Theme.background; allows comments, "
        "strings, and guarded glass."
    )
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    repo = repo_root()
    views = repo / SCAN_DIR
    errors: list[str] = []
    count = 0
    for p in sorted(views.rglob("*.swift")):
        count += 1
        errors += findings(str(p.relative_to(repo)), p.read_text(encoding="utf-8"))
    if errors:
        print("check-tabbar: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(
        f"check-tabbar: OK — {count} Swift files in {SCAN_DIR}/ use no TabView or .tabItem, "
        "and any glassEffect is inside #available(iOS 26"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
