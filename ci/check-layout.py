#!/usr/bin/env python3
"""Layout and visual-gate guards for the Drive screen, the drive detail, the tab band and the UI tests (rule 6.17).

Anthony's device notes found layout bugs Linux checks kept missing (23af9f5: Stop behind the pill, the hold picker
invisible). This check keeps the fixes in place and the visual gate wired (comments and strings are ignored):

  * RootView stacks the tab roots and ModeTabBar in a VStack (no bottom safeAreaInset for the bar), ignores only
    the bottom CONTAINER safe area, and draws ModePickerOverlay as a top-level overlay with a zIndex, inside an
    `if` (in the tree only while held, never at opacity 0). Every inactive tab root is parked off screen
    (RootTabPresentation) as well as hidden, so the Drive root cannot stay drawn over the other tabs (7540dc0).
  * ModeTabBar: no negative bottom padding; the band's padding is TabBarPlacement.bandBottomPadding; the picker is
    not inside the band; the side margin comes from DriveControlMetrics.
  * DriveView: Drop a marker then Stop side by side (HStack) in the map's bottom-right corner (`driveBottomStack`,
    a bottom safeAreaInset of the live screen, DriveControlMetrics.cornerInset), no offsets and NO background (the
    live map is full bleed behind it: the map alone ignores the bottom container safe area); no .contentMargins on
    the map (the Maps logo and Legal stay bottom-left); the marker uses mappin.and.ellipse; Stop uses
    DriveControlMetrics.stopHeight (not .borderedProminent); the
    marker is gated by MarkerDropVisibility.showsButton(session:); shared system nav bar and Settings gear
    (same as the other tabs, HUD below the bar); shared map-button stroke;
    north-up re-applies a heading-0 camera.
  * Horizontal rows: ScrollView(.horizontal appears only in Views/ChipRow.swift (16 pt content margins).
  * DriveDetailView scrolls with a bottom content margin and has the Segments add/edit controls.
  * The pill highlights only the selected tab (TabBarHighlight), has no matchedGeometryEffect and is re-created per
    selection (`.id(tab)`); tab buttons carry the selected trait.
  * Accessibility identifiers: every AccessibilityID is set by a view, and GhostLaneUITests' copy matches.
  * The UI-test target and scheme exist (project.yml, project.pbxproj), every UITest harness use in the app is
    inside #if DEBUG, and codemagic.yaml has the ios-ui-screenshots workflow (no signing, no publishing, PNG and
    .xcresult artifacts).

    python3 ci/check-layout.py              # scan the repository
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


def release_only(cleaned: str) -> str:
    """The code a Release build compiles: drops `#if DEBUG` regions (keeps their `#else` branch)."""
    out: list[str] = []
    stack: list[bool] = []  # True while the current branch is DEBUG-only
    for line in cleaned.splitlines():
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


def call_args(cleaned: str, anchor: str) -> str | None:
    """Text from `anchor` (ending in `(`) through its matching close paren."""
    start = cleaned.find(anchor)
    if start < 0:
        return None
    depth = 0
    for i in range(start + len(anchor) - 1, len(cleaned)):
        if cleaned[i] == "(":
            depth += 1
        elif cleaned[i] == ")":
            depth -= 1
            if depth == 0:
                return cleaned[start : i + 1]
    return None


NEG_BOTTOM = re.compile(r"\.padding\(\s*\.bottom\s*,\s*-")


def check_tabbar(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    if "bottomFloat" in c or "TabBarPlacement.bottomPadding(" in c:
        errs.append(f"{path}: use TabBarPlacement.bandBottomPadding (positive); the old fixed/negative padding is gone")
    if NEG_BOTTOM.search(c):
        errs.append(f"{path}: negative bottom padding on the band makes its height dishonest (23af9f5 regression)")
    if "DriveControlMetrics.sideMargin" not in c:
        errs.append(f"{path}: ModeTabBarMetrics.sideMargin must come from DriveControlMetrics.sideMargin (Stop shares it)")
    if "TabBarPlacement.bandBottomPadding" not in c or ".padding(.bottom, ModeTabBarMetrics.bottomPadding)" not in c:
        errs.append(f"{path}: the band's bottom padding must be ModeTabBarMetrics.bottomPadding (bandBottomPadding)")
    if "matchedGeometryEffect" in c:
        errs.append(f"{path}: no matchedGeometryEffect in the pill (the highlight stuck on Drive in the 52333be run)")
    if "TabBarHighlight.isHighlighted" not in c:
        errs.append(f"{path}: tab buttons must take their highlight from TabBarHighlight.isHighlighted")
    if ".isSelected" not in c:
        errs.append(f"{path}: the selected tab button needs the .isSelected accessibility trait")
    bar = block(c, "struct ModeTabBar: View")
    if bar is None:
        errs.append(f"{path}: struct ModeTabBar not found")
    elif "ModePickerOverlay" in bar or "pickerChip" in bar:
        errs.append(f"{path}: the hold picker must not live inside the band (RootView draws ModePickerOverlay)")
    if bar is not None:
        # 08413a1 probes: RootView re-rendered (root.tab=history) while the bar's body never ran again (bar.tab=drive),
        # even with plain values. The bar reads the shared @Observable AppShellModel from the environment, so
        # Observation invalidates its own body.
        if "@Environment(AppShellModel.self)" not in bar:
            errs.append(f"{path}: ModeTabBar must read the selection from @Environment(AppShellModel.self)")
        if "@Binding" in bar or re.search(r"\blet\s+selected\s*:", bar):
            errs.append(f"{path}: ModeTabBar must not take the selection as a binding or value; it reads AppShellModel")
        if "chipFrames" in bar:
            errs.append(f"{path}: ModeTabBar must not keep chip frames; AppShellModel holds them")
        if "shell.handleHold(" not in bar or "shell.selectTab(" not in bar:
            errs.append(f"{path}: tab taps and hold events must go through AppShellModel (selectTab / handleHold)")
    overlay = block(c, "struct ModePickerOverlay")
    if overlay is None or "AccessibilityID.modeHoldOverlay" not in overlay:
        errs.append(f"{path}: ModePickerOverlay with AccessibilityID.modeHoldOverlay is required")
    elif re.search(r"\.opacity\(\s*\w*[Vv]isible", overlay) or "forceVisible" in overlay:
        errs.append(f"{path}: ModePickerOverlay must not hide itself with opacity; RootView puts it in the tree only while held")
    elif "shell.reportChipFrame(" not in overlay or "ModeChipFramesKey" in c:
        errs.append(f"{path}: the picker chips report their frames into AppShellModel (reportChipFrame), not a preference "
                    "(the 08413a1 preference never reached RootView)")
    if bar is not None and "AccessibilityID.tabBar" not in bar:
        errs.append(f"{path}: the pill needs AccessibilityID.tabBar")
    return errs


def check_root(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    body = block(c, "var body: some View")
    if body is None:
        return [f"{path}: RootView body not found"]
    rel = release_only(c)
    stack = block(rel, "VStack(spacing: 0)")
    if stack is None or "tabRoots" not in stack and "tabRoot(" not in stack or "ModeTabBar(" not in stack:
        errs.append(f"{path}: RootView must stack the tab roots and ModeTabBar in a VStack (honest band height)")
    for m in re.finditer(r"\.safeAreaInset\(edge: \.bottom", c):
        sai = block(c[m.start():], ".safeAreaInset(edge: .bottom")
        if sai is not None and "ModeTabBar" in sai:
            errs.append(f"{path}: the bar must not be a bottom safeAreaInset; it is stacked in the VStack")
    if "@State private var shell = AppShellModel(" not in c or ".environment(shell)" not in body:
        errs.append(f"{path}: RootView owns one AppShellModel (@State) and injects it with .environment(shell)")
    if ".ignoresSafeArea(.container, edges: .bottom)" not in body:
        errs.append(f"{path}: RootView must ignore only the bottom container safe area so the band reaches the edge")
    ov = block(body, ".overlay(alignment: .bottom)")
    if ov is None or "ModePickerOverlay" not in ov or "zIndex" not in ov:
        errs.append(f"{path}: the hold picker must be a top-level RootView overlay with a zIndex")
    elif not re.search(r"\bif\s+[^\n{]*(pickerVisible|pickerShown)", ov) or "hold.pickerVisible" not in c:
        errs.append(f"{path}: the hold picker must be inside an `if pickerShown` built from hold.pickerVisible (not in "
                    "the tree at opacity 0), so it does not exist before the hold or after the release")
    if "onPreferenceChange(ModeChipFramesKey" in c:
        errs.append(f"{path}: chip frames come from AppShellModel, not a preference")
    root = block(c, "private func tabRoot")
    if root is None:
        errs.append(f"{path}: tabRoot not found")
    else:
        if "RootTabPresentation.isVisible" not in root:
            errs.append(f"{path}: tabRoot must decide visibility with RootTabPresentation.isVisible")
        if ".offset(x:" not in root or "RootTabPresentation.xOffset" not in root:
            errs.append(f"{path}: an inactive tab root must be parked off screen (.offset(x: RootTabPresentation.xOffset)); "
                        "opacity alone left the Drive root drawn over the other tabs (7540dc0)")
        for needle in (".opacity(", ".allowsHitTesting(", ".accessibilityHidden("):
            if needle not in root:
                errs.append(f"{path}: tabRoot must also use {needle}...) for inactive roots")
        if "AccessibilityID.tabRoot(" not in root:
            errs.append(f"{path}: each tab root needs AccessibilityID.tabRoot(_:) (UI tests scope lists to root.history)")
        if ".accessibilityElement(children:" not in root:
            errs.append(f"{path}: inactive tab roots must use .accessibilityElement(children:) so parked lists leave the tree")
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
        if "AccessibilityID.driveStopButton" not in stop:
            errs.append(f"{path}: Stop needs AccessibilityID.driveStopButton")
    screen = block(c, "private func drivingScreen")
    if screen is None:
        errs.append(f"{path}: drivingScreen not found")
    else:
        sai = block(screen, ".safeAreaInset(edge: .bottom")
        if sai is None or "driveBottomStack" not in sai:
            errs.append(f"{path}: the marker + Stop stack must be a bottom safeAreaInset of the live screen")
    stack = block(c, "private var driveBottomStack")
    if stack is None:
        errs.append(f"{path}: driveBottomStack not found")
    else:
        pos_stop, pos_report = stack.find("stopButton"), stack.find("reportButton")
        if pos_stop < 0 or pos_report < 0:
            errs.append(f"{path}: driveBottomStack must hold reportButton and stopButton")
        elif pos_report > pos_stop:
            errs.append(f"{path}: Drop a marker must come before (left of) Stop")
        if "HStack(" not in stack:
            errs.append(f"{path}: Drop a marker and Stop sit side by side in an HStack (bottom-right corner)")
        if "DriveControlMetrics.cornerInset" not in stack:
            errs.append(f"{path}: the corner buttons use DriveControlMetrics.cornerInset from the map's right edge")
        if ".offset(" in stack or NEG_BOTTOM.search(stack):
            errs.append(f"{path}: no manual offsets or negative padding in the Stop stack")
        if ".background(" in stack:
            errs.append(f"{path}: the Stop stack must have no background: the live map runs full bleed behind it")
    if screen is not None:
        map_block = block(screen, "Map(position:")
        if map_block is None or ".ignoresSafeArea(.container, edges: .bottom)" not in screen \
                or "AccessibilityID.liveMap" not in screen:
            errs.append(f"{path}: the live map must ignore the bottom container safe area (full bleed to the band) and "
                        "carry AccessibilityID.liveMap")
    if screen is not None and ".safeAreaPadding(" in release_only(screen):
        errs.append(f"{path}: no .safeAreaPadding on the live map: it shrank the map's frame (08413a1)")
    if screen is not None and ".contentMargins(" in screen:
        errs.append(f"{path}: no .contentMargins on the live map: the Apple Maps logo and Legal link stay at their "
                    "default bottom-left, beside the corner buttons (build-29 notes)")
    stack_b = block(c, "private var driveBottomStack")
    if stack_b is not None and ".padding(.bottom, CGFloat(DriveControlMetrics.stackSpacing))" not in stack_b \
            and ".padding(.bottom, 8)" not in stack_b:
        errs.append(f"{path}: the corner buttons sit the normal 8 pt (DriveControlMetrics.stackSpacing) above the band")
    if "attributionClearance" in release_only(c) or "attributionBelowStop: true" in c:
        errs.append(f"{path}: do not lift Stop by attributionClearance; the buttons sit in the bottom-right corner")
    if ".tabRootScrollMargin()" not in c:
        errs.append(f"{path}: the idle Drive scroll needs .tabRootScrollMargin()")
    if len(re.findall(r"ignoresSafeArea", c)) != 1:
        errs.append(f"{path}: exactly one ignoresSafeArea (the live map's bottom edge); nothing else may go behind the band")
    if "MarkerDropVisibility.showsButton(session:" not in c:
        errs.append(f"{path}: Drop a marker must be gated by MarkerDropVisibility.showsButton(session:) (route and free drives)")
    report = block(c, "private var reportButton")
    if report is None or "DriveControlMetrics.markerHeight" not in report or "AccessibilityID.dropMarkerButton" not in report:
        errs.append(f"{path}: reportButton must use DriveControlMetrics.markerHeight and AccessibilityID.dropMarkerButton")
    raw_report = block(src, "private var reportButton")
    if raw_report is not None and ('"mappin.and.ellipse"' not in raw_report or "shield" in raw_report):
        errs.append(f"{path}: Drop a marker uses the mappin.and.ellipse symbol (the Markers tab icon), not the shield")
    if ".toolbar(.hidden, for: .navigationBar)" in c or "compactTitle" in c:
        errs.append(f"{path}: Drive uses the same system inline navigation bar as the other tabs, "
                    "not a hidden bar or a compact title row")
    if ".settingsGearToolbar()" not in c or "ghostChrome" not in c:
        errs.append(f"{path}: Drive needs .ghostChrome and .settingsGearToolbar() (same header as the other tabs)")
    if "AccessibilityID.driveHUD" not in c:
        errs.append(f"{path}: the live HUD card needs AccessibilityID.driveHUD so tests can assert it sits below the gear")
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
    if cam is None or "userLocation(followsHeading:" not in cam or "heading: 0" not in cam or "currentDistance" not in cam:
        errs.append(f"{path}: updateLiveCamera must follow the user with a heading-0 fallback for north-up "
                    "and keep the current zoom (not re-set the camera on every fix)")
    # A following userLocation camera jitters every frame. Writing @State from
    # onMapCameraChange(.continuous) without a threshold re-renders the tree and can
    # keep a sheet or full-screen cover from dismissing (aa50628 test14 / test15).
    if screen is not None and "onMapCameraChange(frequency: .continuous)" in screen:
        if "LiveMapCamera.shouldRecordDistance" not in screen:
            errs.append(f"{path}: onMapCameraChange(.continuous) must only record a meaningful zoom change "
                        "(LiveMapCamera.shouldRecordDistance), not write camera state on every tick")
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
        errs.append(f"{path}: the drive detail must not ignore the safe area")
    bar = block(src, "private var idleSegmentsBar")  # raw source: the accessibility labels are strings
    if bar is None or "Edit segments" not in bar or "Make a segment" not in bar:
        errs.append(f"{path}: the Segments header needs the add and edit controls")
    elif "AccessibilityID.driveDetailSegments" not in bar:
        errs.append(f"{path}: the Segments row needs AccessibilityID.driveDetailSegments")
    return errs


def check_editing(path: str, src: str) -> list[str]:
    c = blank(src)
    errs: list[str] = []
    if "ToolbarCircleIcon" not in c:
        errs.append(f"{path}: the edit pencil must use the shared ToolbarCircleIcon (centered 44 pt circle)")
    if "minWidth: 44" in c:
        errs.append(f"{path}: the pencil label must not use frame(minWidth: 44, ...) (it sat off-center)")
    return errs


ALLOWED_BOTTOM_IGNORE = ("ModeTabBar.swift", "Theme.swift", "RootView.swift", "DriveView.swift")
IGNORE = re.compile(r"ignoresSafeArea\s*\(([^)]*)\)")


SCROLL_ROOTS = ("HistoryView.swift", "RoutesView.swift", "PlanView.swift", "MarkersView.swift")


def check_scroll_root(path: str, src: str) -> list[str]:
    """Every scrolling tab root keeps a bottom content margin so its last row clears the tab band."""
    if ".tabRootScrollMargin()" not in blank(src):
        return [f"{path}: scrolling tab roots need .tabRootScrollMargin() so the last row clears the tab band"]
    return []


def check_ignore(path: str, src: str) -> list[str]:
    if path.endswith(ALLOWED_BOTTOM_IGNORE):
        return []
    errs: list[str] = []
    for i, line in enumerate(blank(src).splitlines(), 1):
        m = IGNORE.search(line)
        if m and ("bottom" in m.group(1) or "all" in m.group(1)) and ".background" not in line:
            errs.append(f"{path}:{i}: ignoresSafeArea on the bottom edge hides content behind the tab band")
    return errs


ID_DECL = re.compile(r'static let (\w+) = "([^"]+)"')


def check_ids(ids_src: str, ui_src: str, views: dict[str, str]) -> list[str]:
    """Every AccessibilityID constant is used by a view, and the UI tests' UIID copy has the same strings."""
    errs: list[str] = []
    app_ids = dict(ID_DECL.findall(ids_src))
    if not app_ids:
        return ["GhostLane/Logic/AccessibilityID.swift: no identifiers found"]
    required = {"tabBar", "driveStopButton", "dropMarkerButton", "modeHoldOverlay", "driveStartButton", "liveMap"}
    for name in sorted(required - set(app_ids)):
        errs.append(f"AccessibilityID.{name} is required")
    used = "\n".join(blank(v) for v in views.values())
    for name in app_ids:
        if f"AccessibilityID.{name}" not in used:
            errs.append(f"AccessibilityID.{name} is declared but no view sets it")
    if "AccessibilityID.tab(" not in used:
        errs.append("tab buttons must set AccessibilityID.tab(_:)")
    ui_values = set(ID_DECL.findall(ui_src) and dict(ID_DECL.findall(ui_src)).values())
    for name, value in app_ids.items():
        if value not in ui_values:
            errs.append(f"GhostLaneUITests is missing identifier \"{value}\" (AccessibilityID.{name})")
    if "AccessibilityID.tabRoot(" not in used:
        errs.append("tab roots must set AccessibilityID.tabRoot(_:)")
    for tab in ("history", "plan", "drive", "markers", "routes"):
        if f"tab.{tab}" not in ui_values:
            errs.append(f"GhostLaneUITests is missing identifier \"tab.{tab}\"")
        if f"root.{tab}" not in ui_values:
            errs.append(f"GhostLaneUITests is missing identifier \"root.{tab}\"")
    return errs


