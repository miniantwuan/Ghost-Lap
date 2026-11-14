#!/usr/bin/env python3
"""Assert GhostLaneSchemaV3 model snapshots match the @Model files at 88d0ef6.

SwiftData cannot open a store on Linux, so this is a source-level check, not a
store-open test. Run from the repo root (or any cwd; the script finds the repo):

    python3 ci/check-schema-v3.py

Invoked by SchemaFreezeTests during `swift test`. Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

SHIPPED = "88d0ef6"
# (shipped basename at 88d0ef6, V3 snapshot filename, V4-only stored properties)
MODELS = [
    ("Drive.swift", "DriveV3.swift", set()),
    ("SavedRoute.swift", "SavedRouteV3.swift", set()),
    ("PoliceSighting.swift", "PoliceSightingV3.swift", {"tagRaw", "customLabel", "isPinned"}),
    ("SavedSegment.swift", "SavedSegmentV3.swift", set()),
]

V4_SIGHTING_FIELDS = {
    "tagRaw": {"type": "String?", "default": "nil"},
    "customLabel": {"type": "String?", "default": "nil"},
    "isPinned": {"type": "Bool", "default": "false"},
}


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane" / "Models").is_dir():
            return p
    sys.exit("check-schema-v3: could not find the Ghost Lane repo root")


def git_show(repo: Path, spec: str) -> str:
    return subprocess.check_output(["git", "show", spec], cwd=repo, text=True)


def extension_block(source: str, schema: str) -> str:
    marker = f"extension {schema} {{"
    start = source.find(marker)
    if start < 0:
        raise ValueError(f"no `{marker}` in source")
    body = source[start:]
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
    m = re.search(r"@Model\s+final class (\w+)\s*\{", class_src)
    if not m:
        raise ValueError("no @Model final class")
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
            deco = line
            while deco.count("(") > deco.count(")") and idx + 1 < len(lines):
                idx += 1
                deco += " " + lines[idx].strip()
            pending_attrs.append(deco)
            idx += 1
            continue
        vm = re.match(r"var\s+(\w+)\s*:\s*(.+)$", line)
        if vm:
            pname = vm.group(1)
            rest = vm.group(2).strip()
            if "{" in rest:
                pending_attrs = []
                idx += 1
                continue
            if "=" in rest:
                typ, default = [p.strip() for p in rest.split("=", 1)]
            else:
                if idx + 1 < len(lines) and lines[idx + 1].strip().startswith("{"):
                    pending_attrs = []
                    idx += 1
                    continue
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


def fail(msg: str, errors: list[str]) -> None:
    errors.append(msg)


def main() -> int:
    repo = repo_root()
    errors: list[str] = []

    schema = (repo / "GhostLane" / "Models" / "GhostLaneSchema.swift").read_text()
    shipped_schema = git_show(repo, f"{SHIPPED}:GhostLane/Models/GhostLaneSchema.swift")

    v3_id = re.search(
        r"enum GhostLaneSchemaV3: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )
    shipped_id = re.search(
        r"enum GhostLaneSchemaV3: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        shipped_schema,
        re.S,
    )
    if not v3_id or not shipped_id:
        fail("could not read V3 versionIdentifier", errors)
    elif v3_id.group(1).strip() != shipped_id.group(1).strip():
        fail(
            f"V3 versionIdentifier is {v3_id.group(1).strip()!r}, "
            f"shipped at {SHIPPED} was {shipped_id.group(1).strip()!r}",
            errors,
        )
    elif "Schema.Version(3, 0, 0)" not in v3_id.group(1).strip():
        fail(f"unexpected V3 versionIdentifier {v3_id.group(1).strip()!r}", errors)

    v4_id = re.search(
        r"enum GhostLaneSchemaV4: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )
    if not v4_id or v4_id.group(1).strip() != "Schema.Version(4, 0, 0)":
        fail(
            f"V4 versionIdentifier must be Schema.Version(4, 0, 0), got "
            f"{v4_id.group(1).strip() if v4_id else 'missing'}",
            errors,
        )

    # CurrentSchema may be V5 or later (V4 is frozen at 870043b); V3 and V4 must remain in the migration plan.

    if "GhostLaneSchemaV4.self" not in schema or "GhostLaneSchemaV3.self" not in schema:
        fail("migration plan schemas must include SchemaV3 and SchemaV4", errors)

    if not re.search(
        r"\.lightweight\(\s*fromVersion:\s*GhostLaneSchemaV3\.self\s*,\s*toVersion:\s*GhostLaneSchemaV4\.self\s*\)",
        schema,
    ):
        fail("migration plan must have .lightweight(fromVersion: SchemaV3, toVersion: SchemaV4)", errors)

    v3_models = re.search(
        r"enum GhostLaneSchemaV3: VersionedSchema \{.*?static var models:.*?\{(.*?)\}",
        schema,
        re.S,
    )
    v3_models_src = v3_models.group(1) if v3_models else ""
    for needed in ("GhostLaneSchemaV3.SavedRoute.self", "GhostLaneSchemaV3.Drive.self",
                   "GhostLaneSchemaV3.PoliceSighting.self", "GhostLaneSchemaV3.SavedSegment.self"):
        if needed not in v3_models_src:
            fail(f"V3 models array missing {needed}", errors)

    v4_models = re.search(
        r"enum GhostLaneSchemaV4: VersionedSchema \{.*?static var models:.*?\{(.*?)\}",
        schema,
        re.S,
    )
    v4_models_src = v4_models.group(1) if v4_models else ""
    for needed in ("GhostLaneSchemaV4.SavedRoute.self", "GhostLaneSchemaV4.Drive.self",
                   "GhostLaneSchemaV4.PoliceSighting.self", "GhostLaneSchemaV4.SavedSegment.self"):
        if needed not in v4_models_src:
            fail(f"V4 models array missing {needed}", errors)

    for shipped_name, v3_name, extra in MODELS:
        shipped = git_show(repo, f"{SHIPPED}:GhostLane/Models/{shipped_name}")
        v3_path = repo / "GhostLane" / "Models" / "V3" / v3_name
        if not v3_path.is_file():
            fail(f"missing V3 snapshot {v3_path}", errors)
            continue
        v3 = v3_path.read_text()
        try:
            shipped_ext = extension_block(shipped, "GhostLaneSchemaV3")
            v3_ext = extension_block(v3, "GhostLaneSchemaV3")
        except ValueError as e:
            fail(f"{v3_name}: {e}", errors)
            continue
        if v3_ext != shipped_ext:
            fail(f"{v3_name}: V3 extension body does not match {SHIPPED}:{shipped_name} exactly", errors)
        try:
            shipped_props = stored_properties(shipped)
            v3_props = stored_properties(v3)
        except ValueError as e:
            fail(f"{v3_name}: parse error: {e}", errors)
            continue
        if v3_props != shipped_props:
            fail(
                f"{v3_name}: V3 stored properties {v3_props!r} != {SHIPPED} {shipped_props!r}",
                errors,
            )
        names = {p["name"] for p in v3_props}
        leaked = names & extra
        if leaked:
            fail(f"{v3_name}: V3 must not contain {sorted(leaked)} (those belong on V4)", errors)

        # V4 is frozen too (Models/V4, checked against 870043b by check-schema-v4.py): compare against that snapshot.
        v4_name = v3_name.replace("V3.swift", "V4.swift")
        live_path = repo / "GhostLane" / "Models" / "V4" / v4_name
        if not live_path.is_file():
            fail(f"missing V4 snapshot {live_path}", errors)
            continue
        live = live_path.read_text()
        if "extension GhostLaneSchemaV4" not in live:
            fail(f"{v4_name}: V4 snapshot must be an extension of GhostLaneSchemaV4", errors)
        try:
            live_props = stored_properties(live)
        except ValueError as e:
            fail(f"{shipped_name}: parse error: {e}", errors)
            continue
        live_names = {p["name"] for p in live_props}
        expected = names | extra
        if live_names != expected:
            fail(
                f"{shipped_name}: V4 stored properties {sorted(live_names)} != V3 plus additions {sorted(expected)}",
                errors,
            )
        shipped_by = {p["name"]: p for p in shipped_props}
        for p in live_props:
            if p["name"] in shipped_by and p != shipped_by[p["name"]]:
                fail(
                    f"{shipped_name}: V4 property {p['name']} changed vs {SHIPPED}: {p} vs {shipped_by[p['name']]}",
                    errors,
                )
        if shipped_name == "PoliceSighting.swift":
            live_by = {p["name"]: p for p in live_props}
            for fname, expect in V4_SIGHTING_FIELDS.items():
                got = live_by.get(fname)
                if got is None:
                    fail(f"{shipped_name}: missing V4 field {fname}", errors)
                    continue
                if got["type"] != expect["type"] or got["default"] != expect["default"]:
                    fail(
                        f"{shipped_name}: {fname} must be `{expect['type']} = {expect['default']}`, got {got}",
                        errors,
                    )
                if got["attributes"]:
                    fail(f"{shipped_name}: {fname} must have no @Attribute/@Relationship, got {got['attributes']}", errors)

    if errors:
        print("check-schema-v3: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(
        f"check-schema-v3: OK — V3 matches {SHIPPED} (versionIdentifier 3.0.0; "
        "Drive, SavedRoute, PoliceSighting, SavedSegment property lists identical; "
        "no tagRaw, customLabel, or isPinned on V3). "
        "V4 keeps the PoliceSighting entity name and is V3 plus optional "
        "PoliceSighting.tagRaw, PoliceSighting.customLabel and defaulted PoliceSighting.isPinned. "
        "SwiftData store-open was not exercised (not available on Linux)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
