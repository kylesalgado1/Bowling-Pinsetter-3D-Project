#!/usr/bin/env python3
"""Run the game GUT suite one script per process, in parallel, and compare it with a baseline.

run_tests.sh runs every script in one Godot process. That is the gate for a single change, but it
takes a long time, and one stuck scene hides the scripts after it. This runner starts each
tests/game/test_*.gd in its own headless Godot process (fixed 120 Hz, like run_tests.sh), then
runs any failing test again alone in a fresh process. The result is one JSON file with the status
of every test, which can be compared with an earlier one:

    godot/tests/run_regression.py --out baseline.json
    godot/tests/run_regression.py --out after.json --compare baseline.json

Exit status 0 means no test is worse than in the baseline (or, without --compare, that every test
passed). A test that already failed in the baseline is reported, never hidden.

Every process gets its own HOME, so user:// (saves, settings) never touches the player's files.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

PROJECT = Path(__file__).resolve().parents[1]
LOAD_ERRORS = ("Parse Error", "Failed to load script", "Ignoring script", "Nothing was run")
RANK = {"pass": 0, "pass_alone": 0, "pending": 1, "fail": 2, "not_run": 3}


def godot_binary() -> Path:
    override = os.environ.get("GODOT")
    if override:
        return Path(override)
    cache = Path(os.environ.get("BOWLINGSIM_CACHE", Path.home() / ".cache" / "bowlingsim2027"))
    if sys.platform == "darwin":
        return cache / "godot-4.7.2" / "Godot.app" / "Contents" / "MacOS" / "Godot"
    return cache / "godot-4.7.2" / "Godot_v4.7.2-stable_linux.x86_64"


def start_backend(repo: Path, log: Path) -> tuple[subprocess.Popen[bytes], str]:
    """The assistant backend with the offline provider: no key, no network."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = int(probe.getsockname()[1])
    # All test processes ask as one caller, so the pace of questions is raised for them.
    env = {**os.environ, "ANTHROPIC_API_KEY": "", "GEMINI_API_KEY": "", "BOWLINGSIM_PROVIDER": "offline", "BOWLINGSIM_DATABASE_URL": "",
           "BOWLINGSIM_CHATS_PER_MINUTE": "6000"}
    process = subprocess.Popen(
        [str(repo / ".venv/bin/python"), "-m", "uvicorn", "backend.api.app:app", "--host", "127.0.0.1", "--port", str(port)],
        cwd=repo,
        env=env,
        stdout=log.open("wb"),
        stderr=subprocess.STDOUT,
    )
    url = f"http://127.0.0.1:{port}"
    for _ in range(150):
        try:
            with urllib.request.urlopen(f"{url}/health", timeout=1.0):
                return process, url
        except (urllib.error.URLError, OSError):
            time.sleep(0.2)
    process.terminate()
    raise SystemExit(f"The assistant backend did not start; see {log}")


def run_gut(project: Path, script: str, work: Path, url: str, timeout_s: float, test: str = "") -> tuple[dict[str, str], float, str]:
    """Run one script (or one of its tests). Returns {test: status}, seconds and an error note."""
    tag = script + (f"--{test}" if test else "")
    home = work / "home" / tag
    home.mkdir(parents=True, exist_ok=True)
    report = work / f"{tag}.xml"
    log = work / f"{tag}.log"
    env = {
        **os.environ,
        "HOME": str(home),
        "XDG_DATA_HOME": str(home / "data"),
        "XDG_CONFIG_HOME": str(home / "config"),
        "XDG_CACHE_HOME": str(home / "cache"),
        "BOWLINGSIM_FAULT_SETTINGS": "user://gut_fault_settings.json",
        "BOWLINGSIM_TEST_BACKEND_URL": url,
        "BOWLINGSIM_TELEMETRY": "0",
    }
    command = [
        str(godot_binary()), "--headless", "--fixed-fps", "120", "--path", str(project),
        "-s", "addons/gut/gut_cmdln.gd", "-gdir=res://tests/game", "-ginclude_subdirs",
        "-gprefix=test_", "-gsuffix=.gd", "-gexit", "-glog=1", "-gdisable_colors",
        f"-gselect={script}.gd", f"-gjunit_xml_file={report}",
    ]
    if test:
        command.append(f"-gunit_test_name={test}")
    started = time.monotonic()
    note = ""
    with log.open("wb") as sink:
        try:
            subprocess.run(command, env=env, stdout=sink, stderr=subprocess.STDOUT, timeout=timeout_s, check=False)
        except subprocess.TimeoutExpired:
            note = f"timed out after {timeout_s:.0f} s"
    seconds = time.monotonic() - started
    shutil.rmtree(home, ignore_errors=True)
    text = log.read_text(errors="replace")
    for marker in LOAD_ERRORS:
        if marker in text:
            note = note or marker
    results: dict[str, str] = {}
    if report.is_file():
        for case in ET.parse(report).getroot().iter("testcase"):
            name = case.get("name", "?")
            status = "pass"
            if case.find("failure") is not None or case.get("status") == "fail":
                status = "fail"
            elif case.find("skipped") is not None or case.get("status") in ("pending", "skipped"):
                status = "pending"
            elif case.get("status") == "no asserts":
                status = "pending"
            results[name] = status
    elif not note:
        note = "no report was written"
    return results, seconds, note