def check_ui_tests(ui_src: str) -> list[str]:
    errs: list[str] = []
    for needle, why in (
        ("frame.intersects", "assert Stop / marker frames do not intersect the tab bar"),
        ("isHittable", "assert Stop and the marker are hittable"),
        ("modeHoldOverlay", "assert the hold overlay"),
        (".keepAlways", "keep screenshot attachments"),
        ("pngRepresentation", "write PNG files"),
        ("-uitest-demo", "launch with demo data"),
        ("-uitest-free-drive", "launch a free drive"),
        ("UIID.driveStartButton", "find the idle Start button by identifier"),
        ("navigationBars[title]", "check the selected tab's screen is on screen (showTab)"),
        ("isHittable", "hittable checks"),
        ("isSelected", "assert the selected tab button has the selected trait"),
        ("press(forDuration", "a real press-and-hold"),
        ("thenDragTo", "the hold-and-slide mode switch"),
        ("-uitest-hold-linger-ms", "launch with the DEBUG hold linger"),
        ("UIID.liveMap", "assert the live map runs behind the marker and Stop"),
        ("debugState", "attach the DEBUG state probe to the tab and mode tests"),
        ("links[\"Legal\"]", "check the Apple Maps Legal link sits above Drop a marker"),
        ("HistoryScrolledToTheEnd", "scroll History to the end and check the last row clears the tab bar"),
        ("BarTracksSelectionA", "assert the shipped bar tracks the selection"),
        ("root.history", "scope History list queries to the on-screen root"),
        ("UIID.settingsButton", "open Settings from the gear on Routes"),
        ("-uitest-show-tutorial", "launch with the tutorial forced on"),
        ("UIID.tutorialSkip", "check the tutorial can be skipped"),
        ("frame.midX", "assert the Drive buttons are in the map's bottom-right corner"),
        ("UIID.adBanner", "assert the last History row ends above the banner when one is showing"),
        ("UIID.rootDrive", "scope the Legal link to the on-screen Drive root"),
        ("SettingsFromEveryTab", "open Settings from the gear on every tab and compare the gear positions"),
        ("Speak each lap", "assert Speak each lap is off on a fresh demo launch"),
        ("UIID.driveHUD", "assert the live HUD sits below the Drive gear"),
        ("title bar height", "assert the Drive header matches a toolbar tab"),
        ("01b-drive-header", "screenshot the idle Drive header"),
        ("02d-drive-live-header", "screenshot the live Drive header"),
    ):
        if needle not in ui_src:
            errs.append(f"GhostLaneUITests: {why} ({needle})")
    if "DispatchQueue" in ui_src or "Thread." in ui_src:
        errs.append("GhostLaneUITests: XCUI calls must stay on the main thread (no DispatchQueue / Thread)")
    for shot in ("drive-idle", "drive-header", "free-drive", "drive-live-header", "mode-hold-overlay", "history",
                 "drive-detail-segments", "routes", "plan", "markers", "corner-buttons", "settings", "tutorial-"):
        if shot not in ui_src:
            errs.append(f"GhostLaneUITests: missing screenshot '{shot}'")
    return errs


