#!/usr/bin/env python3
"""Print the UDID of an available iPhone simulator on the newest installed iOS runtime (>= 17).

Used by codemagic.yaml so we never hard-code a simulator name that a given Xcode image may lack.

    python3 ci/pick_simulator.py            # newest runtime, any regular iPhone (simulator-build unit tests)
    python3 ci/pick_simulator.py --six-one  # a 6.1-inch-class iPhone for screenshots (ios-ui-screenshots):
                                            # iPhone 16, then iPhone 17, 16e, 15, 14 on the newest runtime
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

SIX_ONE = ["iPhone 16", "iPhone 17", "iPhone 16e", "iPhone 15", "iPhone 14"]
six_one = "--six-one" in sys.argv[1:]

candidates = []
for runtime, devs in devices.items():
    ver = runtime_version(runtime)
    if ver is None or ver[0] < 17:
        continue
    for d in devs:
        if d.get("isAvailable", True) and d["name"].startswith("iPhone"):
            if six_one:
                if d["name"] not in SIX_ONE:
                    continue
                # Earlier in SIX_ONE wins, then the newest runtime.
                score = (-SIX_ONE.index(d["name"]), ver, d["name"])
            else:
                # Prefer plain "iPhone NN" / "Pro" over SE or other odd sizes; newest runtime first.
                score = (ver, "Pro" in d["name"] and "Max" not in d["name"], d["name"])
            candidates.append((score, d["udid"], d["name"], runtime))

if not candidates:
    sys.exit("No available %siPhone simulator on iOS 17+ was found." % ("6.1-inch " if six_one else ""))

candidates.sort(reverse=True)
_, udid, name, runtime = candidates[0]
print("Using simulator: %s (%s)" % (name, runtime), file=sys.stderr)
print(udid)
