#!/usr/bin/env python3
"""Fail if the old product name "Ghost Lane" shows up anywhere a user can see it.

The app's user-facing name is **Ghost Lap** (the App Store name Ghost Lane was taken). Run from the
repo root (or any cwd; the script finds the repo):

    python3 ci/check-branding.py              # check the repo
    python3 ci/check-branding.py --self-test  # check the checker on built-in samples

Invoked by BrandingCheckTests during `swift test`, and by the simulator-build workflow in codemagic.yaml.

What is checked (the old name with a space or hyphen, any case: "Ghost Lane", "ghost-lane"):
  * every Swift string literal in the app target (GhostLane/): UI text, App Intent titles and
    AppShortcut phrases, spoken text (AVSpeech, Siri dialogs), messages. Comments are not checked.
  * every <string> value in GhostLane/Info.plist, and any .strings / .xcstrings file in the app;
  * every value in project.yml (Info.plist properties such as usage descriptions and CFBundleDisplayName);
  * README.md and the app/user docs in docs/ (not the other team roles' review files, listed below,
    and not docs/reviews/, where those reviews live).
It also requires CFBundleDisplayName to be "Ghost Lap" in both Info.plist and project.yml.

Internal identifiers are allowed on purpose and never match, because they have no space: the bundle ID
com.ghostlane.mini, the GhostLane target / module / scheme / folder names, the SwiftData store
(GhostLane/GhostLane.store), `ghostlane.*` defaults and scene-storage keys, VersionedSchema names
(GhostLaneSchemaV1...), file names, and codemagic workflow ids. Renaming those would break installs and data.

Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

OLD_NAME = re.compile(r"ghost[ \t\u00a0-]+lane", re.IGNORECASE)
NEW_DISPLAY_NAME = "Ghost Lap"

# Other team roles own these review files; the Developer does not edit them, so they are not checked.
# Whole-folder exception: only docs/reviews/ (committed reviews that quote the old name as a finding).
REVIEWS_DIR = Path("docs") / "reviews"

OTHER_ROLE_DOC_PREFIXES = (
    "privacy-review",
    "compliance-review",
    "recheck-",
    "test-plan",
    "slop-review",
    "ui-walkthrough-review",
    "file-protection-review",
)
OTHER_ROLE_DOCS_EXACT = {"ui-audit.md"}

# Swift string literals that may contain the old name (exact literal text). None today.
ALLOWED_SWIFT_LITERALS: set[str] = set()

# Doc lines that quote the old name on purpose, as history. (relative path, substring of the line, reason)
ALLOWED_DOC_LINES = [
    ("docs/build-readiness.md", "because the store name Ghost Lane was taken",
     "explains why the display name changed"),
    ("docs/deferred-fixes-3.md", "No \u201cGhost Lane\u201d, \u201cLeave time\u201d",
     "historical record of removed navigation titles"),
    ("docs/phase2-group-d.md", "\"Ghost Lane started / Timing",
     "obsolete notification text, quoted as removed"),
    ("docs/phase2-group-d.md", "...Ghost Lane will time every run and race your best one.",
     "before/after copy table: the old copy"),
    ("docs/phase2-group-d.md", "Start one and Ghost Lane will learn your commute.",
     "before/after copy table: the old copy"),
]


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir() and (p / "docs").is_dir():
            return p
    sys.exit("check-branding: could not find the repo root")


def swift_string_literals(source: str) -> list[tuple[int, str]]:
    """(line, text) for every string literal, skipping // and /* */ comments. Handles escapes,
    multi-line \"\"\" literals and raw #\"...\"# literals well enough for a branding scan."""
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
        elif c == '"' or (c == "#" and re.match(r'#+"', source[i:])):
            hashes = 0
            while i < n and source[i] == "#":
                hashes, i = hashes + 1, i + 1
            multi = source.startswith('"""', i)
            delim = ('"""' if multi else '"') + "#" * hashes
            i += 3 if multi else 1
            start_line, buf = line, []
            while i < n:
                if hashes == 0 and source[i] == "\\" and i + 1 < n:
                    buf.append(source[i:i + 2])
                    i += 2
                    continue
                if source.startswith(delim, i):
                    i += len(delim)
                    break
                if source[i] == "\n":
                    line += 1
                    if not multi:
                        break
                buf.append(source[i])
                i += 1
            out.append((start_line, "".join(buf)))
        else:
            i += 1
    return out


def check_swift(rel: str, source: str, errors: list[str]) -> None:
    for line, text in swift_string_literals(source):
        if OLD_NAME.search(text) and text not in ALLOWED_SWIFT_LITERALS:
            errors.append(f"{rel}:{line}: user-facing string says the old name: \"{text[:120]}\"")