def workflow_block(yaml_src: str, key: str) -> str | None:
    m = re.search(rf"^  {re.escape(key)}:\s*$", yaml_src, re.M)
    if not m:
        return None
    nxt = re.search(r"^  [A-Za-z0-9_-]+:\s*$", yaml_src[m.end():], re.M)
    return yaml_src[m.start(): m.end() + (nxt.start() if nxt else len(yaml_src))]


def check_workflow(yaml_src: str, script_src: str) -> list[str]:
    errs: list[str] = []
    wf = workflow_block(yaml_src, "ios-ui-screenshots")
    if wf is None:
        return ["codemagic.yaml: workflow ios-ui-screenshots is missing"]
    for needle, why in (("ci/ui_screenshots.sh", "run ci/ui_screenshots.sh"),
                        ("build/screenshots", "PNG artifacts"), (".xcresult", "the .xcresult artifact")):
        if needle not in wf:
            errs.append(f"codemagic.yaml ios-ui-screenshots: {why}")
    for banned in ("app_store_connect", "ios_signing", "publishing", "xcode-project use-profiles"):
        if banned in wf:
            errs.append(f"codemagic.yaml ios-ui-screenshots must not use {banned} (no signing, no publishing)")
    for needle, why in (("CODE_SIGNING_ALLOWED=NO", "build without signing"),
                        ("-only-testing:GhostLaneUITests", "run only the UI tests"),
                        ("pick_simulator.py --six-one", "pick a 6.1-inch iPhone"),
                        ("-resultBundlePath", "keep the .xcresult"),
                        ("TEST_RUNNER_SCREENSHOT_DIR", "pass the PNG folder to the tests")):
        if needle not in script_src:
            errs.append(f"ci/ui_screenshots.sh: {why} ({needle})")
    build = script_src.find("build-for-testing")
    install = script_src.find("simctl install")
    grant = script_src.find("simctl privacy")
    run = script_src.find("test-without-building", max(build, 0) + 1)
    if not (0 <= build < install < grant < run):
        errs.append("ci/ui_screenshots.sh: order must be build-for-testing, simctl install, simctl privacy grant, then "
                    "test-without-building (a grant before the app is installed does nothing)")
    if "grant location " not in script_src or "location-always" in script_src:
        errs.append("ci/ui_screenshots.sh: grant When In Use ('grant location'), never location-always")
    return errs


def check_project(project_yml: str, pbxproj: str, scheme_exists: bool) -> list[str]:
    errs: list[str] = []
    if "GhostLaneUITests:" not in project_yml or "bundle.ui-testing" not in project_yml:
        errs.append("project.yml: GhostLaneUITests (bundle.ui-testing) target is missing")
    if "com.apple.product-type.bundle.ui-testing" not in pbxproj:
        errs.append("GhostLane.xcodeproj: the GhostLaneUITests target is missing (run tools/generate_xcodeproj.py)")
    if not scheme_exists:
        errs.append("GhostLane.xcodeproj: shared scheme GhostLaneUITests.xcscheme is missing")
    return errs


HARNESS = re.compile(r"\b(UITestHarness|UITestLaunch|UITestDemoData)\b")


CHIP_ROW_FILE = "Views/ChipRow.swift"


def check_chip_rows(path: str, src: str) -> list[str]:
    """Every horizontal row uses ChipRow (16 pt content margins, edge-to-edge scrolling, no clipping padding)."""
    if path.endswith(CHIP_ROW_FILE):
        return []
    errs: list[str] = []
    for i, line in enumerate(blank(src).splitlines(), 1):
        if re.search(r"ScrollView\s*\(\s*\.horizontal", line) or re.search(r"ScrollView\s*\(\s*\[\s*\.horizontal", line):
            errs.append(f"{path}:{i}: horizontal rows must use ChipRow ({CHIP_ROW_FILE}), not ScrollView(.horizontal")
    return errs


def check_banner_slot(path: str, src: str) -> list[str]:
    """The banner slot is a full-width anchored adaptive strip stacked in a VStack (real space, not an overlay)."""
    if not path.endswith("AdBannerSlot.swift"):
        return []
    c = blank(src)
    errs: list[str] = []
    modifier = block(c, "func adBanner")
    if modifier is None or "VStack(" not in modifier:
        errs.append(f"{path}: adBanner must stack the slot in a VStack so it takes real space above the tab bar")
    if modifier is not None and "safeAreaInset" in modifier:
        errs.append(f"{path}: adBanner must not use safeAreaInset (it sat over Plan's scroll content)")
    if "currentOrientationAnchoredAdaptiveBanner" not in c:
        errs.append(f"{path}: the banner request and slot height must use currentOrientationAnchoredAdaptiveBanner")
    if "AccessibilityID.adBanner" not in c:
        errs.append(f"{path}: the slot must set AccessibilityID.adBanner")
    if "Theme.background" not in c:
        errs.append(f"{path}: the slot must sit on Theme.background (no black bars beside a narrower creative)")
    return errs


def check_debug_gate(path: str, src: str) -> list[str]:
    """Harness files are wholly #if DEBUG; every other use sits inside an #if DEBUG block."""
    c = blank(src)
    if not HARNESS.search(c):
        return []
    if path.endswith(("UITestHarness.swift", "UITestDemoData.swift")):
        first = next((l.strip() for l in src.splitlines() if l.strip()), "")
        return [] if first == "#if DEBUG" else [f"{path}: the UI-test harness file must be wrapped in #if DEBUG"]
    errs: list[str] = []
    depth_debug: list[bool] = []
    for i, line in enumerate(c.splitlines(), 1):
        t = line.strip()
        if t.startswith("#if"):
            depth_debug.append(t == "#if DEBUG")
            continue
        if t.startswith("#else") and depth_debug:
            depth_debug[-1] = False
            continue
        if t.startswith("#endif") and depth_debug:
            depth_debug.pop()
            continue
        if HARNESS.search(line) and not any(depth_debug):
            errs.append(f"{path}:{i}: UI-test harness use outside #if DEBUG (never ship it in Release)")
    return errs


def check_map_camera_callbacks(path: str, src: str) -> list[str]:
    """Every Map camera callback must name its frequency and, if continuous, go through a throttle."""
    c = blank(src)
    errs: list[str] = []
    if re.search(r"onMapCameraChange\s*\{", c):
        errs.append(f"{path}: onMapCameraChange must set frequency explicitly "
                    "(.continuous with a LiveMapCamera throttle, or .onEnd). "
                    "A bare callback can fire every frame and writing @State from it "
                    "keeps a Settings sheet from dismissing (21cb384, test15 on Markers)")
    if "onMapCameraChange(frequency: .continuous)" in c:
        if "LiveMapCamera.shouldRecordDistance" not in c and "LiveMapCamera.shouldRecordCenter" not in c:
            errs.append(f"{path}: onMapCameraChange(.continuous) must go through a LiveMapCamera "
                        "throttle (shouldRecordDistance or shouldRecordCenter), not write @State "
                        "on every tick")
    return errs


