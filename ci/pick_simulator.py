#!/usr/bin/env python3
"""Print the UDID of an available iPhone simulator on the newest installed iOS runtime (>= 17).

Used by codemagic.yaml so we never hard-code a simulator name that a given Xcode image may lack.

    python3 ci/pick_simulator.py            # newest runtime, any regular iPhone (simulator-build unit tests)
    python3 ci/pick_simulator.py --six-one  # a 6.1-inch-class iPhone for screenshots (ios-ui-screenshots):
                                            # iPhone 16, then iPhone 17, 16e, 15, 14 on the newest runtime
    python3 ci/pick_simulator.py --six-nine # a 6.9-inch-class iPhone for App Store stills:
                                            # iPhone 16 Pro Max, then 17 / 18 Pro Max on the newest runtime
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
# True 6.9-inch class. iPhone 15 Pro Max is 6.7" and is not listed, so a 6.1" or 6.7"
# device cannot be chosen when --six-nine is set. --six-one is unchanged and wins if both
# flags are passed, so the existing 6.1-inch workflow cannot pick a Max by accident.
SIX_NINE = ["iPhone 16 Pro Max", "iPhone 17 Pro Max", "iPhone 18 Pro Max"]
six_one = "--six-one" in sys.argv[1:]
six_nine = (not six_one) and ("--six-nine" in sys.argv[1:])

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
            elif six_nine:
                if d["name"] not in SIX_NINE:
                    continue
                score = (-SIX_NINE.index(d["name"]), ver, d["name"])
            else:
                # Prefer plain "iPhone NN" / "Pro" over SE or other odd sizes; newest runtime first.
                score = (ver, "Pro" in d["name"] and "Max" not in d["name"], d["name"])
            candidates.append((score, d["udid"], d["name"], runtime))

if not candidates:
    kind = "6.1-inch " if six_one else ("6.9-inch " if six_nine else "")
    sys.exit("No available %siPhone simulator on iOS 17+ was found." % kind)

candidates.sort(reverse=True)
_, udid, name, runtime = candidates[0]
print("Using simulator: %s (%s)" % (name, runtime), file=sys.stderr)
print(udid)
