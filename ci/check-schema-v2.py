#!/usr/bin/env python3
"""Assert GhostLaneSchemaV2 model snapshots match the @Model files at 63241c6.

SwiftData cannot open a store on Linux, so this is a source-level check, not a
store-open test. Run from the repo root (or any cwd; the script finds the repo):

    python3 ci/check-schema-v2.py

Invoked by SchemaFreezeTests during `swift test`. Exit 0 on success, 1 on failure.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

SHIPPED = "63241c6"
# (shipped basename at 63241c6, V2 snapshot filename, V3-only stored properties)
MODELS = [
    ("Drive.swift", "DriveV2.swift", {"alternateGroupId", "splitMeters", "rejoinMeters"}),
    ("SavedRoute.swift", "SavedRouteV2.swift", set()),
    ("PoliceSighting.swift", "PoliceSightingV2.swift", set()),
    ("SavedSegment.swift", "SavedSegmentV2.swift", set()),
]

# Expected types/defaults for the V3-only Drive fields (optional, default nil).
V3_DRIVE_FIELDS = {
    "alternateGroupId": {"type": "UUID?", "default": "nil"},
    "splitMeters": {"type": "Double?", "default": "nil"},
    "rejoinMeters": {"type": "Double?", "default": "nil"},
}


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane" / "Models").is_dir():
            return p
    sys.exit("check-schema-v2: could not find the Ghost Lane repo root")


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
    """Parse stored `var` declarations, with any immediately preceding @Attribute / @Relationship."""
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
        # `var name: Type = default` or `var name: Type`
        vm = re.match(r"var\s+(\w+)\s*:\s*(.+)$", line)
        if vm:
            pname = vm.group(1)
            rest = vm.group(2).strip()
            # Skip computed properties (have `{` on this or next line, no default assignment
            # that's a stored default — stored props in this codebase always have `=`).
            if "{" in rest:
                # Computed (`var name: Type { ... }` or `var name: Type {`).
                pending_attrs = []
                idx += 1
                continue
            if "=" in rest:
                typ, default = [p.strip() for p in rest.split("=", 1)]
            else:
                # Computed on the next line: `var name: Type` / `{`.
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

    # V2 versionIdentifier at 63241c6 was Schema.Version(2, 0, 0) — must stay identical.
    shipped_schema = git_show(repo, f"{SHIPPED}:GhostLane/Models/GhostLaneSchema.swift")
    v2_id = re.search(
        r"enum GhostLaneSchemaV2: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )
    shipped_id = re.search(
        r"enum GhostLaneSchemaV2: VersionedSchema \{.*?static (?:let|var) versionIdentifier = ([^\n]+)",
        shipped_schema,
        re.S,
    )
    # At 63241c6 it is `static var` or `static let` — accept either in the shipped file,
    # but the live V2 enum must keep the exact shipped identifier *value*.
    if not v2_id or not shipped_id:
        fail("could not read V2 versionIdentifier", errors)
    elif v2_id.group(1).strip() != shipped_id.group(1).strip():
        fail(
            f"V2 versionIdentifier is {v2_id.group(1).strip()!r}, "
            f"shipped at {SHIPPED} was {shipped_id.group(1).strip()!r}",
            errors,
        )
    elif "Schema.Version(2, 0, 0)" not in v2_id.group(1).strip():
        fail(f"unexpected V2 versionIdentifier {v2_id.group(1).strip()!r}", errors)

    v3_id = re.search(
        r"enum GhostLaneSchemaV3: VersionedSchema \{.*?static let versionIdentifier = ([^\n]+)",
        schema,
        re.S,
    )
    if not v3_id or v3_id.group(1).strip() != "Schema.Version(3, 0, 0)":
        fail(
            f"V3 versionIdentifier must be Schema.Version(3, 0, 0), got "
            f"{v3_id.group(1).strip() if v3_id else 'missing'}",
            errors,
        )

    if "typealias GhostLaneCurrentSchema = GhostLaneSchemaV3" not in schema:
        fail("GhostLaneCurrentSchema must be GhostLaneSchemaV3", errors)

    if "GhostLaneSchemaV3.self" not in schema or "GhostLaneSchemaV2.self" not in schema:
        fail("migration plan schemas must include SchemaV2 and SchemaV3", errors)

    if not re.search(
        r"\.lightweight\(\s*fromVersion:\s*GhostLaneSchemaV2\.self\s*,\s*toVersion:\s*GhostLaneSchemaV3\.self\s*\)",
        schema,
    ):
        fail("migration plan must have .lightweight(fromVersion: SchemaV2, toVersion: SchemaV3)", errors)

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

    for shipped_name, v2_name, extra in MODELS:
        shipped = git_show(repo, f"{SHIPPED}:GhostLane/Models/{shipped_name}")
        v2_path = repo / "GhostLane" / "Models" / "V2" / v2_name
        if not v2_path.is_file():
            fail(f"missing V2 snapshot {v2_path}", errors)
            continue
        v2 = v2_path.read_text()
        try:
            shipped_ext = extension_block(shipped, "GhostLaneSchemaV2")
            v2_ext = extension_block(v2, "GhostLaneSchemaV2")
        except ValueError as e:
            fail(f"{v2_name}: {e}", errors)
            continue
        if v2_ext != shipped_ext:
            fail(f"{v2_name}: V2 extension body does not match {SHIPPED}:{shipped_name} exactly", errors)
        try:
            shipped_props = stored_properties(shipped)
            v2_props = stored_properties(v2)
        except ValueError as e:
            fail(f"{v2_name}: parse error: {e}", errors)
            continue
        if v2_props != shipped_props:
            fail(
                f"{v2_name}: V2 stored properties {v2_props!r} != {SHIPPED} {shipped_props!r}",
                errors,
            )
        names = {p["name"] for p in v2_props}
        leaked = names & extra
        if leaked:
            fail(f"{v2_name}: V2 must not contain {sorted(leaked)} (those belong on V3)", errors)

        # Live V3 is the frozen V2 properties plus the documented optional additions.
        live_name = shipped_name  # Drive.swift etc.
        live_path = repo / "GhostLane" / "Models" / live_name
        if not live_path.is_file():
            fail(f"missing live model {live_path}", errors)
            continue
        live = live_path.read_text()
        if "extension GhostLaneSchemaV3" not in live:
            fail(f"{live_name}: live model must be an extension of GhostLaneSchemaV3", errors)
        try:
            live_props = stored_properties(live)
        except ValueError as e:
            fail(f"{live_name}: parse error: {e}", errors)
            continue
        live_names = {p["name"] for p in live_props}
        expected = names | extra
        if live_names != expected:
            fail(
                f"{live_name}: V3 stored properties {sorted(live_names)} != V2 plus additions {sorted(expected)}",
                errors,
            )
        # Shared properties unchanged from 63241c6 / frozen V2.
        shipped_by = {p["name"]: p for p in shipped_props}
        for p in live_props:
            if p["name"] in shipped_by and p != shipped_by[p["name"]]:
                fail(
                    f"{live_name}: V3 property {p['name']} changed vs {SHIPPED}: {p} vs {shipped_by[p['name']]}",
                    errors,
                )
        if live_name == "Drive.swift":
            live_by = {p["name"]: p for p in live_props}
            for fname, expect in V3_DRIVE_FIELDS.items():
                got = live_by.get(fname)
                if got is None:
                    fail(f"{live_name}: missing V3 field {fname}", errors)
                    continue
                if got["type"] != expect["type"] or got["default"] != expect["default"]:
                    fail(
                        f"{live_name}: {fname} must be `{expect['type']} = {expect['default']}`, got {got}",
                        errors,
                    )
                if got["attributes"]:
                    fail(f"{live_name}: {fname} must have no @Attribute/@Relationship, got {got['attributes']}", errors)

    if errors:
        print("check-schema-v2: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(
        f"check-schema-v2: OK — V2 matches {SHIPPED} (versionIdentifier 2.0.0; "
        "Drive, SavedRoute, PoliceSighting, SavedSegment property lists identical; "
        "no alternateGroupId, splitMeters, or rejoinMeters on V2). "
        "V3 is V2 plus optional Drive.alternateGroupId, Drive.splitMeters and Drive.rejoinMeters. "
        "SwiftData store-open was not exercised (not available on Linux)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