def scan_repo(repo: Path) -> list[str]:
    errs: list[str] = []
    views = {str(p.relative_to(repo)): p.read_text(encoding="utf-8") for p in sorted((repo / VIEWS).rglob("*.swift"))}
    for path, src in views.items():
        if path.endswith("ModeTabBar.swift"):
            errs += check_tabbar(path, src)
        if path.endswith("RootView.swift"):
            errs += check_root(path, src)
        if path.endswith("AdBannerSlot.swift"):
            errs += check_banner_slot(path, src)
        if path.endswith("/DriveView.swift"):
            errs += check_drive_view(path, src)
        if path.endswith("DriveDetailView.swift"):
            errs += check_detail(path, src)
        if path.endswith("DriveEditing.swift"):
            errs += check_editing(path, src)
        if path.endswith(SCROLL_ROOTS):
            errs += check_scroll_root(path, src)
        errs += check_ignore(path, src)
        errs += check_markers_bare_date(path, src)
    for p in sorted((repo / "GhostLane").rglob("*.swift")):
        rel = str(p.relative_to(repo))
        src = p.read_text(encoding="utf-8")
        errs += check_debug_gate(rel, src)
        errs += check_chip_rows(rel, src)
        errs += check_map_camera_callbacks(rel, src)
    if not (repo / "GhostLane" / CHIP_ROW_FILE).exists():
        errs.append(f"GhostLane/{CHIP_ROW_FILE} (the shared horizontal chip row) is missing")
    ui_files = sorted((repo / "GhostLaneUITests").rglob("*.swift"))
    ui_src = "\n".join(p.read_text(encoding="utf-8") for p in ui_files)
    if not ui_files:
        errs.append("GhostLaneUITests/ has no Swift files")
    ids = repo / "GhostLane/Logic/AccessibilityID.swift"
    errs += check_settings_gear(views)
    errs += check_tutorial_presentation(views)
    errs += check_tutorial_identifier_cleared(views)
    errs += check_ids(ids.read_text(encoding="utf-8") if ids.exists() else "", ui_src, views)
    errs += check_ui_tests(ui_src)
    script = repo / "ci/ui_screenshots.sh"
    errs += check_workflow((repo / "codemagic.yaml").read_text(encoding="utf-8"),
                           script.read_text(encoding="utf-8") if script.exists() else "")
    errs += check_project((repo / "project.yml").read_text(encoding="utf-8"),
                          (repo / "GhostLane.xcodeproj/project.pbxproj").read_text(encoding="utf-8"),
                          (repo / "GhostLane.xcodeproj/xcshareddata/xcschemes/GhostLaneUITests.xcscheme").exists())
    return errs


TAB_ROOT_FILES = ("HistoryView.swift", "RoutesView.swift", "PlanView.swift", "MarkersView.swift", "DriveView.swift")


def _match_delimited(src: str, start: int, opener: str, closer: str) -> int:
    """Index of the matching closer at `start` (which must be `opener`), or -1."""
    depth = 0
    i, n = start, len(src)
    while i < n:
        c = src[i]
        if c == '"':
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == '"':
                    break
                i += 1
        elif c == opener:
            depth += 1
        elif c == closer:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def _presentation_contents(src: str) -> list[str]:
    """Bodies of `.sheet` / `.fullScreenCover` trailing closures (the presented content)."""
    bodies: list[str] = []
    for m in re.finditer(r"\.(?:sheet|fullScreenCover)\s*\(", src):
        paren = _match_delimited(src, m.end() - 1, "(", ")")
        if paren < 0:
            continue
        j = paren + 1
        while j < len(src) and src[j] in " \t\r\n":
            j += 1
        if j < len(src) and src[j] == "{":
            end = _match_delimited(src, j, "{", "}")
            if end >= 0:
                bodies.append(src[j:end + 1])
    return bodies


def _structs_reading_app_shell(src: str) -> set[str]:
    names: set[str] = set()
    for part in re.split(r"(?=\bstruct\s+\w+)", src):
        m = re.match(r"struct\s+(\w+)", part)
        if m and re.search(r"@Environment\(\s*AppShellModel\s*\.\s*self\s*\)", part):
            names.add(m.group(1))
    return names


def check_presented_shell_environment(views: dict[str, str]) -> list[str]:
    """A view presented in a sheet or fullScreenCover that reads `@Environment(AppShellModel.self)`
    must receive `.environment(shell)` at the presentation site (SwiftUI does not always inherit
    `@Observable` environment objects into presented content; 37c3bcd crashed on the gear)."""
    errs: list[str] = []
    cleaned = {path: blank(src) for path, src in views.items()}
    readers: dict[str, str] = {}
    for path, c in cleaned.items():
        for name in _structs_reading_app_shell(c):
            readers[name] = path
    if not readers:
        return errs
    for path, c in cleaned.items():
        for body in _presentation_contents(c):
            for name in readers:
                if re.search(rf"\b{re.escape(name)}\s*\(", body) and ".environment(shell)" not in body:
                    errs.append(
                        f"{path}: {name} is presented in a sheet/fullScreenCover and reads "
                        "@Environment(AppShellModel.self); inject .environment(shell) on the presented content"
                    )
    return errs


def check_settings_gear(views: dict[str, str]) -> list[str]:
    """Every tab root shows the ONE shared Settings gear, and ONE sheet (owned by RootView) opens Settings."""
    errs: list[str] = []
    cleaned = {path: blank(src) for path, src in views.items()}
    gear = next((c for path, c in cleaned.items() if path.endswith("SettingsGear.swift")), None)
    if gear is None:
        errs.append("Views/SettingsGear.swift (the shared Settings gear) is missing")
    else:
        if "struct SettingsGearButton" not in gear or "func settingsGearToolbar" not in gear:
            errs.append("SettingsGear.swift: needs SettingsGearButton and the settingsGearToolbar() modifier")
        if "AccessibilityID.settingsButton" not in gear or "showingSettings = true" not in gear:
            errs.append("SettingsGear.swift: the gear needs AccessibilityID.settingsButton and must set shell.showingSettings")
        if ".sheet(" in gear or "SettingsView(" in gear:
            errs.append("SettingsGear.swift: the gear must not present Settings itself; RootView owns the one sheet")
    for name in TAB_ROOT_FILES:
        found = [(path, c) for path, c in cleaned.items() if path.endswith("/" + name) or path == name]
        if not found:
            errs.append(f"{name}: tab root not found for the Settings gear check")
            continue
        path, c = found[0]
        if ".settingsGearToolbar()" not in c:
            errs.append(f"{path}: every tab root needs the shared Settings gear (.settingsGearToolbar()), "
                        "the same spot on every tab")
        if re.search(r"gearshape|\bSettingsView\(|showingSettings\b", c):
            errs.append(f"{path}: no local gear or Settings sheet here; use .settingsGearToolbar() (RootView presents Settings)")
    root = next((c for path, c in cleaned.items() if path.endswith("RootView.swift")), "")
    if not re.search(
        r"\.sheet\(isPresented: \$shell\.showingSettings(?:,\s*onDismiss:\s*\{[^}]*\})?\)\s*\{\s*SettingsView\(\)\s*\.environment\(shell\)",
        root,
    ):
        errs.append("RootView.swift: present the one Settings sheet from $shell.showingSettings and inject .environment(shell)")
    settings = next((c for path, c in cleaned.items() if path.endswith("SettingsView.swift")), "")
    if settings:
        if "showingSettings = false" not in settings:
            errs.append("SettingsView.swift: Done must set shell.showingSettings = false (the sheet binding dismisses)")
        if re.search(r"\bdismiss\s*\(", settings):
            errs.append("SettingsView.swift: Done must only set showingSettings = false; do not also call dismiss()")
    for path, c in cleaned.items():
        if "SettingsView(" in c and not path.endswith(("RootView.swift", "SettingsView.swift")):
            errs.append(f"{path}: only RootView presents SettingsView (one sheet for every tab)")
    errs += check_presented_shell_environment(views)
    return errs


def check_tutorial_presentation(views: dict[str, str]) -> list[str]:
    """RootView owns the one tutorial cover. Settings requests a replay and must not present TutorialView
    (a fullScreenCover nested in the Settings sheet does not reliably dismiss; test14)."""
    errs: list[str] = []
    cleaned = {path: blank(src) for path, src in views.items()}
    for path, c in cleaned.items():
        for body in _presentation_contents(c):
            if re.search(r"\bTutorialView\s*[\({]", body) and not path.endswith("RootView.swift"):
                errs.append(f"{path}: only RootView presents TutorialView "
                            "(a cover nested in the Settings sheet does not reliably dismiss)")
    root = next((c for path, c in cleaned.items() if path.endswith("RootView.swift")), "")
    if root:
        if not re.search(r"\bTutorialView\s*[\({]", root) or not re.search(r"\.fullScreenCover\s*\(", root):
            errs.append("RootView.swift: present the one tutorial as a fullScreenCover")
        if "settingsDidDismiss()" not in root:
            errs.append("RootView.swift: present a Settings replay from the sheet onDismiss (settingsDidDismiss)")
        if "considerLaunch(" not in root:
            errs.append("RootView.swift: start the launch cover through TutorialSession.considerLaunch")
    settings = next((c for path, c in cleaned.items() if path.endswith("SettingsView.swift")), "")
    if settings:
        if re.search(r"\bTutorialView\s*[\({]", settings):
            errs.append("SettingsView.swift: do not present TutorialView; request a replay and let RootView present the cover")
        if "requestTutorialReplay()" not in settings:
            errs.append("SettingsView.swift: Show the tutorial must call requestTutorialReplay() so Skip clears the same flag")
    return errs


def check_markers_bare_date(path: str, src: str) -> list[str]:
    """Views/Markers* must not call Date() in a body or a `let` on the View struct.

    A new Date() on every struct recreate (or in a computed property used by body)
    changes visibility/patterns every pass and can keep a fullScreenCover from
    settling (30348be, test14). Capture now in @State on appear or a coarse timer.
    """
    norm = path.replace("\\", "/")
    if not (norm.endswith("Views/MarkersView.swift") or "/Views/Markers" in norm and norm.endswith(".swift")):
        # Also accept a bare "GhostLane/Views/MarkersView.swift" or a self-test path.
        if not re.search(r"(?:^|/)Views/Markers[^/]*\.swift$", norm):
            return []
    c = blank(src)
    errs: list[str] = []
    if re.search(r"\blet\s+\w+\s*=\s*Date\s*\(\s*\)", c):
        errs.append(f"{path}: do not capture Date() in a let on a Markers view; "
                    "store it in @State on appear or a coarse minute timer")
    for m in re.finditer(r"\bDate\s*\(\s*\)", c):
        if _markers_date_allowed(c, m.start()):
            continue
        line = c.count("\n", 0, m.start()) + 1
        errs.append(f"{path}:{line}: bare Date() in a Markers view must be a @State initializer, "
                    "onAppear, or a coarse timer, not a body or computed property")
    return errs


