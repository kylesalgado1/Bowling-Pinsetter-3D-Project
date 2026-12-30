#!/usr/bin/env python3
"""Plays the recorded scenarios again and compares them, bit for bit, with the recordings in tests/baseline.

    godot/tests/run_physics_regression.py                     # about two minutes; exit status 0 when nothing differs
    godot/tests/run_physics_regression.py --out report.json   # the same with a file for the records
    godot/tests/run_physics_regression.py --keep traces       # keeps the new recordings
    godot/tests/run_physics_regression.py --record traces     # makes a new set of baselines, see below

A recording holds the pose and the velocity of all 993 moving bodies in every physics tick (as one checksum
for each second), every contact, event, machine phase and fault with its tick, the logs of the four
controllers, the player's path, and the shape, mass, friction and mask of every body and joint.

The recordings guard against changes made after 2026-12-30. On that day the pit, the ball door, the grippers,
the count arm, the elevator and the hand were changed for the last seven failing game tests, as allowed
(docs/reports/GAME_SUITE_REPAIR.md), and all four were made anew. The two service rounds were made once more later that
day, because pins of a swept rack had opened a ball door in them. That is fixed. ``*_early`` load the next rack into the
table early, as the machines did before the redesign.

``before_pit/`` keeps the four recordings from before that. They come from 2026-12-25, when the ball got a
weight block and oil on its surface, so that every throw rolls differently. Their early bowling run throws at
73% power, because at 75% a pin jammed the shark then and the second ball could not be thrown.

``before_ball/`` keeps the recordings from before the new ball. The two called ``*_before`` come from the project before
the redesign. The version just before the new ball still matched all of them, so the redesign and the pin
drag changed nothing. Against the new ball the bodies, joints and settings are still equal, and the events
are equal until the thrown ball reaches the photocell, two ticks sooner than it did.

``before_held_ball/`` keeps the ``bowling`` recording from before a held ball gave way to the pins behind it
(later on 2026-12-25, see EJ in docs/PHYSICS.md). A pin holds a ball there on lanes 03/04 and
later on 01/02. The motion differs from second 7 on, and BA comes 3 to 7 ticks sooner. The other three
recordings stayed identical.

The last run throws the ball a little harder. It has to differ, or the comparison would prove nothing.

The arithmetic of the physics engine is only repeatable on the same kind of processor with the same build
of Godot. The baselines were made on an Apple M5 Pro with Godot 4.7.2. Elsewhere, check out a version that
is known to be good, make its recordings with --record and compare with --baseline.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import gzip
import json
import os
import platform
import subprocess
import sys
import tempfile
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

PROJECT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(PROJECT / "tools"), str(PROJECT / "tests")]

from compare_traces import compare  # noqa: E402
from run_regression import godot_binary  # noqa: E402

BASELINE = Path(__file__).resolve().parent / "baseline"
TICKS = 120
Trace = dict[str, Any]


@dataclass(frozen=True)
class Run:
    name: str
    scene: str
    flags: tuple[str, ...]
    baseline: str
    same: bool = True


RUNS = (
    Run("bowling, with the next rack in the table early", "trace_simulation", ("--loads-early",), "bowling_early"),
    Run("repair and service round, with the next rack in the table early", "trace_service", ("--loads-early",), "service_early"),
    Run("bowling, with the next rack waiting above the table", "trace_simulation", (), "bowling"),
    Run("repair and service round, with the next rack waiting above the table", "trace_service", (), "service"),
    Run("bowling, while the assistant shows things all the time", "trace_simulation", ("--assistant",), "bowling"),
    Run("counter-check: a harder throw", "trace_simulation", ("--loads-early", "--power=0.76"), "bowling_early", same=False),
)


def events(*names: str) -> Callable[[Trace], Any]:
    return lambda trace: [event for event in trace["events"] if event[1] in names]


def stances(which: int) -> Callable[[Trace], Any]:
    """The ticks where a stance began and ended, and where the player was in each second in between."""

    def pick(trace: Trace) -> Any:
        changes = [(event[0], event[2].strip("[]").split(", ")[which] == "true") for event in trace["events"] if event[1] == "stance"]
        turns = [(tick, on) for index, (tick, on) in enumerate(changes) if on != (index > 0 and changes[index - 1][1])]
        spots = [(second, spot) for second, spot in enumerate(trace["player_path"]) if [on for tick, on in turns if tick <= second * TICKS][-1:] == [True]]
        return [turns, spots]

    return pick


# What the project brief wants to see unchanged, and the parts of the recordings that show it.
ASPECTS: tuple[tuple[str, Callable[[Trace], Any]], ...] = (
    ("Machine cycle consistency", lambda t: [t["cycles"], events("pinsetter_cycle_changed", "motion_completed", "set_pins", "ready_to_bowl")(t)]),
    ("Collision behaviour", lambda t: [t["manifest"]["bodies"], t["manifest"]["joints"], t["manifest"]["physics_settings"], [second["contacts"] for second in t["motion"]], events("cushion_hit")(t)]),
    ("Sensor activation timing", events("contact", "switch_changed", "elevator_pulsed", "pin_count_pulsed", "ball_detected", "pin_loaded")),
    ("Mechanical movement", lambda t: t["motion"]),
    ("Machine state transitions", lambda t: [events("machine_phase", "machine_state_changed", "partner_machine_state_changed", "component_state_changed")(t), t["logs"], t["final"]]),
    ("Error triggering conditions", events("machine_fault", "fault_raised", "display_changed", "trouble_light_changed", "verification_changed", "controller_reset")),
    ("Player movement", lambda t: [t["manifest"]["player"], t["player_path"], events("player_role_changed", "stance")(t)]),
    ("Sideways traversal", stances(0)),
    ("Ladder interactions", stances(3)),
    ("Maintenance accessibility", events("interaction_result", "component_interacted", "repair_step_validated", "mechanic_stop_switch_changed", "main_power_switch_changed", "safety_controller_changed")),
)


def size(part: Any) -> int:
    """How many recorded values a part holds."""
    return sum(map(size, part)) if isinstance(part, list | tuple) else sum(map(size, part.values())) if isinstance(part, dict) else 1


def play(run: Run, godot: Path, folder: Path, home: Path) -> tuple[Trace, float]:
    out = folder / f"{run.scene}{''.join(run.flags)}.json"
    began = time.monotonic()
    done = subprocess.run(
        [str(godot), "--headless", "--fixed-fps", "120", "--path", str(PROJECT), f"res://tools/{run.scene}.tscn", "--", f"--out={out}", *run.flags],
        capture_output=True, text=True, env={**os.environ, "HOME": str(home), "BOWLINGSIM_TELEMETRY": "0"}, timeout=900, check=False,
    )  # fmt: skip
    if not out.exists():
        raise SystemExit(f"{run.name}: no recording\n{done.stdout[-1500:]}\n{done.stderr[-1500:]}")
    trace: Trace = json.loads(out.read_text(encoding="utf-8"))
    return trace, time.monotonic() - began


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--baseline", type=Path, default=BASELINE)
    parser.add_argument("--record", type=Path, metavar="FOLDER", help="write the recordings of this version as baselines and compare nothing")
    parser.add_argument("--keep", type=Path, metavar="FOLDER", help="keep the new recordings")
    parser.add_argument("--out", type=Path, help="write the result as JSON")
    parser.add_argument("--jobs", type=int, default=6)
    options = parser.parse_args(argv)
    godot = godot_binary()
    runs = [run for run in RUNS if run.same and "--assistant" not in run.flags] if options.record else list(RUNS)
    with tempfile.TemporaryDirectory(prefix="bowlingsim-traces-") as temporary, concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        folder = (options.keep or Path(temporary)).resolve()
        folder.mkdir(parents=True, exist_ok=True)
        homes = [Path(temporary) / f"home{index}" for index in range(len(runs))]
        for home in homes:
            home.mkdir()
        played = list(pool.map(lambda pair: play(pair[0], godot, folder, pair[1]), zip(runs, homes, strict=True)))

    if options.record:
        options.record.mkdir(parents=True, exist_ok=True)
        for run, (trace, _) in zip(runs, played, strict=True):
            # Without a time in it, so that the same recording gives the same file.
            (options.record / f"{run.baseline}.json.gz").write_bytes(gzip.compress(json.dumps({**trace, "timing": {}}, separators=(",", ":")).encode(), 9, mtime=0))
            print("recorded", options.record / f"{run.baseline}.json.gz")
        return 0

    report: dict[str, Any] = {"computer": f"{platform.system()} {platform.release()} {platform.machine()}", "runs": [], "aspects": {}}
    failed = False
    compared: list[tuple[Trace, Trace]] = []
    for run, (trace, seconds) in zip(runs, played, strict=True):
        with gzip.open(options.baseline / f"{run.baseline}.json.gz", "rt", encoding="utf-8") as stored:
            before: Trace = json.load(stored)
        found = compare(before, trace)
        # Another strength of the throw is the point of the counter-check. What follows from it is what counts.
        found = [line for line in found if not line.startswith("runs are not comparable")] if not run.same else found
        good = bool(found) != run.same
        failed |= not good
        report["runs"].append({"name": run.name, "expected": "the same" if run.same else "different", "found": found, "good": good, "seconds": trace["seconds"],
                               "events": len(trace["events"]), "cycle_edges": len(trace["cycles"]), "moving_bodies": trace["movers"], "wall_seconds": round(seconds, 1)})  # fmt: skip
        print(f"{'ok  ' if good else 'FAIL'} {run.name}: {'different, as it has to be' if not run.same and good else 'identical' if good else 'NOT as expected'}"
              f" ({trace['seconds']} s, {len(trace['events'])} events, {trace['movers']} moving bodies)")  # fmt: skip
        for line in found if not good else ():
            print("      ", line[:300])
        if run.same:
            compared.append((before, trace))
    print()
    for name, pick in ASPECTS:
        parts = [(pick(before), pick(after)) for before, after in compared]
        same = all(before == after for before, after in parts)
        values = sum(size(after) for _, after in parts)
        failed |= not same or values == 0
        report["aspects"][name] = {"same": same, "values": values}
        print(f"{'ok  ' if same and values else 'FAIL'} {name}: {values:,} recorded values {'identical' if same else 'NOT identical'}")
    if options.out:
        options.out.write_text(json.dumps(report, indent=1), encoding="utf-8")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