def check_plist(rel: str, text: str, errors: list[str]) -> None:
    for m in re.finditer(r"<string>(.*?)</string>", text, re.S):
        if OLD_NAME.search(m.group(1)):
            line = text.count("\n", 0, m.start()) + 1
            errors.append(f"{rel}:{line}: Info.plist value says the old name: {m.group(1)[:120]!r}")


def check_lines(rel: str, text: str, errors: list[str], allowed: list[str], skip_comments: bool = False) -> None:
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw
        if skip_comments:
            line = raw.split(" #", 1)[0] if not raw.lstrip().startswith("#") else ""
        if OLD_NAME.search(line) and not any(a in raw for a in allowed):
            errors.append(f"{rel}:{number}: says the old name: {raw.strip()[:140]}")


def display_name_ok(plist: str, project_yml: str, errors: list[str]) -> None:
    m = re.search(r"<key>CFBundleDisplayName</key>\s*<string>(.*?)</string>", plist, re.S)
    if not m or m.group(1).strip() != NEW_DISPLAY_NAME:
        errors.append(f"GhostLane/Info.plist: CFBundleDisplayName must be {NEW_DISPLAY_NAME!r}, "
                      f"got {m.group(1).strip() if m else 'missing'!r}")
    m = re.search(r"^\s*CFBundleDisplayName:\s*(.+?)\s*$", project_yml, re.M)
    if not m or m.group(1).strip().strip("'\"") != NEW_DISPLAY_NAME:
        errors.append(f"project.yml: CFBundleDisplayName must be {NEW_DISPLAY_NAME!r}")


def is_other_role_doc(name: str) -> bool:
    return name in OTHER_ROLE_DOCS_EXACT or name.startswith(OTHER_ROLE_DOC_PREFIXES)


def is_reviews_doc(rel: str) -> bool:
    """True only for paths under docs/reviews/. A similarly named file in docs/ is still checked."""
    parts = Path(rel).parts
    return len(parts) >= 2 and parts[0] == "docs" and parts[1] == "reviews"


def run(repo: Path) -> tuple[list[str], dict[str, int]]:
    errors: list[str] = []
    counts = {"swift": 0, "docs": 0}
    app = repo / "GhostLane"
    for path in sorted(app.rglob("*.swift")):
        if any(part in {".build", "DerivedData"} for part in path.parts):
            continue
        counts["swift"] += 1
        check_swift(str(path.relative_to(repo)), path.read_text(encoding="utf-8"), errors)
    plist_path = app / "Info.plist"
    plist = plist_path.read_text(encoding="utf-8") if plist_path.is_file() else ""
    check_plist("GhostLane/Info.plist", plist, errors)
    for path in sorted(list(app.rglob("*.strings")) + list(app.rglob("*.xcstrings"))):
        check_lines(str(path.relative_to(repo)), path.read_text(encoding="utf-8"), errors, [])
    project_yml_path = repo / "project.yml"
    project_yml = project_yml_path.read_text(encoding="utf-8") if project_yml_path.is_file() else ""
    check_lines("project.yml", project_yml, errors, [], skip_comments=True)
    display_name_ok(plist, project_yml, errors)

    docs = [repo / "README.md"]
    docs_root = repo / "docs"
    if docs_root.is_dir():
        docs += sorted(docs_root.rglob("*.md"))
    for path in docs:
        rel = str(path.relative_to(repo))
        if not path.is_file() or is_other_role_doc(path.name) or is_reviews_doc(rel):
            continue
        counts["docs"] += 1
        allowed = [sub for (f, sub, _why) in ALLOWED_DOC_LINES if f == rel]
        text = path.read_text(encoding="utf-8")
        check_lines(rel, text, errors, allowed)
        for sub in allowed:
            if sub not in text:
                errors.append(f"{rel}: stale allowlist entry (line no longer present): {sub!r}")
    for f, sub, _why in ALLOWED_DOC_LINES:
        if not (repo / f).is_file():
            errors.append(f"{f}: allowlisted file is missing (remove its allowlist entries)")
    return errors, counts


