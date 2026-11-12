#!/usr/bin/env python3
"""Assert GhostLaneSchemaV1 model snapshots match the @Model files at fbd2c82.

SwiftData cannot open a store on Linux, so this is a source-level check, not a
store-open test. Run from the repo root (or any cwd; the script finds the repo):

    python3 ci/check-schema-v1.py

Invoked by SchemaFreezeTests during `swift test`. Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

SHIPPED = "fbd2c82"
# (shipped basename at fbd2c82, V1 snapshot filename, V2 snapshot filename, V2-only stored properties)
# Snapshot files are named *V1.swift / *V2.swift so they do not collide with live sources in one target.
MODELS = [
    ("Drive.swift", "DriveV1.swift", "DriveV2.swift", {"countOverride"}),
    ("SavedRoute.swift", "SavedRouteV1.swift", "SavedRouteV2.swift", {"checkpointData"}),
    ("PoliceSighting.swift", "PoliceSightingV1.swift", "PoliceSightingV2.swift", set()),
]


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane" / "Models").is_dir():
            return p
    sys.exit("check-schema-v1: could not find the Ghost Lane repo root")


def git_show(repo: Path, spec: str) -> str:
    return subprocess.check_output(["git", "show", spec], cwd=repo, text=True)


def extension_block(source: str, schema: str) -> str:
    marker = f"extension {schema} {{"
    start = source.find(marker)
    if start < 0:
        raise ValueError(f"no `{marker}` in source")
    # Take through the matching close of the extension (last leftover after typealias strip).
    body = source[start:]
    # Drop a trailing typealias section if present (the shipped files have one).
    for alias in (
        "/// The app's `Drive`",
        "/// The app's `SavedRoute`",
        "/// The app's `PoliceSighting`",
        "typealias Drive",
        "typealias SavedRoute",
        "typealias PoliceSighting",
        "typealias SavedSegment",
    ):
        cut = body.find(alias)
        if cut >= 0:
            body = body[:cut]
    return body.strip()


def stored_properties(class_src: str) -> list[dict]:
    """Parse stored `var` declarations, with any immediately preceding @Attribute / @Relationship."""
    # Isolate the @Model class body.
    m = re.search(r"@Model\s+final class (\w+)\s*\{", class_src)
    if not m:
        raise ValueError("no @Model final class")
    name = m.group(1)
    start = m.end()
    depth = 1
    i = start
    while i < len(class_src) and depth:
        if class_src[i] == "{":
            depth += 1
        elif class_src[i] == "}":
            depth -= 1
        i += 1
    body = class_src[start : i - 1]

    props: list[dict] = []
    pending_attrs: list[str] = []
    lines = body.splitlines()
    idx = 0
    while idx < len(lines):
        raw = lines[idx]
        line = raw.strip()
        if not line or line.startswith("//") or line.startswith("///"):
            idx += 1
            continue
        if line.startswith("@Attribute") or line.startswith("@Relationship"):
            # Decorator may span lines until the closing paren.
            deco = line
            while deco.count("(") > deco.count(")") and idx + 1 < len(lines):
                idx += 1
                deco += " " + lines[idx].strip()
            pending_attrs.append(deco)
            idx += 1
            continue
        vm = re.match(r"var (\w+)\s*:\s*(.+)$", line)
        if vm and not line.startswith("var ") is False:
            pname = vm.group(1)
            rest = vm.group(2).strip()
            # Computed if the type is followed by `{` (same line) or the next non-empty line is `{`.
            computed = "{" in rest
            if not computed:
                j = idx + 1
                while j < len(lines) and not lines[j].strip():
                    j += 1
                if j < len(lines) and lines[j].strip().startswith("{"):
                    computed = True
            if computed:
                pending_attrs = []
                idx += 1
                continue
            # Stored: `Type = default` or `Type?` (optional with no default written as Type? = nil etc.)
            if "=" in rest:
                typ, default = [p.strip() for p in rest.split("=", 1)]
            else:
                typ, default = rest, None
            props.append({
                "name": pname,
                "type": " ".join(typ.split()),
                "default": default,
                "attributes": list(pending_attrs),
            })
            pending_attrs = []
        elif line.startswith("init(") or line.startswith("func "):
            pending_attrs = []
        idx += 1
    return props


def class_name(src: str) -> str:
    m = re.search(r"@Model\s+final class (\w+)", src)
    if not m:
        raise ValueError("no @Model class name")
    return m.group(1)


def fail(msg: str, errors: list[str]) -> None:
    errors.append(msg)


def main() -> int:
    repo = repo_root()
    errors: list[str] = []

    schema = (repo / "GhostLane" / "Models" / "GhostLaneSchema.swift").read_text()

    # versionIdentifier at fbd2c82 was Schema.Version(1, 0, 0) — must stay identical.
    shipped_schema = git_show(repo, f"{SHIPPED}:GhostLane/Models/GhostLaneSchema.swift")
    v1_id = re.search(
        r"enum GhostLaneSchemaV1: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )
    shipped_id = re.search(
        r"enum GhostLaneSchemaV1: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        shipped_schema,
        re.S,
    )
    if not v1_id or not shipped_id:
        fail("could not read V1 versionIdentifier", errors)
    elif v1_id.group(1).strip() != shipped_id.group(1).strip():
        fail(
            f"V1 versionIdentifier is {v1_id.group(1).strip()!r}, "
            f"shipped at {SHIPPED} was {shipped_id.group(1).strip()!r}",
            errors,
        )
    elif v1_id.group(1).strip() != "Schema.Version(1, 0, 0)":
        fail(f"unexpected V1 versionIdentifier {v1_id.group(1).strip()!r}", errors)

    # CurrentSchema may be V3 or later; V1 and V2 must remain in the migration plan.
    if "GhostLaneSchemaV2.self" not in schema or "GhostLaneSchemaV1.self" not in schema:
        fail("migration plan schemas must include SchemaV1 and SchemaV2", errors)

    if not re.search(
        r"\.lightweight\(\s*fromVersion:\s*GhostLaneSchemaV1\.self\s*,\s*toVersion:\s*GhostLaneSchemaV2\.self\s*\)",
        schema,
    ):
        fail("migration plan must have .lightweight(fromVersion: SchemaV1, toVersion: SchemaV2)", errors)

    # V1 models array: three shipped types, no SavedSegment.
    v1_models = re.search(
        r"enum GhostLaneSchemaV1: VersionedSchema \{.*?static var models:.*?\{(.*?)\}",
        schema,
        re.S,
    )
    v1_models_src = v1_models.group(1) if v1_models else ""
    if "SavedSegment" in v1_models_src:
        fail("V1 models array must not include SavedSegment", errors)
    for needed in ("GhostLaneSchemaV1.SavedRoute.self", "GhostLaneSchemaV1.Drive.self",
                   "GhostLaneSchemaV1.PoliceSighting.self"):
        if needed not in v1_models_src:
            fail(f"V1 models array missing {needed}", errors)

    v2_models = re.search(
        r"enum GhostLaneSchemaV2: VersionedSchema \{.*?static var models:.*?\{(.*?)\}",
        schema,
        re.S,
    )
    v2_models_src = v2_models.group(1) if v2_models else ""
    for needed in ("GhostLaneSchemaV2.SavedRoute.self", "GhostLaneSchemaV2.Drive.self",
                   "GhostLaneSchemaV2.PoliceSighting.self", "GhostLaneSchemaV2.SavedSegment.self"):
        if needed not in v2_models_src:
            fail(f"V2 models array missing {needed}", errors)

    v2_segment = repo / "GhostLane" / "Models" / "V2" / "SavedSegmentV2.swift"
    if not v2_segment.is_file() or "extension GhostLaneSchemaV2" not in v2_segment.read_text():
        fail("SavedSegment must exist as a frozen V2 model (Models/V2/SavedSegmentV2.swift)", errors)

    for shipped_name, v1_name, v2_name, extra in MODELS:
        shipped = git_show(repo, f"{SHIPPED}:GhostLane/Models/{shipped_name}")
        v1_path = repo / "GhostLane" / "Models" / "V1" / v1_name
        if not v1_path.is_file():
            fail(f"missing V1 snapshot {v1_path}", errors)
            continue
        v1 = v1_path.read_text()
        try:
            shipped_ext = extension_block(shipped, "GhostLaneSchemaV1")
            v1_ext = extension_block(v1, "GhostLaneSchemaV1")
        except ValueError as e:
            fail(f"{v1_name}: {e}", errors)
            continue
        if v1_ext != shipped_ext:
            fail(f"{v1_name}: V1 extension body does not match {SHIPPED}:{shipped_name} exactly", errors)
            # Still compare properties so the report is useful.
        try:
            shipped_props = stored_properties(shipped)
            v1_props = stored_properties(v1)
        except ValueError as e:
            fail(f"{v1_name}: parse error: {e}", errors)
            continue
        if v1_props != shipped_props:
            fail(
                f"{v1_name}: V1 stored properties {v1_props!r} != {SHIPPED} {shipped_props!r}",
                errors,
            )
        names = {p["name"] for p in v1_props}
        leaked = names & extra
        if leaked:
            fail(f"{v1_name}: V1 must not contain {sorted(leaked)} (those belong on V2)", errors)
        if "SavedSegment" in v1:
            fail(f"{v1_name}: V1 snapshot must not mention SavedSegment", errors)

        # Frozen V2 must be the shipped properties plus the documented additions (PoliceSighting unchanged).
        v2_path = repo / "GhostLane" / "Models" / "V2" / v2_name
        if not v2_path.is_file():
            fail(f"missing V2 snapshot {v2_path}", errors)
            continue
        v2 = v2_path.read_text()
        if "extension GhostLaneSchemaV2" not in v2:
            fail(f"{v2_name}: V2 snapshot must be an extension of GhostLaneSchemaV2", errors)
        v2_props = stored_properties(v2)
        v2_names = {p["name"] for p in v2_props}
        expected = names | extra
        if v2_names != expected:
            fail(
                f"{v2_name}: V2 stored properties {sorted(v2_names)} != V1 plus additions {sorted(expected)}",
                errors,
            )
        # Types/defaults/attributes of shared properties must be unchanged from fbd2c82.
        shipped_by = {p["name"]: p for p in shipped_props}
        for p in v2_props:
            if p["name"] in shipped_by and p != shipped_by[p["name"]]:
                fail(
                    f"{v2_name}: V2 property {p['name']} changed vs {SHIPPED}: {p} vs {shipped_by[p['name']]}",
                    errors,
                )

    if errors:
        print("check-schema-v1: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(
        f"check-schema-v1: OK — V1 matches {SHIPPED} (versionIdentifier 1.0.0; "
        "Drive, SavedRoute, PoliceSighting property lists identical; "
        "no countOverride, checkpointData, or SavedSegment on V1). "
        "V2 is V1 plus Drive.countOverride, SavedRoute.checkpointData and SavedSegment. "
        "SwiftData store-open was not exercised (not available on Linux)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
