#!/usr/bin/env python3
"""Fail if two Swift files in the same target share a basename.

Xcode emits "Multiple commands produce .../Objects-normal/arm64/Foo.stringsdata"
when one target compiles two files named Foo.swift. Run from the repo root
(or any cwd; the script finds the repo):

    python3 ci/check-unique-swift-basenames.py

Invoked by UniqueSwiftBasenamesTests during `swift test`, and by the
simulator-build workflow in codemagic.yaml.
"""

from __future__ import annotations

import sys
from collections import defaultdict
from pathlib import Path

# Folder on disk for each Xcode target (matches project.yml and generate_xcodeproj.py).
TARGETS = {
    "GhostLane": "GhostLane",
    "GhostLaneTests": "GhostLaneTests",
}

SKIP_DIR_NAMES = {".build", "DerivedData", ".git", "__pycache__", "build"}


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir() and (p / "GhostLaneTests").is_dir():
            return p
    sys.exit("check-unique-swift-basenames: could not find the Ghost Lane repo root")


def swift_files(folder: Path) -> list[Path]:
    out = []
    for path in folder.rglob("*.swift"):
        if any(part in SKIP_DIR_NAMES for part in path.parts):
            continue
        out.append(path)
    return out


def duplicates(files: list[Path], root: Path) -> dict[str, list[str]]:
    by_name: dict[str, list[str]] = defaultdict(list)
    for path in files:
        by_name[path.name].append(str(path.relative_to(root)))
    return {name: paths for name, paths in sorted(by_name.items()) if len(paths) > 1}


def main() -> int:
    repo = repo_root()
    errors: list[str] = []
    for target, folder in TARGETS.items():
        path = repo / folder
        if not path.is_dir():
            errors.append(f"{target}: missing folder {path}")
            continue
        files = swift_files(path)
        dups = duplicates(files, repo)
        if dups:
            for name, paths in dups.items():
                listed = ", ".join(paths)
                errors.append(f"{target}: duplicate basename {name!r}: {listed}")
    if errors:
        print("check-unique-swift-basenames: FAILED")
        for e in errors:
            print(f"  - {e}")
        return 1
    counts = {t: len(swift_files(repo / f)) for t, f in TARGETS.items()}
    print(
        "check-unique-swift-basenames: OK — no duplicate Swift basenames in "
        + ", ".join(f"{t} ({n} files)" for t, n in counts.items())
        + "."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
