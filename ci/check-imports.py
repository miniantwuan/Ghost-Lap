#!/usr/bin/env python3
"""Fail if an app .swift file imports no framework that provides Foundation types.

Xcode fails with "cannot find type 'UUID' in scope" when a file imports only
SwiftData (118e6b0, SegmentCleanup.swift). Every non-test Swift file under
GhostLane/ must import at least one of the frameworks below. Run from any cwd:

    python3 ci/check-imports.py

Invoked by the simulator-build workflow in codemagic.yaml.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

REQUIRED_ANY = {"Foundation", "SwiftUI", "UIKit", "MapKit", "CoreLocation", "Combine", "AppIntents"}
SKIP_DIR_NAMES = {".build", "DerivedData", ".git", "__pycache__", "build"}
IMPORT_RE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:struct|class|enum|protocol|typealias|func|var|let)\s+)?([A-Za-z_][A-Za-z0-9_]*)", re.M)


def repo_root() -> Path:
    here = Path(__file__).resolve()
    for p in [here.parent] + list(here.parents):
        if (p / ".git").exists() and (p / "GhostLane").is_dir():
            return p
    sys.exit("check-imports: could not find the Ghost Lane repo root")


def imports(text: str) -> set[str]:
    return set(IMPORT_RE.findall(text))


def main() -> int:
    repo = repo_root()
    files = [
        p for p in sorted((repo / "GhostLane").rglob("*.swift"))
        if not any(part in SKIP_DIR_NAMES for part in p.parts)
        and not p.stem.endswith("Tests")
    ]
    bad = [str(p.relative_to(repo)) for p in files
           if not imports(p.read_text(encoding="utf-8")) & REQUIRED_ANY]
    if bad:
        print("check-imports: FAILED. These files import none of "
              + ", ".join(sorted(REQUIRED_ANY)) + " (add `import Foundation`):")
        for b in bad:
            print(f"  - {b}")
        return 1
    print(f"check-imports: OK, all {len(files)} GhostLane .swift files import a Foundation-providing framework.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
