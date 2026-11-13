#!/usr/bin/env python3
"""Catch SwiftUI result-builder mistakes that Linux `swift test` cannot compile.

Xcode failed 3426649 with "@ViewBuilder appears twice" on one declaration and
"no return statements" on a `var x: some View` whose if/else body had lost its
@ViewBuilder. This is a source-level check, not a compile. Run from any cwd:

    python3 ci/check-swiftui-attributes.py

Invoked by SwiftUIAttributesTests during `swift test`, and by codemagic.yaml.
Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SKIP_DIR_NAMES = {".build", "DerivedData", ".git", "__pycache__", "build"}

# Attributes that are result builders. Only one may be attached to a declaration.
RESULT_BUILDERS = {
    "ViewBuilder",
    "MapContentBuilder",
    "ToolbarContentBuilder",
    "SceneBuilder",
    "CommandsBuilder",
    "ViewModifierBuilder",
}

ATTR_RE = re.compile(r"^@[A-Za-z_][A-Za-z0-9_]*")
BUILDER_ATTR_RE = re.compile(
    r"@(" + "|".join(sorted(RESULT_BUILDERS)) + r")\b"
)

# `var name: some View` (possibly with access modifiers, @attributes on the same line,
# and a generic or tuple wrap). `body` is excluded: View.body is implicitly @ViewBuilder.
VAR_SOME_VIEW_RE = re.compile(
    r"^(?:(?:public|private|internal|fileprivate|open|static|override|final|nonisolated|nonisolated\(nonsending\))\s+)*"
    r"var\s+(?!body\b)(\w+)\s*:\s*some\s+View\b"
)


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir():
            return p
    sys.exit("check-swiftui-attributes: could not find the Ghost Lane repo root")


def swift_files(repo: Path) -> list[Path]:
    files: list[Path] = []
    for root_name in ("GhostLane", "GhostLaneTests"):
        base = repo / root_name
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*.swift")):
            if any(part in SKIP_DIR_NAMES for part in p.parts):
                continue
            files.append(p)
    return files


def strip_comment(line: str) -> str:
    """Strip a leading/trailing `//` comment, ignoring `//` inside strings loosely."""
    if "//" not in line:
        return line
    out = []
    in_str = False
    i = 0
    while i < len(line):
        c = line[i]
        if c == '"' and (i == 0 or line[i - 1] != "\\"):
            in_str = not in_str
        if not in_str and line[i : i + 2] == "//":
            break
        out.append(c)
        i += 1
    return "".join(out)


def is_blank_or_comment(line: str) -> bool:
    s = line.strip()
    return (not s) or s.startswith("//") or s.startswith("/*") or s.startswith("*") or s.startswith("*/")


def builder_attrs_on(line: str) -> list[str]:
    """Result-builder attributes *leading* the line (declaration attributes).

    `@ViewBuilder banner: () -> Banner` in a parameter list is not a
    declaration attribute and must not count as a second consecutive builder.
    """
    found: list[str] = []
    s = strip_comment(line).strip()
    while s.startswith("@"):
        m = ATTR_RE.match(s)
        if not m:
            break
        name = m.group(0)[1:]
        rest = s[m.end():]
        # Consume a parenthesized argument list, e.g. @available(iOS 17, *).
        if rest.startswith("("):
            depth = 0
            i = 0
            while i < len(rest):
                if rest[i] == "(":
                    depth += 1
                elif rest[i] == ")":
                    depth -= 1
                    if depth == 0:
                        rest = rest[i + 1:]
                        break
                i += 1
        if name in RESULT_BUILDERS:
            found.append(name)
        s = rest.lstrip()
    return found


def preceding_attributes(lines: list[str], decl_index: int) -> list[str]:
    """Attribute lines immediately above `decl_index`, skipping blanks and comments."""
    collected: list[str] = []
    k = decl_index - 1
    while k >= 0:
        raw = lines[k]
        s = raw.strip()
        if is_blank_or_comment(raw):
            k -= 1
            continue
        if s.startswith("@"):
            collected.append(s)
            k -= 1
            continue
        break
    collected.reverse()
    return collected


def first_body_statement(lines: list[str], brace_index: int) -> str | None:
    """First non-empty, non-comment statement after the opening `{` of the declaration.

    `brace_index` is the line that contains the `{` that opens the body.
    """
    i = brace_index + 1
    while i < len(lines):
        s = strip_comment(lines[i]).strip()
        if not s or s.startswith("/*") or s.startswith("*"):
            i += 1
            continue
        return s
    return None


def starts_with_if_or_switch(statement: str) -> bool:
    # `#if` is a compiler directive, not a Swift `if`.
    return bool(re.match(r"^(if|switch)\b", statement))


def check_file(path: Path, repo: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()
    rel = str(path.relative_to(repo))
    errors: list[str] = []

    # (b) two consecutive result-builder attributes (blanks/comments in between still count).
    last_builder_line: int | None = None
    for i, line in enumerate(lines):
        builders = builder_attrs_on(line)
        if len(builders) >= 2:
            errors.append(
                f"{rel}:{i + 1}: more than one result-builder attribute on one line: "
                + ", ".join("@" + b for b in builders)
            )
        if builders:
            if last_builder_line is not None:
                # Only attribute / blank / comment lines in between?
                between = lines[last_builder_line + 1 : i]
                if all(
                    is_blank_or_comment(l) or l.strip().startswith("@")
                    for l in between
                ):
                    errors.append(
                        f"{rel}:{last_builder_line + 1}: two consecutive result-builder "
                        f"attributes (second at line {i + 1})"
                    )
            last_builder_line = i
        elif not is_blank_or_comment(line) and not line.strip().startswith("@"):
            last_builder_line = None

    # Declarations: `var x: some View` (not `body`) and their preceding attributes.
    for i, line in enumerate(lines):
        stripped = strip_comment(line).strip()
        m = VAR_SOME_VIEW_RE.match(stripped)
        if not m:
            # Same-line attribute: `@ViewBuilder private var foo: some View {`
            # Strip leading @attrs and retry.
            stripped_attrs, n = re.subn(r"^(?:@[A-Za-z_][A-Za-z0-9_.]*(?:\([^)]*\))?\s+)+", "", stripped)
            if n:
                m = VAR_SOME_VIEW_RE.match(stripped_attrs)
        if not m:
            continue
        name = m.group(1)
        attrs = preceding_attributes(lines, i)
        # Also attrs on the declaration line itself.
        attrs += ["@" + b for b in builder_attrs_on(line)]
        builders = [a for a in attrs if builder_attrs_on(a)]
        if len(builders) >= 2:
            errors.append(
                f"{rel}:{i + 1}: duplicate result-builder attributes on `{name}`: "
                + ", ".join(builders)
            )
        has_view_builder = any("ViewBuilder" in a for a in attrs)
        # Opening brace may be on this line or a later one.
        brace_i = i
        if "{" not in line:
            j = i + 1
            while j < len(lines) and "{" not in lines[j]:
                # Stop if we clearly left the signature.
                if lines[j].strip().startswith("func ") or lines[j].strip().startswith("var "):
                    break
                j += 1
            if j < len(lines) and "{" in lines[j]:
                brace_i = j
            else:
                continue
        first = first_body_statement(lines, brace_i)
        if first and starts_with_if_or_switch(first) and not has_view_builder:
            errors.append(
                f"{rel}:{i + 1}: `var {name}: some View` starts with `{first.split('{')[0].strip()}` "
                f"but has no @ViewBuilder"
            )
    return errors


def main() -> int:
    repo = repo_root()
    errors: list[str] = []
    for path in swift_files(repo):
        errors.extend(check_file(path, repo))
    # Deduplicate (consecutive-attr and per-declaration may both fire).
    seen: set[str] = set()
    unique: list[str] = []
    for e in errors:
        if e not in seen:
            seen.add(e)
            unique.append(e)
    if unique:
        print("check-swiftui-attributes: FAILED")
        for e in unique:
            print(f"  - {e}")
        return 1
    print(
        "check-swiftui-attributes: OK — no duplicate result-builder attributes; "
        "no unannotated if/switch `var …: some View`."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