def self_test() -> int:
    failures = []

    def expect(cond: bool, what: str) -> None:
        if not cond:
            failures.append(what)

    swift = '''
    // Ghost Lane in a comment is fine
    /* Ghost Lane in a block comment is fine */
    let dir = "GhostLane"                       // internal identifier: allowed
    let key = "ghostlane.userPickedRoute"       // allowed
    let bundle = "com.ghostlane.mini"           // allowed
    Text("Welcome to Ghost Lane")               // flagged
    static var title: LocalizedStringResource { "Report police in ghost-lane" }  // flagged
    let multi = """
        Spoken: Ghost  Lane is ready
        """                                     // flagged
    let raw = #"Ghost Lane "quoted""#           // flagged
    let ok = "Ghost Lap is ready \\(name)"      // fine
    let esc = "say \\"Ghost Lap\\""             // fine
    '''
    errs: list[str] = []
    check_swift("Sample.swift", swift, errs)
    expect(len(errs) == 4, f"Swift: expected 4 findings, got {len(errs)}: {errs}")
    expect(any("Welcome to Ghost Lane" in e for e in errs), "Swift: Text literal not flagged")
    expect(not any("GhostLane\"" in e or "ghostlane." in e for e in errs), "Swift: identifier flagged")

    errs = []
    check_plist("Info.plist", "<key>A</key><string>Ghost Lane uses your location</string>"
                              "<key>B</key><string>com.ghostlane.mini</string>", errs)
    expect(len(errs) == 1, f"plist: expected 1 finding, got {errs}")

    errs = []
    check_lines("project.yml", "# Ghost Lane comment\nname: GhostLane\n"
                               "  NSCameraUsageDescription: Ghost Lane needs it\n", errs, [], skip_comments=True)
    expect(len(errs) == 1, f"project.yml: expected 1 finding, got {errs}")

    errs = []
    check_lines("doc.md", "# Ghost Lane\nhistorical: Ghost Lane was taken\nGhost Lap\n", errs, ["was taken"])
    expect(len(errs) == 1, f"docs: expected 1 finding (allowlist honoured), got {errs}")

    errs = []
    display_name_ok("<key>CFBundleDisplayName</key>\n<string>Ghost Lane</string>",
                    "CFBundleDisplayName: Ghost Lap", errs)
    expect(len(errs) == 1, f"display name: expected 1 finding, got {errs}")

    expect(is_other_role_doc("privacy-review.md") and is_other_role_doc("recheck-group-a.md")
           and is_other_role_doc("ui-audit.md") and not is_other_role_doc("ui-audit-fixes.md")
           and not is_other_role_doc("track-mode.md"), "other-role doc filter")

    expect(is_reviews_doc("docs/reviews/ui-release-audit.md")
           and is_reviews_doc("docs/reviews/nested/note.md")
           and not is_reviews_doc("docs/device-walkthrough.md")
           and not is_reviews_doc("docs/reviews-notes.md"),
           "only the docs/reviews/ folder is allowlisted")

    import tempfile
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        (root / "GhostLane").mkdir()
        (root / "docs" / "reviews").mkdir(parents=True)
        (root / "GhostLane" / "Info.plist").write_text(
            "<key>CFBundleDisplayName</key>\n<string>Ghost Lap</string>\n", encoding="utf-8")
        (root / "project.yml").write_text("CFBundleDisplayName: Ghost Lap\n", encoding="utf-8")
        (root / "README.md").write_text("Ghost Lap\n", encoding="utf-8")
        (root / "GhostLane" / "App.swift").write_text(
            'Text("Welcome to Ghost Lane")\n', encoding="utf-8")
        (root / "docs" / "guide.md").write_text("Ghost Lane in a user doc\n", encoding="utf-8")
        (root / "docs" / "reviews" / "audit.md").write_text(
            "Ghost Lane in a review finding\n", encoding="utf-8")
        scan_errs, _ = run(root)
        expect(any("App.swift" in e and "Welcome to Ghost Lane" in e for e in scan_errs),
               "docs/reviews/ allowlist must not stop app sources being checked")
        expect(any("docs/guide.md" in e for e in scan_errs), "user-facing docs are still checked")
        expect(not any("docs/reviews/" in e for e in scan_errs),
               "docs/reviews/ is allowlisted")

    if failures:
        print("check-branding --self-test: FAILED")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("check-branding --self-test: OK — flags the old name in Swift literals (plain, multi-line, raw), "
          "plist values, project.yml values and docs; ignores comments and internal identifiers; honours the allowlist; "
          "skips only docs/reviews/ while still flagging app sources.")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    errors, counts = run(repo_root())
    if errors:
        print("check-branding: FAILED (the app is called Ghost Lap)")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(f"check-branding: OK — no \"Ghost Lane\" in user-facing strings ({counts['swift']} app Swift files, "
          f"Info.plist, project.yml, {counts['docs']} docs); CFBundleDisplayName is Ghost Lap; "
          f"internal identifiers (com.ghostlane.mini, GhostLane target/module/store/schema names) allowed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
