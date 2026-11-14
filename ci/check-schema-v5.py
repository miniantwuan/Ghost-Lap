#!/usr/bin/env python3
"""Assert GhostLaneSchemaV5 model snapshots match the @Model files at dc3d407.

SwiftData cannot open a store on Linux, so this is a source-level check, not a
store-open test. Run from the repo root (or any cwd; the script finds the repo):

    python3 ci/check-schema-v5.py

Invoked by SchemaFreezeTests during `swift test`. Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

SHIPPED = "dc3d407"
# (shipped basename at dc3d407, V5 snapshot filename, V6-only stored properties)
MODELS = [
    ("Drive.swift", "DriveV5.swift", {"lapData"}),
    ("SavedRoute.swift", "SavedRouteV5.swift", {"trackData"}),
    ("PoliceSighting.swift", "PoliceSightingV5.swift", set()),
    ("SavedSegment.swift", "SavedSegmentV5.swift", set()),
]

# V6 additions per live file: all optional, nil default, no attributes (lightweight).
V6_FIELDS = {
    "Drive.swift": {"lapData": {"type": "Data?", "default": "nil"}},
    "SavedRoute.swift": {"trackData": {"type": "Data?", "default": "nil"}},
}


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane" / "Models").is_dir():
            return p
    sys.exit("check-schema-v5: could not find the Ghost Lane repo root")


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
        # The frozen DriveV5 keeps the shipped ModeRun conformance after its block.
        "/// Lets the frozen V5",
        "/// Lets `ModeFiltering`",
        "extension GhostLaneSchemaV5.Drive: ModeRun",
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


def schema_id(schema: str, version: int):
    return re.search(
        rf"enum GhostLaneSchemaV{version}: VersionedSchema \{{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )


def models_array(schema: str, version: int) -> str:
    m = re.search(
        rf"enum GhostLaneSchemaV{version}: VersionedSchema \{{.*?static var models:.*?\{{(.*?)\}}",
        schema,
        re.S,
    )
    return m.group(1) if m else ""


def main() -> int:
    repo = repo_root()
    errors: list[str] = []

    schema = (repo / "GhostLane" / "Models" / "GhostLaneSchema.swift").read_text()
    shipped_schema = git_show(repo, f"{SHIPPED}:GhostLane/Models/GhostLaneSchema.swift")

    v5_id = schema_id(schema, 5)
    shipped_id = schema_id(shipped_schema, 5)
    if not v5_id or not shipped_id:
        fail("could not read V5 versionIdentifier", errors)
    elif v5_id.group(1).strip() != shipped_id.group(1).strip():
        fail(
            f"V5 versionIdentifier is {v5_id.group(1).strip()!r}, "
            f"shipped at {SHIPPED} was {shipped_id.group(1).strip()!r}",
            errors,
        )
    elif "Schema.Version(5, 0, 0)" not in v5_id.group(1).strip():
        fail(f"unexpected V5 versionIdentifier {v5_id.group(1).strip()!r}", errors)

    v6_id = schema_id(schema, 6)
    if not v6_id or v6_id.group(1).strip() != "Schema.Version(6, 0, 0)":
        fail(
            f"V6 versionIdentifier must be Schema.Version(6, 0, 0), got "
            f"{v6_id.group(1).strip() if v6_id else 'missing'}",
            errors,
        )

    # CurrentSchema may be V6 or later; V5 and V6 must remain in the migration plan.
    if "GhostLaneSchemaV5.self" not in schema or "GhostLaneSchemaV6.self" not in schema:
        fail("migration plan schemas must include SchemaV5 and SchemaV6", errors)

    if not re.search(
        r"\.lightweight\(\s*fromVersion:\s*GhostLaneSchemaV5\.self\s*,\s*toVersion:\s*GhostLaneSchemaV6\.self\s*\)",
        schema,
    ):
        fail("migration plan must have .lightweight(fromVersion: SchemaV5, toVersion: SchemaV6)", errors)

    for version in (5, 6):
        src = models_array(schema, version)
        for model in ("SavedRoute", "Drive", "PoliceSighting", "SavedSegment"):
            needed = f"GhostLaneSchemaV{version}.{model}.self"
            if needed not in src:
                fail(f"V{version} models array missing {needed}", errors)

    for shipped_name, v5_name, extra in MODELS:
        shipped = git_show(repo, f"{SHIPPED}:GhostLane/Models/{shipped_name}")
        v5_path = repo / "GhostLane" / "Models" / "V5" / v5_name
        if not v5_path.is_file():
            fail(f"missing V5 snapshot {v5_path}", errors)
            continue
        v5 = v5_path.read_text()
        if "typealias" in v5:
            fail(f"{v5_name}: a frozen snapshot must not declare a typealias", errors)
        try:
            shipped_ext = extension_block(shipped, "GhostLaneSchemaV5")
            v5_ext = extension_block(v5, "GhostLaneSchemaV5")
        except ValueError as e:
            fail(f"{v5_name}: {e}", errors)
            continue
        if v5_ext != shipped_ext:
            fail(f"{v5_name}: V5 extension body does not match {SHIPPED}:{shipped_name} exactly", errors)
        try:
            shipped_props = stored_properties(shipped)
            v5_props = stored_properties(v5)
        except ValueError as e:
            fail(f"{v5_name}: parse error: {e}", errors)
            continue
        if v5_props != shipped_props:
            fail(
                f"{v5_name}: V5 stored properties {v5_props!r} != {SHIPPED} {shipped_props!r}",
                errors,
            )
        names = {p["name"] for p in v5_props}
        leaked = names & extra
        if leaked:
            fail(f"{v5_name}: V5 must not contain {sorted(leaked)} (those belong on V6)", errors)

        live_path = repo / "GhostLane" / "Models" / shipped_name
        if not live_path.is_file():
            fail(f"missing live model {live_path}", errors)
            continue
        live = live_path.read_text()
        if "extension GhostLaneSchemaV6" not in live:
            fail(f"{shipped_name}: live model must be an extension of GhostLaneSchemaV6", errors)
        try:
            live_props = stored_properties(live)
        except ValueError as e:
            fail(f"{shipped_name}: parse error: {e}", errors)
            continue
        live_names = {p["name"] for p in live_props}
        expected = names | extra
        if live_names != expected:
            fail(
                f"{shipped_name}: V6 stored properties {sorted(live_names)} != V5 plus additions {sorted(expected)}",
                errors,
            )
        shipped_by = {p["name"]: p for p in shipped_props}
        for p in live_props:
            if p["name"] in shipped_by and p != shipped_by[p["name"]]:
                fail(
                    f"{shipped_name}: V6 property {p['name']} changed vs {SHIPPED}: {p} vs {shipped_by[p['name']]}",
                    errors,
                )
        if shipped_name in V6_FIELDS:
            live_by = {p["name"]: p for p in live_props}
            for fname, expect in V6_FIELDS[shipped_name].items():
                got = live_by.get(fname)
                if got is None:
                    fail(f"{shipped_name}: missing V6 field {fname}", errors)
                    continue
                if got["type"] != expect["type"] or got["default"] != expect["default"]:
                    fail(
                        f"{shipped_name}: {fname} must be `{expect['type']} = {expect['default']}`, got {got}",
                        errors,
                    )
                if got["attributes"]:
                    fail(f"{shipped_name}: {fname} must have no @Attribute/@Relationship, got {got['attributes']}", errors)

    if errors:
        print("check-schema-v5: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(
        f"check-schema-v5: OK — V5 matches {SHIPPED} (versionIdentifier 5.0.0; "
        "Drive, SavedRoute, PoliceSighting, SavedSegment property lists identical; "
        "no lapData or trackData on V5). "
        "V6 is V5 plus optional Drive.lapData (nil = no laps) and SavedRoute.trackData (nil = not a track). "
        "SwiftData store-open was not exercised (not available on Linux)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