def run_script(project: Path, script: str, work: Path, url: str, timeout_s: float) -> dict[str, Any]:
    results, seconds, note = run_gut(project, script, work, url, timeout_s)
    for name in [n for n, status in results.items() if status == "fail"]:
        alone, extra, _ = run_gut(project, script, work, url, timeout_s, name)
        seconds += extra
        if alone.get(name) == "pass":
            results[name] = "pass_alone"
    return {"seconds": round(seconds, 1), "note": note, "tests": results}


def declared_tests(path: Path) -> list[str]:
    return [line.split("(")[0].removeprefix("func ").strip() for line in path.read_text().splitlines() if line.startswith("func test_")]


def compare(before: dict[str, dict[str, Any]], after: dict[str, dict[str, Any]]) -> list[str]:
    worse: list[str] = []
    for script, entry in before.items():
        new_tests = after.get(script, {}).get("tests", {})
        for name, status in entry["tests"].items():
            now = new_tests.get(name, "not_run")
            if RANK[now] > RANK[status]:
                worse.append(f"{script}#{name}: {status} -> {now}")
    return worse


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", type=Path, default=PROJECT, help="Godot project to test (default: this one)")
    parser.add_argument("--out", type=Path, required=True, help="JSON result file")
    parser.add_argument("--compare", type=Path, help="earlier result file; only a worse test fails the run")
    parser.add_argument("--select", default="", help="only scripts whose name contains one of these comma-separated words")
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 4) * 2 // 3))
    parser.add_argument("--timeout", type=float, default=2400.0, help="seconds for one process")
    parser.add_argument("--logs", type=Path, help="keep the logs in this folder")
    args = parser.parse_args()

    project = args.project.resolve()
    scripts = sorted(p.stem for p in (project / "tests/game").glob("test_*.gd"))
    words = [w for w in args.select.split(",") if w]
    if words:
        scripts = [s for s in scripts if any(w in s for w in words)]
    if not scripts:
        print("No test script matches.", file=sys.stderr)
        return 2
    work = args.logs.resolve() if args.logs else Path(tempfile.mkdtemp(prefix="bowlingsim-regression."))
    work.mkdir(parents=True, exist_ok=True)
    backend, url = start_backend(project.parent, work / "backend.log")
    results: dict[str, dict[str, Any]] = {}
    started = time.monotonic()
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
            jobs = {pool.submit(run_script, project, s, work, url, args.timeout): s for s in scripts}
            for job in concurrent.futures.as_completed(jobs):
                script = jobs[job]
                entry = job.result()
                tests: dict[str, str] = entry["tests"]
                for name in declared_tests(project / "tests/game" / f"{script}.gd"):
                    tests.setdefault(name, "not_run")
                results[script] = entry
                bad = [f"{n} ({s})" for n, s in tests.items() if s in ("fail", "not_run")]
                state = "ok  " if not bad and not entry["note"] else "FAIL"
                print(f"{state} {len(results):3}/{len(scripts)} {script} {len(tests)} tests {entry['seconds']} s {entry['note']} {'; '.join(bad)}", flush=True)
    finally:
        backend.terminate()
        backend.wait(timeout=20)
    counts: dict[str, int] = {}
    for entry in results.values():
        for status in entry["tests"].values():
            counts[status] = counts.get(status, 0) + 1
    payload = {"counts": counts, "wall_seconds": round(time.monotonic() - started, 1), "scripts": dict(sorted(results.items()))}
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(payload, indent=1) + "\n")
    print(f"{sum(counts.values())} tests: {counts} in {payload['wall_seconds']} s. Written to {args.out}")
    if args.compare:
        worse = compare(json.loads(args.compare.read_text())["scripts"], results)
        for line in worse:
            print(f"WORSE {line}")
        if words:
            worse = [w for w in worse if w.split("#")[0] in results]
        print("No test is worse than the baseline." if not worse else f"{len(worse)} tests are worse than the baseline.")
        return 1 if worse else 0
    return 1 if counts.get("fail") or counts.get("not_run") else 0


if __name__ == "__main__":
    raise SystemExit(main())