def _markers_date_allowed(c: str, pos: int) -> bool:
    line_start = c.rfind("\n", 0, pos) + 1
    prev = c.rfind("\n", 0, max(0, line_start - 1)) + 1 if line_start > 0 else 0
    stmt = c[prev:pos]
    if re.search(r"@State\b", stmt):
        return True
    depth = 0
    i = pos - 1
    while i >= 0:
        ch = c[i]
        if ch == "}":
            depth += 1
        elif ch == "{":
            if depth == 0:
                head = c[max(0, i - 80):i]
                if re.search(r"\.onAppear\s*$|\.onReceive\s*\([^)]*\)\s*$", head):
                    return True
                return False
            depth -= 1
        i -= 1
    return False


def check_tutorial_identifier_cleared(views: dict[str, str]) -> list[str]:
    """Skip / Get started must drop AccessibilityID.tutorial immediately so test14's
    exists==false wait does not see a tearing-down cover (30348be, first Skip timed out
    after the screen recording already showed the Drive tab)."""
    src = next((s for path, s in views.items() if path.endswith("TutorialView.swift")), "")
    if not src:
        return []
    c = blank(src)
    if "AccessibilityID.tutorial" not in c:
        return ["TutorialView.swift: the cover must use AccessibilityID.tutorial"]
    # Identifier is cleared when a finished/dismissed flag is true. blank() keeps quotes but
    # empties string contents, so `finished ? "" : AccessibilityID.tutorial` still matches.
    cleared = re.search(
        r"accessibilityIdentifier\(\s*(finished|dismissed)\s*\?\s*\"\"\s*:\s*AccessibilityID\.tutorial\b",
        c,
    ) or re.search(
        r"accessibilityIdentifier\(\s*!\s*(finished|dismissed)\s*\?\s*AccessibilityID\.tutorial\b",
        c,
    )
    if not cleared:
        return ["TutorialView.swift: clear AccessibilityID.tutorial as soon as Skip or Get started runs "
                "(a tearing-down cover that keeps the identifier fails test14)"]
    if not re.search(r"\b(finished|dismissed)\s*=\s*true\b", c):
        return ["TutorialView.swift: set the finished flag in the Skip / Get started action, then call onDone"]
    return []


GOOD_GEAR = """
struct SettingsGearButton: View {
    @Environment(AppShellModel.self) private var shell
    var body: some View {
        Button { shell.showingSettings = true } label: { ToolbarCircleIcon(systemName: "gearshape") }
            .accessibilityIdentifier(AccessibilityID.settingsButton)
    }
}
extension View { func settingsGearToolbar() -> some View { toolbar { ToolbarItem(placement: .topBarLeading) { SettingsGearButton() } } } }
"""

GOOD_GEAR_ROOT = """
struct RootView: View {
    var body: some View {
        VStack { }
            .sheet(isPresented: $shell.showingSettings) {
                SettingsView()
                    .environment(shell)
            }
    }
}
"""

GOOD_SETTINGS = """
struct SettingsView: View {
    @Environment(AppShellModel.self) private var shell
    var body: some View {
        NavigationStack {
            List { }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { shell.showingSettings = false }
                    }
                }
        }
    }
}
"""

GOOD_DRIVE = """
struct DriveView: View {
    private var showsReportButton: Bool { MarkerDropVisibility.showsButton(session: coordinator.active, tab: rootTab) }
    var body: some View {
        content.ghostChrome(title: "Drive").settingsGearToolbar()
    }
    private func drivingScreen(_ s: Int) -> some View {
        ZStack { Map(position: $cam) { }
            .accessibilityIdentifier(AccessibilityID.liveMap)
            .onMapCameraChange(frequency: .continuous) { context in
                if LiveMapCamera.shouldRecordDistance(previous: lastCameraDistance, new: context.camera.distance) {
                    lastCameraDistance = context.camera.distance
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            VStack { liveStats }
            .accessibilityIdentifier(AccessibilityID.driveHUD) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            driveBottomStack
        }
    }
    private var idleScroll: some View { ScrollView { }.tabRootScrollMargin() }
    private var driveBottomStack: some View {
        HStack(spacing: 8) {
            if showsReportButton { reportButton }
            stopButton
        }
        .padding(.trailing, CGFloat(DriveControlMetrics.cornerInset))
        .padding(.bottom, 8)
    }
    private var stopButton: some View {
        Button { } label: { Text("Stop").frame(height: CGFloat(DriveControlMetrics.stopHeight)) }
            .accessibilityIdentifier(AccessibilityID.driveStopButton)
    }
    private var reportButton: some View {
        Button { } label: { Image(systemName: "mappin.and.ellipse").frame(height: CGFloat(DriveControlMetrics.markerHeight)) }
            .accessibilityIdentifier(AccessibilityID.dropMarkerButton)
    }
    private var orientationButton: some View { Button { } label: { Image().mapRoundButtonChrome() } }
    private var discardMenu: some View { Menu { } label: { Image().mapRoundButtonChrome() } }
    private func updateLiveCamera() {
        let choice = LiveMapCamera.choose(mapOrientation, currentDistance: lastCameraDistance)
        switch choice {
        case .followUser: cam = .userLocation(followsHeading: false, fallback: .camera(MapCamera(heading: 0)))
        case .north(let c, let d): cam = MapCamera(heading: 0)
        }
    }
}
"""

GOOD_BAR = """
enum ModeTabBarMetrics { static let sideMargin = CGFloat(DriveControlMetrics.sideMargin)
  static var bottomPadding: CGFloat { CGFloat(TabBarPlacement.bandBottomPadding(safeAreaBottom: 0)) } }
struct ModeTabBar: View {
    @Environment(AppShellModel.self) private var shell
    private func holdEvent(_ e: TabHoldMachine.Event) { if let m = shell.handleHold(e) { shell.selectMode(m) } }
    var body: some View { pill.padding(.bottom, ModeTabBarMetrics.bottomPadding)
        .background(Theme.background.ignoresSafeArea(edges: .bottom)) }
    private var pill: some View { HStack { }.accessibilityIdentifier(AccessibilityID.tabBar) }
    private func tabButton() -> some View {
        let selected = TabBarHighlight.isHighlighted(item, selected: shell.tab)
        return Button { shell.selectTab(item) }.accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
struct ModePickerOverlay: View {
    var body: some View { HStack { chip.background(GeometryReader { p in Color.clear.onAppear {
        shell.reportChipFrame(chip, p.frame(in: .named(ModeTabBar.space))) } }) }
        .accessibilityIdentifier(AccessibilityID.modeHoldOverlay) }
}
"""

GOOD_ROOT = """
struct RootView: View {
    @State private var shell = AppShellModel(modeRaw: "")
    private var pickerShown: Bool { shell.hold.pickerVisible || forcePickerVisible || lingerPicker }
    var body: some View {
        VStack(spacing: 0) {
            ZStack { tabRoot(.history) { A() } }
            ModeTabBar()
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if pickerShown {
                    ModePickerOverlay(hold: hold).zIndex(100)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(shell)
    }
    private func tabRoot<Content: View>(_ item: RootTab, @ViewBuilder content: () -> Content) -> some View {
        let active = RootTabPresentation.isVisible(item, selected: tab)
        return content()
            .opacity(active ? 1 : 0)
            .offset(x: CGFloat(RootTabPresentation.xOffset(for: item, selected: tab)))
            .zIndex(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityElement(children: active ? .contain : .ignore)
            .accessibilityIdentifier(AccessibilityID.tabRoot(item))
            .accessibilityHidden(!active)
    }
}
"""

GOOD_WF = """workflows:
  simulator-build:
    name: x
  ios-ui-screenshots:
    name: iOS UI screenshots
    scripts:
      - script: ./ci/ui_screenshots.sh
    artifacts:
      - build/screenshots/**/*.png
      - build/UITestResults.xcresult
  testflight:
    integrations:
      app_store_connect: key
"""
GOOD_SCRIPT = ("pick_simulator.py --six-one\nxcodebuild CODE_SIGNING_ALLOWED=NO build-for-testing\n"
               "xcrun simctl install U app\nxcrun simctl privacy U grant location com.x\n"
               "TEST_RUNNER_SCREENSHOT_DIR=x xcodebuild -resultBundlePath r -only-testing:GhostLaneUITests "
               "test-without-building\n")


GOOD_BANNER = """
extension View {
    func adBanner(_ screen: AdScreen, height: Binding<CGFloat>? = nil) -> some View {
        VStack(spacing: 0) {
            self
            AdBannerSlot(screen: screen, reportedHeight: height)
        }
    }
}
struct AdBannerSlot: View {
    var body: some View {
        BannerContainer()
            .frame(height: currentOrientationAnchoredAdaptiveBanner(width: width).size.height)
            .background(Theme.background)
            .accessibilityIdentifier(AccessibilityID.adBanner)
    }
}
"""


