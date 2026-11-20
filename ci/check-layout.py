#!/usr/bin/env python3
"""Layout guards for the Drive screen, the drive detail screen and the tab pill (rule 6.17).

Anthony's on-device notes found: an empty ~50 pt band under the pill, a Segments row the bar cut off, an
off-center pencil, a ~120 pt Stop wider than the pill, map buttons without the card stroke, and a tall title.
This check keeps those fixed (comments and string literals are ignored):

  * ModeTabBar: side margin comes from DriveControlMetrics, the bottom padding from TabBarPlacement
    (no fixed `bottomFloat`), so the pill sits low and the band stays short.
  * DriveView: Stop uses DriveControlMetrics.stopHeight inside a stack with ModeTabBarMetrics.sideMargin (same
    width as the pill), is not `.borderedProminent`; Drop a marker is drawn in the same stack, above Stop,
    gated by MarkerDropVisibility.showsButton(session:); the nav bar is hidden for a compact title.
  * More and orientation buttons use mapRoundButtonChrome(), and the stats card and those buttons stroke with
    Theme.cardStrokeWidth (no hard-coded lineWidth with cardStroke).
  * DriveDetailView: the body scrolls (ScrollView) with a bottom content margin, and has no
    ignoresSafeArea, so the Segments row clears the bar.
  * The pencil uses the shared ToolbarCircleIcon (no `minWidth: 44` label).
  * Only the allowed files may use ignoresSafeArea on the bottom edge.

    python3 ci/check-layout.py              # scan GhostLane/Views
    python3 ci/check-layout.py --self-test  # check the scanner on built-in samples
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

VIEWS = "GhostLane/Views"


def repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def blank(src: str) -> str:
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
        if c == '"':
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
                if ch == '"':
                    out.append(ch)
                    i += 1
                    break
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def block(cleaned: str, anchor: str) -> str | None:
    """Text from `anchor` through the matching close brace of its first `{`."""
    start = cleaned.find(anchor)
    if start < 0:
        return None
    brace = cleaned.find("{", start)
    if brace < 0:
        return None
    depth = 0
    for i in range(brace, len(cleaned)):
        if cleaned[i] == "{":
            depth += 1
        elif cleaned[i] == "}":
            depth -= 1
            if depth == 0:
                return cleaned[start : i + 1]
    return None


def check_tabbar(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    if "bottomFloat" in c:
        errs.append(f"{path}: fixed bottomFloat is gone; use TabBarPlacement.bottomPadding (pill sits low)")
    if "DriveControlMetrics.sideMargin" not in c:
        errs.append(f"{path}: ModeTabBarMetrics.sideMargin must come from DriveControlMetrics.sideMargin (Stop shares it)")
    if "TabBarPlacement.bottomPadding" not in c or ".padding(.bottom, ModeTabBarMetrics.bottomPadding)" not in c:
        errs.append(f"{path}: the band's bottom padding must be ModeTabBarMetrics.bottomPadding (TabBarPlacement)")
    return errs


def check_drive_view(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    stop = block(c, "private var stopButton")
    if stop is None:
        errs.append(f"{path}: stopButton not found")
    else:
        if "DriveControlMetrics.stopHeight" not in stop:
            errs.append(f"{path}: Stop must use DriveControlMetrics.stopHeight (about 56 pt)")
        if "borderedProminent" in stop or re.search(r"minHeight:\s*7\d", stop):
            errs.append(f"{path}: Stop must not use .borderedProminent / a 72 pt minHeight (it rendered ~120 pt)")
    screen = block(c, "private func drivingScreen")
    if screen is None:
        errs.append(f"{path}: drivingScreen not found")
    else:
        pos_stop = screen.find("stopButton")
        pos_report = screen.find("reportButton")
        if pos_stop < 0 or pos_report < 0:
            errs.append(f"{path}: drivingScreen must draw reportButton and stopButton itself")
        elif pos_report > pos_stop:
            errs.append(f"{path}: Drop a marker must be above Stop")
        if "ModeTabBarMetrics.sideMargin" not in screen:
            errs.append(f"{path}: the Stop stack must use ModeTabBarMetrics.sideMargin (same width as the pill)")
        if "DriveControlMetrics.stackSpacing" not in screen:
            errs.append(f"{path}: the Stop stack must use DriveControlMetrics.stackSpacing")
    if "MarkerDropVisibility.showsButton(session:" not in c:
        errs.append(f"{path}: Drop a marker must be gated by MarkerDropVisibility.showsButton(session:) (route and free drives)")
    report = block(c, "private var reportButton")
    if report is None or "DriveControlMetrics.markerHeight" not in report:
        errs.append(f"{path}: reportButton must use DriveControlMetrics.markerHeight")
    if ".toolbar(.hidden, for: .navigationBar)" not in c or "compactTitle" not in c:
        errs.append(f"{path}: the Drive screen uses a compact title row with the navigation bar hidden")
    for name in ("private var discardMenu", "private var orientationButton"):
        b = block(c, name)
        if b is None:
            errs.append(f"{path}: {name} not found")
        elif "mapRoundButtonChrome()" not in b:
            errs.append(f"{path}: {name} must use mapRoundButtonChrome() (shared stroke with the stats card)")
    for i, line in enumerate(c.splitlines(), 1):
        if "cardStroke" in line and re.search(r"lineWidth:\s*\d", line):
            errs.append(f"{path}:{i}: use Theme.cardStrokeWidth, not a literal width, with cardStroke")
    cam = block(c, "private func updateLiveCamera")
    if cam is None or "case .north" not in cam or "heading: 0" not in cam:
        errs.append(f"{path}: updateLiveCamera must re-apply a heading-0 camera for north-up")
    return errs


def check_detail(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    body = block(c, "var body: some View")
    if body is None or "ScrollView" not in body:
        errs.append(f"{path}: the drive detail body must scroll (ScrollView) so Segments is reachable")
    elif "contentMargins(.bottom" not in body:
        errs.append(f"{path}: the drive detail ScrollView needs a bottom contentMargins so the last row clears the bar")
    if "ignoresSafeArea" in c:
        errs.append(f"{path}: the drive detail must not ignore the safe area (the bar's inset must apply)")
    bar = block(src, "private var idleSegmentsBar")  # raw source: the accessibility labels are strings
    if bar is None or "Edit segments" not in bar or "Make a segment" not in bar:
        errs.append(f"{path}: the Segments header needs the add and edit controls")
    return errs


def check_editing(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    if "ToolbarCircleIcon" not in c:
        errs.append(f"{path}: the edit pencil must use the shared ToolbarCircleIcon (centered 44 pt circle)")
    if "minWidth: 44" in c:
        errs.append(f"{path}: the pencil label must not use frame(minWidth: 44, ...) (it sat off-center)")
    return errs


ALLOWED_BOTTOM_IGNORE = ("ModeTabBar.swift", "Theme.swift")
IGNORE = re.compile(r"ignoresSafeArea\s*\(([^)]*)\)")


def check_ignore(path: str, src: str) -> list[str]:
    if path.endswith(ALLOWED_BOTTOM_IGNORE):
        return []
    errs: list[str] = []
    for i, line in enumerate(blank(src).splitlines(), 1):
        m = IGNORE.search(line)
        if m and ("bottom" in m.group(1) or "all" in m.group(1)) and ".background" not in line:
            errs.append(f"{path}:{i}: ignoresSafeArea on the bottom edge hides content behind the tab band")
    return errs


def scan(files: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for path, src in files.items():
        if path.endswith("ModeTabBar.swift"):
            errs += check_tabbar(path, src)
        if path.endswith("DriveView.swift"):
            errs += check_drive_view(path, src)
        if path.endswith("DriveDetailView.swift"):
            errs += check_detail(path, src)
        if path.endswith("DriveEditing.swift"):
            errs += check_editing(path, src)
        errs += check_ignore(path, src)
    return errs


GOOD_DRIVE = '''
struct DriveView: View {
    private var showsReportButton: Bool { MarkerDropVisibility.showsButton(session: coordinator.active, tab: rootTab) }
    var body: some View {
        content.toolbar(.hidden, for: .navigationBar).safeAreaInset(edge: .top) { compactTitle }
    }
    private func drivingScreen(_ s: Int) -> some View {
        ZStack {
            VStack(spacing: CGFloat(DriveControlMetrics.stackSpacing)) {
                if showsReportButton { reportButton }
                stopButton
            }
            .padding(.horizontal, ModeTabBarMetrics.sideMargin)
        }
    }
    private var stopButton: some View {
        Button { } label: { Text("Stop").frame(height: CGFloat(DriveControlMetrics.stopHeight)) }
    }
    private var reportButton: some View {
        Button { } label: { Text("x").frame(height: CGFloat(DriveControlMetrics.markerHeight)) }
    }
    private var orientationButton: some View { Button { } label: { Image().mapRoundButtonChrome() } }
    private var discardMenu: some View { Menu { } label: { Image().mapRoundButtonChrome() } }
    private func updateLiveCamera() {
        switch choice { case .north(let c, let d): cam = MapCamera(heading: 0) }
    }
}
'''


def self_test() -> int:
    fails: list[str] = []

    def expect(label: str, got: list[str], needle: str | None) -> None:
        if needle is None and got:
            fails.append(f"{label}: unexpected {got}")
        elif needle is not None and not any(needle in e for e in got):
            fails.append(f"{label}: expected '{needle}' in {got}")

    expect("good drive", check_drive_view("DriveView.swift", GOOD_DRIVE), None)
    expect("big stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "frame(height: CGFloat(DriveControlMetrics.stopHeight))", "frame(minHeight: 72)").replace(
        'Button { } label: { Text("Stop")', 'Button { } label: { Text("Stop")')), "stopHeight")
    expect("prominent stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        'Button { } label: { Text("Stop")', 'Button { } label: { Text("Stop")').replace(
        "private var stopButton: some View {\n        Button", "private var stopButton: some View {\n        Button")
        .replace('.frame(height: CGFloat(DriveControlMetrics.stopHeight)) }\n    }',
                 '.frame(height: CGFloat(DriveControlMetrics.stopHeight)) }.buttonStyle(.borderedProminent)\n    }', 1)),
        "borderedProminent")
    expect("stop not in pill margins", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".padding(.horizontal, ModeTabBarMetrics.sideMargin)", ".padding(.horizontal, 16)")), "sideMargin")
    expect("marker below stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "if showsReportButton { reportButton }\n                stopButton",
        "stopButton\n                if showsReportButton { reportButton }")), "above Stop")
    expect("old marker gate", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "MarkerDropVisibility.showsButton(session: coordinator.active, tab: rootTab)",
        "MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: m, tab: rootTab)")), "showsButton(session:")
    expect("bare map button", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "private var orientationButton: some View { Button { } label: { Image().mapRoundButtonChrome() } }",
        "private var orientationButton: some View { Button { } label: { Image() } }")), "orientationButton")
    expect("literal stroke", check_drive_view("DriveView.swift", GOOD_DRIVE + "\nx.stroke(Theme.cardStroke, lineWidth: 1)\n"),
           "cardStrokeWidth")
    expect("stroke in comment ignored", check_drive_view("DriveView.swift", GOOD_DRIVE + "\n// stroke(Theme.cardStroke, lineWidth: 1)\n"), None)
    expect("no north camera", check_drive_view("DriveView.swift", GOOD_DRIVE.replace("heading: 0", "heading: h")), "north-up")
    expect("nav bar shown", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(".toolbar(.hidden, for: .navigationBar)", "")),
           "compact title")

    good_bar = '''
enum ModeTabBarMetrics { static let sideMargin = CGFloat(DriveControlMetrics.sideMargin)
  static var bottomPadding: CGFloat { CGFloat(TabBarPlacement.bottomPadding(safeAreaBottom: 0)) } }
struct ModeTabBar { var body: some View { pill.padding(.bottom, ModeTabBarMetrics.bottomPadding)
  .background(Theme.background.ignoresSafeArea(edges: .bottom)) } }
'''
    expect("good bar", check_tabbar("ModeTabBar.swift", good_bar), None)
    expect("fixed float", check_tabbar("ModeTabBar.swift", good_bar + "\nlet bottomFloat = 8\n"), "bottomFloat")
    expect("bar margin literal", check_tabbar("ModeTabBar.swift", good_bar.replace(
        "CGFloat(DriveControlMetrics.sideMargin)", "24")), "sideMargin")

    good_detail = '''
struct DriveDetailView {
    var body: some View {
        GeometryReader { geo in ScrollView { content }.contentMargins(.bottom, 12, for: .scrollContent) }
    }
    private var idleSegmentsBar: some View { HStack { Button {} label: { Text("x") }.accessibilityLabel("Edit segments"); Button {} label: { Text("y") }.accessibilityLabel("Make a segment") } }
}
'''
    expect("good detail", check_detail("DriveDetailView.swift", good_detail), None)
    expect("fixed detail", check_detail("DriveDetailView.swift", good_detail.replace("ScrollView { content }", "VStack { content }")),
           "must scroll")
    expect("no margin", check_detail("DriveDetailView.swift", good_detail.replace(
        ".contentMargins(.bottom, 12, for: .scrollContent)", "")), "contentMargins")
    expect("detail ignores safe area", check_detail("DriveDetailView.swift", good_detail + "\nx.ignoresSafeArea()\n"), "safe area")
    expect("no edit control", check_detail("DriveDetailView.swift", good_detail.replace("Edit segments", "Segs")), "add and edit")

    expect("good pencil", check_editing("DriveEditing.swift", "ToolbarCircleIcon(systemName: \"x\")"), None)
    expect("old pencil", check_editing("DriveEditing.swift", "Image().frame(minWidth: 44, minHeight: 44)"), "ToolbarCircleIcon")

    expect("bottom ignore", check_ignore("Views/PlanView.swift", "x.ignoresSafeArea(edges: .bottom)"), "bottom edge")
    expect("background ignore ok", check_ignore("Views/PlanView.swift", "x.background(Theme.background.ignoresSafeArea())"), None)
    expect("tab bar ignore allowed", check_ignore("Views/ModeTabBar.swift", "x.ignoresSafeArea(edges: .bottom)"), None)

    if fails:
        print("check-layout --self-test: FAILED")
        for f in fails:
            print(f"  - {f}")
        return 1
    print("check-layout --self-test: OK — flags a big or prominent Stop, Stop off the pill's margins, marker "
          "below Stop or gated the old way, map buttons without the shared stroke, a non-scrolling drive "
          "detail, a missing bottom margin, an off-center pencil label and bottom ignoresSafeArea; allows "
          "comments and strings.")
    return 0


def main() -> int:
    args = sys.argv[1:]
    if "--self-test" in args:
        return self_test()
    repo = repo_root()
    files = {str(p.relative_to(repo)): p.read_text(encoding="utf-8") for p in sorted((repo / VIEWS).rglob("*.swift"))}
    errs = scan(files)
    if errs:
        print("check-layout: FAILED")
        for e in errs:
            print(f"  - {e}")
        return 1
    print(f"check-layout: OK — {len(files)} files in {VIEWS}/: Stop and Drop a marker line up with the pill, map "
          "buttons share the card stroke, the drive detail scrolls clear of the bar, and the pencil is centered.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
