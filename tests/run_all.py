#!/usr/bin/env python3
"""Runs the test suites of every part and says in one table which passed.

    tests/run_all.py                      # everything but the two long ones, a few minutes
    tests/run_all.py game integration     # only these
    tests/run_all.py all --logs logs      # everything, about half an hour, and keeps the output

| Part        | What it proves                                                                 | Needs |
|-------------|--------------------------------------------------------------------------------|-------|
| contract    | Data files, component ids and citations keep to the shared contracts            | .venv |
| backend     | The service, the database, the search, the checks of the assistant              | .venv, the database for a third of it |
| native      | The Rust controller and the C++ mechanics                                       | cargo, a C++20 compiler |
| core        | The logic core in GDScript                                                      | Godot |
| physics     | The recorded scenarios are bit for bit what the stored recordings hold          | Godot |
| game        | The game suite, and no test is worse than before the redesign                   | Godot |
| integration | The real game with the real service, and what happens when a piece breaks       | Godot, .venv, the database |

Without PostgreSQL the tests that need it are skipped, and the table says how many. Exit status 0 means
that everything that was asked for has passed.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile
import time
from collections.abc import Sequence
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
PYTHON = str(REPO / ".venv" / "bin" / "python")
QUICK = ("contract", "backend", "native", "core", "physics")
LONG = ("game", "integration")


def commands(part: str, logs: Path) -> list[tuple[str, list[str], Path]]:
    """What a part runs. The entries of one list may run at the same time."""
    unit = [PYTHON, "-W", "ignore", "-m", "unittest"]
    match part:
        case "contract":
            return [("contract", [*unit, "discover", "-s", "tests/contract", "-t", "."], REPO)]
        case "backend":
            return [(path.stem, [*unit, f"backend.tests.{path.stem}"], REPO) for path in sorted((REPO / "backend" / "tests").glob("test_*.py"))]
        case "native":
            return [("rust", ["cargo", "test", "--locked"], REPO / "native"), ("c++", ["bash", "physics/test.sh"], REPO / "native")]
        case "core":
            return [("core", ["bash", "godot/tests/core/run_tests.sh"], REPO)]
        case "physics":
            return [("physics", [sys.executable, "godot/tests/run_physics_regression.py", "--out", str(logs / "physics.json")], REPO)]
        case "game":
            baseline = "godot/tests/baseline/suite_before.json"
            return [("game", [sys.executable, "godot/tests/run_regression.py", "--out", str(logs / "game.json"), "--compare", baseline, "--logs", str(logs / "game")], REPO)]
        case "integration":
            return [(name, [*unit, f"tests.integration.{name}"], REPO) for name in ("test_game_link", "test_failures")]
    raise ValueError(part)


def counted(text: str) -> tuple[int, int]:
    """How many tests ran and how many of them were skipped, in the words of unittest, GUT, cargo and run_regression."""
    ran = sum(int(number) for number in re.findall(r"^Ran (\d+) tests?", text, re.MULTILINE))
    ran += sum(int(number) for number in re.findall(r"^test result: \w+\. (\d+) passed", text, re.MULTILINE))
    ran += sum(int(number) for number in re.findall(r"^Passing Tests\s+(\d+)", re.sub(r"\x1b\[[0-9;]*m", "", text), re.MULTILINE))
    ran += sum(int(number) for number in re.findall(r"^(\d+) tests: \{", text, re.MULTILINE))
    ran += len(re.findall(r"^(?:ok  |FAIL) .+(?:: (?:identical|different, as it has to be|NOT as expected) \(|recorded values (?:NOT )?identical$)", text, re.MULTILINE))
    return ran, sum(int(number) for number in re.findall(r"skipped=(\d+)", text))


def run(name: str, command: Sequence[str], folder: Path, log: Path) -> tuple[bool, int, int]:
    done = subprocess.run(command, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env={**os.environ, "PYTHONPATH": str(REPO)}, check=False)
    log.write_text(done.stdout, encoding="utf-8")
    if done.returncode:
        print(f"     {name} failed, see {log}", flush=True)
    return done.returncode == 0, *counted(done.stdout)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("parts", nargs="*", metavar="part", help=f"{', '.join((*QUICK, *LONG))} or all; by default {', '.join(QUICK)}")
    parser.add_argument("--logs", type=Path)
    parser.add_argument("--jobs", type=int, default=6, help="test files of the backend at the same time")
    options = parser.parse_args(argv)
    parts = (*QUICK, *LONG) if "all" in options.parts else tuple(options.parts) or QUICK
    if unknown := set(parts) - {*QUICK, *LONG}:
        parser.error(f"unknown: {', '.join(sorted(unknown))}")
    logs = (options.logs or Path(tempfile.mkdtemp(prefix="bowlingsim-tests-"))).resolve()
    logs.mkdir(parents=True, exist_ok=True)
    lines, good = [], True
    for part in parts:
        began = time.monotonic()
        # The two programs of the integration tests start a database and a game each, one after the other.
        with concurrent.futures.ThreadPoolExecutor(options.jobs if part == "backend" else 1) as pool:
            jobs = [pool.submit(run, name, command, folder, logs / f"{part}-{name}.txt") for name, command, folder in commands(part, logs)]
            results = [job.result() for job in jobs]
        passed, ran, skipped = all(result[0] for result in results), sum(result[1] for result in results), sum(result[2] for result in results)
        good &= passed
        lines.append(f"{'ok  ' if passed else 'FAIL'} {part:12s} {f'{ran} tests' if ran else '':12s} {f'{skipped} skipped' if skipped else '':12s} {time.monotonic() - began:5.0f} s")
        print(lines[-1], flush=True)
    print(f"\nOutput: {logs}")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