def self_test() -> int:
    fails: list[str] = []

    def expect(label: str, got: list[str], needle: str | None) -> None:
        if needle is None and got:
            fails.append(f"{label}: unexpected {got}")
        elif needle is not None and not any(needle in e for e in got):
            fails.append(f"{label}: expected '{needle}' in {got}")

    expect("good drive", check_drive_view("DriveView.swift", GOOD_DRIVE), None)
    expect("big stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "frame(height: CGFloat(DriveControlMetrics.stopHeight))", "frame(minHeight: 72)")), "stopHeight")
    expect("prominent stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".accessibilityIdentifier(AccessibilityID.driveStopButton)",
        ".accessibilityIdentifier(AccessibilityID.driveStopButton).buttonStyle(.borderedProminent)")), "borderedProminent")
    expect("corner without inset", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".padding(.trailing, CGFloat(DriveControlMetrics.cornerInset))", ".padding(.trailing, 16)")), "cornerInset")
    expect("buttons stacked", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "HStack(spacing: 8) {\n            if showsReportButton", "VStack(spacing: 8) {\n            if showsReportButton")),
        "side by side")
    expect("shield marker", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        '"mappin.and.ellipse"', '"shield.lefthalf.filled"')), "mappin.and.ellipse")
    expect("stack not an inset", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".safeAreaInset(edge: .bottom, spacing: 0) {\n            driveBottomStack\n        }",
        ".overlay(alignment: .bottom) {\n            driveBottomStack\n        }")), "safeAreaInset")
    expect("stack offset", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".padding(.trailing, CGFloat(DriveControlMetrics.cornerInset))\n",
        ".padding(.trailing, CGFloat(DriveControlMetrics.cornerInset))\n        .offset(y: -90)\n")), "offsets")
    expect("marker below stop", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "if showsReportButton { reportButton }\n            stopButton",
        "stopButton\n            if showsReportButton { reportButton }")), "left of) Stop")
    expect("old marker gate", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "MarkerDropVisibility.showsButton(session: coordinator.active, tab: rootTab)",
        "MarkerDropVisibility.showsButton(sessionActive: true, allowsMarkers: m, tab: rootTab)")), "showsButton(session:")
    expect("no stop id", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".accessibilityIdentifier(AccessibilityID.driveStopButton)", "")), "driveStopButton")
    expect("bare map button", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "private var orientationButton: some View { Button { } label: { Image().mapRoundButtonChrome() } }",
        "private var orientationButton: some View { Button { } label: { Image() } }")), "orientationButton")
    expect("literal stroke", check_drive_view("DriveView.swift", GOOD_DRIVE + "\nx.stroke(Theme.cardStroke, lineWidth: 1)\n"),
           "cardStrokeWidth")
    expect("stroke in comment ignored",
           check_drive_view("DriveView.swift", GOOD_DRIVE + "\n// stroke(Theme.cardStroke, lineWidth: 1)\n"), None)
    expect("no north camera", check_drive_view("DriveView.swift", GOOD_DRIVE.replace("heading: 0", "heading: h")), "north-up")
    expect("continuous camera writes every tick", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "if LiveMapCamera.shouldRecordDistance(previous: lastCameraDistance, new: context.camera.distance) {",
        "if true {")), "shouldRecordDistance")

    expect("good bar", check_tabbar("ModeTabBar.swift", GOOD_BAR), None)
    expect("negative padding", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        "pill.padding(.bottom, ModeTabBarMetrics.bottomPadding)",
        "pill.padding(.bottom, ModeTabBarMetrics.bottomPadding).padding(.bottom, -16)")), "negative")
    expect("old placement", check_tabbar("ModeTabBar.swift", GOOD_BAR + "\nlet x = TabBarPlacement.bottomPadding(safeAreaBottom: 34)\n"),
           "bandBottomPadding")
    expect("picker in band", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        ".background(Theme.background.ignoresSafeArea(edges: .bottom)) }",
        ".background(Theme.background.ignoresSafeArea(edges: .bottom)).overlay { ModePickerOverlay() } }")), "inside the band")
    expect("overlay hides by opacity", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        "        .accessibilityIdentifier(AccessibilityID.modeHoldOverlay)",
        "        .opacity(visible ? 1 : 0).accessibilityIdentifier(AccessibilityID.modeHoldOverlay)")), "opacity")
    expect("bar margin literal", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        "CGFloat(DriveControlMetrics.sideMargin)", "24")), "sideMargin")

    expect("good root", check_root("RootView.swift", GOOD_ROOT), None)
    expect("inset bar", check_root("RootView.swift", GOOD_ROOT.replace(
        "VStack(spacing: 0) {\n            ZStack { tabRoot(.history) { A() } }\n            ModeTabBar()\n        }",
        "ZStack { tabs }\n        .safeAreaInset(edge: .bottom) { ModeTabBar() }")), "VStack")
    expect("picker without zIndex", check_root("RootView.swift", GOOD_ROOT.replace(".zIndex(100)", "")), "zIndex")
    expect("picker always in tree", check_root("RootView.swift", GOOD_ROOT.replace(
        "if pickerShown {", "do {")), "pickerVisible")
    expect("tab root not parked", check_root("RootView.swift", GOOD_ROOT.replace(
        ".offset(x: CGFloat(RootTabPresentation.xOffset(for: item, selected: tab)))", "")), "off screen")
    expect("tab root plain equality", check_root("RootView.swift", GOOD_ROOT.replace(
        "RootTabPresentation.isVisible(item, selected: tab)", "tab == item")), "isVisible")
    expect("tab root no identifier", check_root("RootView.swift", GOOD_ROOT.replace(
        ".accessibilityIdentifier(AccessibilityID.tabRoot(item))", "")), "tabRoot")
    expect("tab root no hit testing", check_root("RootView.swift", GOOD_ROOT.replace(".allowsHitTesting(active)", "")),
           "allowsHitTesting")
    expect("no edge ignore", check_root("RootView.swift", GOOD_ROOT.replace(
        ".ignoresSafeArea(.container, edges: .bottom)", "")), "container safe area")

    good_detail = """
struct DriveDetailView {
    var body: some View {
        GeometryReader { geo in ScrollView { content }.contentMargins(.bottom, 12, for: .scrollContent) }
    }
    private var idleSegmentsBar: some View { HStack { Button {} label: { Text("x") }.accessibilityLabel("Edit segments")
        .accessibilityIdentifier(AccessibilityID.driveDetailSegments)
        Button {} label: { Text("y") }.accessibilityLabel("Make a segment") } }
}
"""
    expect("good detail", check_detail("DriveDetailView.swift", good_detail), None)
    expect("fixed detail", check_detail("DriveDetailView.swift", good_detail.replace("ScrollView { content }", "VStack { content }")),
           "must scroll")
    expect("no margin", check_detail("DriveDetailView.swift", good_detail.replace(
        ".contentMargins(.bottom, 12, for: .scrollContent)", "")), "contentMargins")
    expect("no edit control", check_detail("DriveDetailView.swift", good_detail.replace("Edit segments", "Segs")), "add and edit")

    expect("good pencil", check_editing("DriveEditing.swift", 'ToolbarCircleIcon(systemName: "x")'), None)
    expect("old pencil", check_editing("DriveEditing.swift", "Image().frame(minWidth: 44, minHeight: 44)"), "ToolbarCircleIcon")

    expect("bottom ignore", check_ignore("Views/PlanView.swift", "x.ignoresSafeArea(edges: .bottom)"), "bottom edge")
    expect("background ignore ok", check_ignore("Views/PlanView.swift", "x.background(Theme.background.ignoresSafeArea())"), None)
    expect("root ignore allowed", check_ignore("Views/RootView.swift", "x.ignoresSafeArea(.container, edges: .bottom)"), None)

    ids = ('enum AccessibilityID {\n static let tabBar = "tabBar"\n static let driveStopButton = "driveStopButton"\n'
           ' static let dropMarkerButton = "dropMarkerButton"\n static let modeHoldOverlay = "modeHoldOverlay"\n'
           ' static let driveStartButton = "driveStartButton"\n static let liveMap = "liveMap"\n}')
    ui = ('enum UIID {\n static let tabBar = "tabBar"\n static let driveStopButton = "driveStopButton"\n'
          ' static let dropMarkerButton = "dropMarkerButton"\n static let modeHoldOverlay = "modeHoldOverlay"\n'
          ' static let driveStartButton = "driveStartButton"\n static let liveMap = "liveMap"\n static let a = "tab.history"\n static let b = "tab.plan"\n static let c = "tab.drive"\n'
          ' static let d = "tab.markers"\n static let e = "tab.routes"\n'
          ' static let rh = "root.history"\n static let rp = "root.plan"\n static let rd = "root.drive"\n'
          ' static let rm = "root.markers"\n static let rr = "root.routes"\n}')
    views = {"V.swift": "AccessibilityID.tabBar AccessibilityID.driveStopButton AccessibilityID.dropMarkerButton "
                        "AccessibilityID.modeHoldOverlay AccessibilityID.tab(item) AccessibilityID.driveStartButton "
                        "AccessibilityID.liveMap AccessibilityID.tabRoot(item)"}
    expect("good ids", check_ids(ids, ui, views), None)
    expect("unused id", check_ids(ids, ui, {"V.swift": views["V.swift"].replace("AccessibilityID.dropMarkerButton", "")}),
           "dropMarkerButton is declared but no view sets it")
    expect("ui drift", check_ids(ids, ui.replace('"modeHoldOverlay"', '"modeOverlay"'), views), "missing identifier \"modeHoldOverlay\"")
    expect("missing tab id", check_ids(ids, ui.replace('"tab.plan"', '"tab.planner"'), views), "tab.plan")

    expect("good workflow", check_workflow(GOOD_WF, GOOD_SCRIPT), None)
    expect("no workflow", check_workflow(GOOD_WF.replace("ios-ui-screenshots", "ui"), GOOD_SCRIPT), "missing")
    expect("signed workflow", check_workflow(GOOD_WF.replace("    name: iOS UI screenshots\n",
                                                             "    name: iOS UI screenshots\n    integrations:\n      app_store_connect: k\n"),
                                             GOOD_SCRIPT), "app_store_connect")
    expect("no png artifacts", check_workflow(GOOD_WF.replace("      - build/screenshots/**/*.png\n", ""), GOOD_SCRIPT), "PNG")
    expect("signing on", check_workflow(GOOD_WF, GOOD_SCRIPT.replace("CODE_SIGNING_ALLOWED=NO", "")), "without signing")
    expect("grant before install", check_workflow(GOOD_WF, GOOD_SCRIPT.replace(
        "xcrun simctl install U app\nxcrun simctl privacy U grant location com.x\n",
        "xcrun simctl privacy U grant location com.x\nxcrun simctl install U app\n")), "order must be")
    expect("always location", check_workflow(GOOD_WF, GOOD_SCRIPT.replace("grant location com.x", "grant location-always com.x")),
           "never location-always")
    expect("all tests", check_workflow(GOOD_WF, GOOD_SCRIPT.replace("-only-testing:GhostLaneUITests", "")), "only the UI tests")

    expect("good project", check_project("GhostLaneUITests:\n  type: bundle.ui-testing\n",
                                         "productType = com.apple.product-type.bundle.ui-testing;", True), None)
    expect("no ui target", check_project("x", "y", True), "project.yml")
    expect("no scheme", check_project("GhostLaneUITests:\n  type: bundle.ui-testing\n",
                                      "com.apple.product-type.bundle.ui-testing", False), "scheme")

    expect("chip row file", check_chip_rows("GhostLane/Views/ChipRow.swift",
                                            "ScrollView(.horizontal, showsIndicators: false) { }"), None)
    expect("chip row used", check_chip_rows("GhostLane/Views/MarkersView.swift", "ChipRow { Text(\"a\") }"), None)
    expect("ad-hoc horizontal row", check_chip_rows("GhostLane/Views/MarkersView.swift",
                                                    "ScrollView(.horizontal, showsIndicators: false) { HStack { } }"),
           "must use ChipRow")
    expect("ad-hoc row in array form", check_chip_rows("GhostLane/Views/PlanView.swift", "ScrollView( [.horizontal]) { }"),
           "must use ChipRow")
    expect("horizontal row in a comment", check_chip_rows("GhostLane/Views/PlanView.swift",
                                                          "// ScrollView(.horizontal) was here\nChipRow { }"), None)
    expect("banner slot good", check_banner_slot("GhostLane/Views/AdBannerSlot.swift", GOOD_BANNER), None)
    expect("banner as inset", check_banner_slot("GhostLane/Views/AdBannerSlot.swift", GOOD_BANNER.replace(
        "VStack(spacing: 0) {", "safeAreaInset(edge: .bottom, spacing: 0) {")), "safeAreaInset")
    expect("banner no adaptive size", check_banner_slot("GhostLane/Views/AdBannerSlot.swift", GOOD_BANNER.replace(
        "currentOrientationAnchoredAdaptiveBanner(width: width).size.height", "100")),
           "currentOrientationAnchoredAdaptiveBanner")
    expect("banner no id", check_banner_slot("GhostLane/Views/AdBannerSlot.swift", GOOD_BANNER.replace(
        ".accessibilityIdentifier(AccessibilityID.adBanner)", "")), "adBanner")
    expect("banner other file", check_banner_slot("GhostLane/Views/PlanView.swift",
                                                  "safeAreaInset(edge: .bottom) { AdBannerSlot() }"), None)

    expect("gated use", check_debug_gate("Views/RootView.swift",
                                         "#if DEBUG\nUITestHarness.start()\n#endif\n"), None)
    expect("ungated use", check_debug_gate("Views/RootView.swift", "UITestHarness.start()\n"), "outside #if DEBUG")
    expect("else branch", check_debug_gate("Views/RootView.swift",
                                           "#if DEBUG\nlet a = 1\n#else\nUITestLaunch.isUITest\n#endif\n"), "outside #if DEBUG")
    expect("harness file gated", check_debug_gate("Services/UITestHarness.swift",
                                                  "#if DEBUG\nenum UITestHarness {}\n#endif\n"), None)
    expect("harness file ungated", check_debug_gate("Services/UITestHarness.swift",
                                                    "import Foundation\nenum UITestHarness {}\n"), "wrapped")

    gear_views = {
        "GhostLane/Views/SettingsGear.swift": GOOD_GEAR,
        "GhostLane/Views/HistoryView.swift": "struct HistoryView { var body: some View { List {}.settingsGearToolbar() } }",
        "GhostLane/Views/RoutesView.swift": "struct RoutesView { var body: some View { List {}.settingsGearToolbar() } }",
        "GhostLane/Views/PlanView.swift": "struct PlanView { var body: some View { List {}.settingsGearToolbar() } }",
        "GhostLane/Views/MarkersView.swift": "struct MarkersView { var body: some View { List {}.settingsGearToolbar() } }",
        "GhostLane/Views/DriveView.swift": GOOD_DRIVE,
        "GhostLane/Views/RootView.swift": GOOD_GEAR_ROOT,
        "GhostLane/Views/SettingsView.swift": GOOD_SETTINGS,
    }
    expect("gear good", check_settings_gear(gear_views), None)
    expect("gear sheet missing environment", check_settings_gear({**gear_views, "GhostLane/Views/RootView.swift": """
struct RootView: View {
    var body: some View {
        VStack { }
            .sheet(isPresented: $shell.showingSettings) {
                SettingsView()
            }
    }
}
"""}), "inject .environment(shell)")
    expect("gear root bindable leftover", check_settings_gear({**gear_views, "GhostLane/Views/RootView.swift": """
struct RootView: View {
    var body: some View {
        VStack { }
            .sheet(isPresented: Bindable(shell).showingSettings) {
                SettingsView()
                    .environment(shell)
            }
    }
}
"""}), "$shell.showingSettings")
    expect("settings still dismisses", check_settings_gear({**gear_views, "GhostLane/Views/SettingsView.swift":
           GOOD_SETTINGS.replace("shell.showingSettings = false",
                                 "shell.showingSettings = false; dismiss()")}),
           "do not also call dismiss()")
    expect("settings missing flag write", check_settings_gear({**gear_views, "GhostLane/Views/SettingsView.swift":
           GOOD_SETTINGS.replace("shell.showingSettings = false", "showingTutorial = false")}),
           "showingSettings = false")
    expect("gear missing on a tab", check_settings_gear({**gear_views, "GhostLane/Views/PlanView.swift":
           "struct PlanView { var body: some View { List {} } }"}), "PlanView.swift: every tab root needs the shared Settings gear")
    expect("gear local on a tab", check_settings_gear({**gear_views, "GhostLane/Views/RoutesView.swift":
           "struct RoutesView { @State var showingSettings = false; var body: some View { List {}.settingsGearToolbar() } }"}),
           "no local gear")
    expect("gear missing on drive", check_settings_gear({**gear_views, "GhostLane/Views/DriveView.swift":
           GOOD_DRIVE.replace(".settingsGearToolbar()", "")}),
           "DriveView.swift: every tab root needs the shared Settings gear")
    expect("drive hides bar", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
           ".settingsGearToolbar()", ".toolbar(.hidden, for: .navigationBar)")),
           "same system inline navigation bar")
    expect("drive missing hud", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
           "AccessibilityID.driveHUD", "AccessibilityID.liveMap")), "driveHUD")
    expect("gear second sheet", check_settings_gear({**gear_views, "GhostLane/Views/PlanView.swift":
           "struct PlanView { var body: some View { List {}.settingsGearToolbar().sheet(isPresented: $x) { SettingsView() } } }"}),
           "only RootView presents SettingsView")
    expect("gear root no sheet", check_settings_gear({**gear_views, "GhostLane/Views/RootView.swift": "struct RootView {}"}),
           "one Settings sheet")
    expect("gear presents itself", check_settings_gear({**gear_views, "GhostLane/Views/SettingsGear.swift":
           GOOD_GEAR + "\nx.sheet(isPresented: $y) { SettingsView() }\n"}), "must not present Settings itself")
    expect("gear file missing", check_settings_gear({k: v for k, v in gear_views.items() if "SettingsGear" not in k}), "is missing")

    good_tutorial = {
        "GhostLane/Views/RootView.swift": """
        .onAppear { shell.considerLaunch(shouldShow: true) }
        .fullScreenCover(isPresented: tutorialShown) { TutorialView { tutorialShown.wrappedValue = false } }
        .sheet(isPresented: $shell.showingSettings, onDismiss: { shell.settingsDidDismiss() }) { SettingsView().environment(shell) }
        """,
        "GhostLane/Views/SettingsView.swift": """
        Button { shell.requestTutorialReplay() } label: { Text("Show the tutorial") }
        """,
    }
    expect("tutorial presentation good", check_tutorial_presentation(good_tutorial), None)
    expect("tutorial presented from Settings", check_tutorial_presentation({**good_tutorial, "GhostLane/Views/SettingsView.swift": """
        .fullScreenCover(isPresented: $showingTutorial) { TutorialView { showingTutorial = false } }
        Button { showingTutorial = true } label: { Text("Show the tutorial") }
        """}), "only RootView presents TutorialView")
    expect("tutorial Settings still presents itself", check_tutorial_presentation({**good_tutorial, "GhostLane/Views/SettingsView.swift": """
        Button { showingTutorial = true } label: { Text("Show the tutorial") }
        """}), "requestTutorialReplay")
    expect("tutorial root missing dismiss hook", check_tutorial_presentation({**good_tutorial, "GhostLane/Views/RootView.swift": """
        .onAppear { shell.considerLaunch(shouldShow: true) }
        .fullScreenCover(isPresented: tutorialShown) { TutorialView { tutorialShown.wrappedValue = false } }
        .sheet(isPresented: $shell.showingSettings) { SettingsView().environment(shell) }
        """}), "settingsDidDismiss")

    good_tutorial_view = {
        **good_tutorial,
        "GhostLane/Views/TutorialView.swift": """
        @State private var finished = false
        private func finish() { finished = true; onDone() }
        Button { finish() } label: { Text("Skip") }
        Button { if isLast { finish() } else { page += 1 } } label: { Text(isLast ? "Get started" : "Next") }
        .accessibilityIdentifier(finished ? "" : AccessibilityID.tutorial)
        """,
    }
    expect("tutorial identifier cleared on finish", check_tutorial_identifier_cleared(good_tutorial_view), None)
    expect("tutorial identifier missing", check_tutorial_identifier_cleared({
        **good_tutorial, "GhostLane/Views/TutorialView.swift": "struct TutorialView: View { var body: some View { Text(\"Hi\") } }"
    }), "must use AccessibilityID.tutorial")
    expect("tutorial identifier not cleared", check_tutorial_identifier_cleared({
        **good_tutorial, "GhostLane/Views/TutorialView.swift": """
        Button { onDone() } label: { Text("Skip") }
        .accessibilityIdentifier(AccessibilityID.tutorial)
        """
    }), "clear AccessibilityID.tutorial")
    expect("tutorial finished flag never set", check_tutorial_identifier_cleared({
        **good_tutorial, "GhostLane/Views/TutorialView.swift": """
        @State private var finished = false
        Button { onDone() } label: { Text("Skip") }
        .accessibilityIdentifier(finished ? "" : AccessibilityID.tutorial)
        """
    }), "set the finished flag")

    expect("markers Date on appear is allowed", check_markers_bare_date(
        "GhostLane/Views/MarkersView.swift",
        "@State private var now = Date()\n"
        ".onAppear { refreshCatalog(at: Date()) }\n"
        ".onReceive(clock) { refreshCatalog(at: $0) }\n"
    ), None)
    expect("markers let now Date is banned", check_markers_bare_date(
        "GhostLane/Views/MarkersView.swift",
        "private let now = Date()\n"
        "private var patterns: [SightingPattern] { analyzer.patterns(for: rows, now: now) }\n"
    ), "let on a Markers view")
    expect("markers Date in computed property is banned", check_markers_bare_date(
        "GhostLane/Views/MarkersView.swift",
        "private var patterns: [SightingPattern] { analyzer.patterns(for: rows, now: Date()) }\n"
    ), "bare Date()")
    expect("markers Date check ignores other views", check_markers_bare_date(
        "GhostLane/Views/PlanView.swift",
        "private let now = Date()\n"
    ), None)

    expect("ui tests complete", check_ui_tests(
        "frame.intersects isHittable modeHoldOverlay .keepAlways pngRepresentation -uitest-demo -uitest-free-drive "
        "UIID.driveStartButton navigationBars[title] isSelected press(forDuration thenDragTo "
        "-uitest-hold-linger-ms UIID.liveMap debugState links[\"Legal\"] HistoryScrolledToTheEnd BarTracksSelectionA root.history "
        "UIID.settingsButton -uitest-show-tutorial UIID.tutorialSkip frame.midX UIID.adBanner UIID.rootDrive SettingsFromEveryTab Speak each lap UIID.driveHUD title bar height 01b-drive-header 02d-drive-live-header "
        "drive-idle drive-header free-drive drive-live-header mode-hold-overlay history drive-detail-segments routes plan markers corner-buttons settings "
        "tutorial-"), None)
    expect("ui tests no frame check", check_ui_tests("isHittable modeHoldOverlay"), "intersect")
    ui_ok = ("frame.intersects isHittable modeHoldOverlay .keepAlways pngRepresentation -uitest-demo -uitest-free-drive "
             "UIID.driveStartButton navigationBars[title] isSelected press(forDuration thenDragTo "
             "-uitest-hold-linger-ms UIID.liveMap debugState links[\"Legal\"] HistoryScrolledToTheEnd BarTracksSelectionA root.history "
             "UIID.settingsButton -uitest-show-tutorial UIID.tutorialSkip frame.midX UIID.adBanner UIID.rootDrive SettingsFromEveryTab Speak each lap UIID.driveHUD title bar height 01b-drive-header 02d-drive-live-header "
             "drive-idle drive-header free-drive drive-live-header mode-hold-overlay history drive-detail-segments routes plan markers corner-buttons settings tutorial-")
    expect("ui tests background thread", check_ui_tests(ui_ok + " DispatchQueue.global().async { }"), "main thread")
    expect("ui tests no selected assert", check_ui_tests(ui_ok.replace("isSelected", "")), "selected trait")

    # The pill: highlight source, no matched-geometry animation, a map behind the controls, no background on the stack.
    expect("matched geometry", check_tabbar("ModeTabBar.swift", GOOD_BAR + "\nx.matchedGeometryEffect(id: 1, in: ns)\n"),
           "matchedGeometryEffect")
    expect("bar binding", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        "@Environment(AppShellModel.self) private var shell", "@Binding var tab: RootTab")), "AppShellModel")
    expect("bar keeps frames", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(
        "@Environment(AppShellModel.self) private var shell",
        "@Environment(AppShellModel.self) private var shell\n    var chipFrames: [AppMode: CGRect]")), "chip frames")
    expect("bar bypasses model", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace("shell.selectTab(item)", "tab = item")),
           "selectTab")
    expect("chip preference", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace("shell.reportChipFrame(", "x(")),
           "reportChipFrame")
    expect("root no model", check_root("RootView.swift", GOOD_ROOT.replace(".environment(shell)", "")), "AppShellModel")
    expect("root inset bar", check_root("RootView.swift", GOOD_ROOT.replace(
        "        .ignoresSafeArea(.container, edges: .bottom)\n        .environment(shell)",
        "        .safeAreaInset(edge: .bottom) { ModeTabBar() }\n        .ignoresSafeArea(.container, edges: .bottom)\n"
        "        .environment(shell)")), "safeAreaInset")
    expect("root debug inset forbidden", check_root("RootView.swift", GOOD_ROOT.replace(
        "        .ignoresSafeArea(.container, edges: .bottom)\n        .environment(shell)",
        "        #if DEBUG\n        .safeAreaInset(edge: .bottom) { ModeTabBar() }\n        #endif\n"
        "        .ignoresSafeArea(.container, edges: .bottom)\n        .environment(shell)")), "safeAreaInset")
    expect("map padding shrinks", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".ignoresSafeArea(.container, edges: .bottom)\n            VStack { liveStats }",
        ".safeAreaPadding(.bottom, 140)\n            .ignoresSafeArea(.container, edges: .bottom)\n            VStack { liveStats }")), "shrank")
    expect("map content margins", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".ignoresSafeArea(.container, edges: .bottom)\n            VStack { liveStats }",
        ".contentMargins(.bottom, 140, for: .automatic)\n            .ignoresSafeArea(.container, edges: .bottom)\n            VStack { liveStats }")),
        "no .contentMargins")
    expect("stop lifted for attribution", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".padding(.bottom, 8)",
        ".padding(.bottom, CGFloat(DriveControlMetrics.attributionClearance))")), "attributionClearance")
    expect("idle drive no margin", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(".tabRootScrollMargin()", "")),
           "tabRootScrollMargin")
    expect("scroll root margin", check_scroll_root("HistoryView.swift", "List { }.ghostList().tabRootScrollMargin()"), None)
    expect("scroll root no margin", check_scroll_root("HistoryView.swift", "List { }.ghostList()"), "clears the tab band")
    expect("highlight bypasses mapping", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace("TabBarHighlight.isHighlighted", "isEq")),
           "TabBarHighlight")
    expect("no selected trait", check_tabbar("ModeTabBar.swift", GOOD_BAR.replace(".isSelected", ".isHeader")), ".isSelected")
    expect("stack has background", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        "        .padding(.bottom, 8)\n    }",
        "        .padding(.bottom, 8)\n        .background(Theme.background)\n    }")),
           "no background")
    expect("map not full bleed", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".ignoresSafeArea(.container, edges: .bottom)", "")), "full bleed")
    expect("map without id", check_drive_view("DriveView.swift", GOOD_DRIVE.replace(
        ".accessibilityIdentifier(AccessibilityID.liveMap)", "")), "liveMap")
    expect("second ignore", check_drive_view("DriveView.swift", GOOD_DRIVE + "\nx.ignoresSafeArea()\n"), "exactly one ignoresSafeArea")
    expect("picker ignores the hold", check_root("RootView.swift", GOOD_ROOT.replace(
        "hold.pickerVisible || ", "")), "pickerVisible")

    expect("bare camera callback", check_map_camera_callbacks(
        "MarkersView.swift",
        ".onMapCameraChange { context in mapCenter = GeoPoint(context.camera.centerCoordinate) }"),
           "frequency explicitly")
    expect("continuous camera without throttle", check_map_camera_callbacks(
        "MarkersView.swift",
        ".onMapCameraChange(frequency: .continuous) { context in mapCenter = point }"),
           "shouldRecord")
    expect("continuous with center throttle", check_map_camera_callbacks(
        "MarkersView.swift",
        ".onMapCameraChange(frequency: .continuous) { context in\n"
        "if LiveMapCamera.shouldRecordCenter(previous: mapCenter, new: point) { mapCenter = point } }"),
           None)
    expect("continuous with distance throttle", check_map_camera_callbacks(
        "DriveView.swift",
        ".onMapCameraChange(frequency: .continuous) { context in\n"
        "if LiveMapCamera.shouldRecordDistance(previous: last, new: context.camera.distance) { } }"),
           None)
    expect("onEnd needs no throttle", check_map_camera_callbacks(
        "RouteEditorView.swift",
        ".onMapCameraChange(frequency: .onEnd) { context in handleCameraCenter(context.region.center) }"),
           None)

    if fails:
        print("check-layout --self-test: FAILED")
        for f in fails:
            print(f"  - {f}")
        return 1
    print("check-layout --self-test: OK - flags a bar inset instead of a VStack, negative band padding, the picker "
          "inside the band or without a zIndex, a big/prominent/offset Stop or marker below it, missing or drifting "
          "accessibility identifiers, an ungated UI-test harness, a missing or signed ios-ui-screenshots workflow, a "
          "missing UI-test target or scheme, a non-scrolling drive detail and an off-center pencil; allows comments "
          "and strings.")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    errs = scan_repo(repo_root())
    if errs:
        print("check-layout: FAILED")
        for e in errs:
            print(f"  - {e}")
        return 1
    print("check-layout: OK - RootView stacks the band honestly with the hold picker on top, Drive's marker and Stop "
          "sit in a bottom inset above it, identifiers match GhostLaneUITests, the UI-test target, scheme and "
          "ios-ui-screenshots workflow exist, and the UI-test harness is DEBUG-only.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
