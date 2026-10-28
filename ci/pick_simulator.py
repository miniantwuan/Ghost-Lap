#!/usr/bin/env python3
"""Print the UDID of an available iPhone simulator on the newest installed iOS runtime (>= 17).

Used by codemagic.yaml so we never hard-code a simulator name that a given Xcode image may lack.
"""
import json
import re
import subprocess
import sys

raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
devices = json.loads(raw)["devices"]

def runtime_version(key):
    m = re.search(r"iOS-(\d+)-(\d+)", key)
    return (int(m.group(1)), int(m.group(2))) if m else None

candidates = []
for runtime, devs in devices.items():
    ver = runtime_version(runtime)
    if ver is None or ver[0] < 17:
        continue
    for d in devs:
        if d.get("isAvailable", True) and d["name"].startswith("iPhone"):
            # Prefer plain "iPhone NN" / "Pro" over SE or other odd sizes; newest runtime first.
            score = (ver, "Pro" in d["name"] and "Max" not in d["name"], d["name"])
            candidates.append((score, d["udid"], d["name"], runtime))

if not candidates:
    sys.exit("No available iPhone simulator on iOS 17+ was found.")

candidates.sort(reverse=True)
_, udid, name, runtime = candidates[0]
print("Using simulator: %s (%s)" % (name, runtime), file=sys.stderr)
print(udid)
