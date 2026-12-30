#!/usr/bin/env python3
"""Compares two trace_simulation runs. Exit 0 only when the simulation did exactly the same thing.

    python3 godot/tools/compare_traces.py before.json after.json
"""
from __future__ import annotations

import json
import sys
from typing import Any

SECTIONS: tuple[str, ...] = ("movers", "motion", "events", "cycles", "logs", "final", "player_path", "problems")


def compare(before: dict[str, Any], after: dict[str, Any]) -> list[str]:
    """Every difference in plain words; empty when the runs are identical."""
    found: list[str] = []
    for key in ("seed", "seconds", "power"):
        if before.get(key) != after.get(key):
            found.append(f"runs are not comparable: {key} {before.get(key)} against {after.get(key)}")
    old, new = before["manifest"], after["manifest"]
    for key in ("counts", "ticks_per_second", "player", "physics_settings"):
        if old[key] != new[key]:
            found.append(f"manifest {key} differs: {old[key]} -> {new[key]}"[:400])
    for key in ("bodies", "joints"):
        gone, added = list(old[key]), []
        for item in new[key]:
            if item in gone:
                gone.remove(item)
            else:
                added.append(item)
        if gone or added:
            found.append(f"manifest {key}: {len(gone)} removed or changed, {len(added)} new. First: {(gone or added)[0][:300]}")
    for key in SECTIONS:
        if before[key] == after[key]:
            continue
        where = ""
        if isinstance(before[key], list) and isinstance(after[key], list):
            index = next((i for i, (a, b) in enumerate(zip(before[key], after[key])) if a != b), min(len(before[key]), len(after[key])))
            where = f" from entry {index} of {len(before[key])}/{len(after[key])}"
        found.append(f"{key} differs{where}")
    return found


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    with open(sys.argv[1], encoding="utf-8") as handle:
        before = json.load(handle)
    with open(sys.argv[2], encoding="utf-8") as handle:
        after = json.load(handle)
    found = compare(before, after)
    if found:
        print("DIFFERENT")
        for line in found:
            print(" -", line)
        return 1
    print(f"IDENTICAL: {len(before['manifest']['bodies'])} bodies, {len(before['manifest']['joints'])} joints, "
          f"{before['movers']} moving bodies hashed over {before['seconds']} s, {len(before['events'])} events, "
          f"{len(before['cycles'])} cycle edges, 4 controller logs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
