#!/usr/bin/env python3
"""Measures one or more project folders the same way and writes one JSON file for each.

    python3 godot/tools/run_benchmark.py --project before=/path/godot --project after=godot@high --out results

A project may name its own graphics preset after an @ sign, so several presets can be compared in one go.
A second @ draws the interface over the picture too, with the instruments that follow it open:
rail=godot@medium@ and open=godot@medium@1,4,5. The word "ask" among them opens the assistant and lets
it answer without a pause: answering=godot@medium@ask. The answers come from a small server in this
script at the pace of a real one, so the game's own cost is measured and not that of a language model.
With --backend the questions go to a real backend instead. The word "marks" shows what the assistant can
point at: marked=godot@medium@ask,marks.

- graphics: tools/benchmark_graphics, minimised because it draws without its window, with the game's CPU and memory use and the GPU's
  utilisation sampled from outside twice a second (Metal gives no per-frame GPU time);
- physics: tools/trace_simulation headless at a fixed step with its recorder off: the main-thread
  cost of a tick with all four lanes working and nothing drawn;
- work: the instructions that the processor carries out for one drawn frame, on a Mac. Every run draws the
  same frames at a fixed step, two physics steps in each. Other programs make a run slower and leave this number alone, so a small
  difference can be seen on a busy computer. It says nothing about the graphics chip;
- share: what the assistant takes of the frame rate. One run shows it and puts it away in turn, --pairs times.
  Neighbouring samples meet the same other programs, so their difference holds on a busy computer too.

Runs alternate between the projects (before, after, before, after) so a slow drift of the machine
affects both. Nothing else heavy should be running. As that cannot be promised, every run is stamped
with the work other programs did just before and just after it, a run waits (up to --patience
seconds) for the machine to calm down, and a run made beside more than --other-cpu percent of other
work is marked "disturbed" and left out of the summary. The user's saves are never touched: each
run gets its own home folder.
"""
from __future__ import annotations

import argparse
import ctypes
import http.server
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

ENGINE = Path.home() / ".cache/bowlingsim2027/godot-4.7.2/Godot.app/Contents/MacOS/Godot"


def gpu_use() -> float | None:
    """The GPU's utilisation in percent, on a Mac; None elsewhere."""
    try:
        text = subprocess.run(["ioreg", "-r", "-d", "1", "-w", "0", "-c", "IOAccelerator"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    found = re.search(r'"Device Utilization %"=(\d+)', text)
    return float(found.group(1)) if found else None


def other_work() -> dict[str, float]:
    """What the rest of the machine is doing: CPU percent (100 is one core), GPU percent, load."""
    text = subprocess.run(["ps", "-Ao", "%cpu="], capture_output=True, text=True).stdout.split()
    return {"cpu_percent": sum(float(value) for value in text), "gpu_percent": gpu_use() or 0.0, "load": os.getloadavg()[0]}


def wait_for_calm(limit: float, patience: float) -> dict[str, float]:
    """Waits until other programs use less than `limit` percent CPU twice in a row, or patience ends."""
    until = time.monotonic() + patience
    calm = 0
    while True:
        now = other_work()
        calm = calm + 1 if now["cpu_percent"] <= limit else 0
        if calm >= 2 or time.monotonic() >= until:
            return now
        time.sleep(2.0)


def process_use(pid: int) -> tuple[float, float] | None:
    """(CPU percent of one core, resident megabytes)."""
    text = subprocess.run(["ps", "-o", "%cpu=,rss=", "-p", str(pid)], capture_output=True, text=True).stdout.split()
    return (float(text[0]), float(text[1]) / 1024.0) if len(text) == 2 else None


def instructions(pid: int) -> int:
    """All instructions that a process has carried out so far (proc_pid_rusage, macOS)."""
    fields = (ctypes.c_uint64 * 37)()  # rusage_info_v4: 16 bytes of uuid, then 35 numbers, the 30th of them this one
    if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pid_rusage(pid, 4, ctypes.byref(fields)) != 0:
        raise OSError(f"no numbers for process {pid}")
    return int(fields[2 + 29])


def work(engine: Path, project: Path, preset: str, extra: list[str], frames: int = 120) -> dict[str, Any]:
    """Millions of instructions for one frame at each station, at rest and with all four machines cycling."""
    if sys.platform != "darwin":
        raise SystemExit("The work of a frame is only counted on a Mac.")
    arguments = ["--fixed-fps", "60", "--resolution", "480x270", "--minimized", "res://tools/benchmark_graphics.tscn", "--", f"--frames={frames}", *extra, *([f"--preset={preset}"] if preset else [])]
    counted: dict[str, float] = {}
    with tempfile.TemporaryDirectory(prefix="bowlingsim-bench-") as home:
        process = subprocess.Popen([str(engine), "--path", str(project), *arguments], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=dict(os.environ, HOME=home, BOWLINGSIM_TELEMETRY="0"))
        assert process.stdout is not None
        begun, sample = 0, ""
        for line in process.stdout:
            if line.startswith("GS_WORK begin"):
                sample, begun = line.removeprefix("GS_WORK begin").strip(), instructions(process.pid)
            elif line.startswith("GS_WORK end"):
                counted[sample] = (instructions(process.pid) - begun) / frames / 1e6
        if process.wait(30) != 0 or not counted:
            raise SystemExit(f"The run gave no result (exit code {process.returncode}).")
    return {"frames": frames, "samples": counted, **{state: statistics.fmean(value for sample, value in counted.items() if sample.startswith(state)) for state in ("idle", "busy")}}


def replayed_answers() -> str:
    """Starts the server that stands in for the backend's assistant. Returns its address."""
    page = {"document_id": "bb_osm_47_902735_000", "title": "Operations & Service Manual", "page": "4-12", "pdf_page": 100, "section": "Machine cycle"}
    words = "The sweep comes down in front of the pins, the table goes down to detect them and the pins that are left standing are picked up before the deck is cleared."

    class Answers(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            body = json.dumps({"status": "ok", "chat": {"provider": "replay", "model": "replayed"}}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self) -> None:
            self.rfile.read(int(self.headers.get("Content-Length", "0")))
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Connection", "close")
            self.end_headers()
            evidence = [{"id": f"D{n}", "source": "document", "title": f"Operations & Service Manual, page 4-{n}", "place": page} for n in range(1, 10)]
            events: list[tuple[float, str, dict[str, Any]]] = [
                (0.05, "plan", {"chat_id": "replayed", "kind": "explain", "sources": ["manuals"], "lanes": []}), (0.3, "evidence", {"items": evidence})]
            events += [(0.6, "statement", {"n": n, "kind": "documented", "text": words, "evidence": ["D1"], "citations": [page, page | {"page": f"4-{n}"}]}) for n in range(1, 6)]
            events.append((0.1, "done", {"ms": 3000.0, "refused": 0}))
            try:
                for pause, name, data in events:
                    time.sleep(pause)
                    self.wfile.write(f"event: {name}\ndata: {json.dumps(data)}\n\n".encode())
                    self.wfile.flush()
            except OSError:
                pass  # the game has ended

        def log_message(self, *_: Any) -> None:
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answers)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{server.server_address[1]}"


def launch(engine: Path, project: Path, arguments: list[str], timeout: float) -> tuple[str, dict[str, Any]]:
    with tempfile.TemporaryDirectory(prefix="bowlingsim-bench-") as home:
        environment = dict(os.environ, HOME=home, BOWLINGSIM_TELEMETRY="0")
        log = Path(home) / "log.txt"
        gpu: list[float] = []
        cpu: list[float] = []
        memory: list[float] = []
        with log.open("w") as sink:
            process = subprocess.Popen([str(engine), "--path", str(project), *arguments], stdout=sink, stderr=subprocess.STDOUT, env=environment)
            stop = threading.Event()

            def watch() -> None:
                time.sleep(4.0)
                while not stop.wait(0.5):
                    use, share = gpu_use(), process_use(process.pid)
                    if use is not None:
                        gpu.append(use)
                    if share is not None:
                        cpu.append(share[0])
                        memory.append(share[1])

            watcher = threading.Thread(target=watch, daemon=True)
            watcher.start()
            try:
                process.wait(timeout)
            except subprocess.TimeoutExpired:
                process.kill()
                raise
            finally:
                stop.set()
                watcher.join(3.0)
        outside = {"gpu_percent": statistics.fmean(gpu) if gpu else None, "cpu_percent": statistics.fmean(cpu) if cpu else None,
                   "resident_mb": max(memory) if memory else None, "exit_code": process.returncode}
        return log.read_text(errors="replace"), outside


def graphics(engine: Path, project: Path, preset: str, shots: Path | None, failures: Path, extra: list[str]) -> dict[str, Any]:
    """One run. A run that ends without a result is repeated twice at most; every failed one is kept
    whole in `failures` with its exit code, and the result says how many there were."""
    with tempfile.NamedTemporaryFile(suffix=".json", delete=False) as handle:
        target = Path(handle.name)
    arguments = ["--resolution", "480x270", "--minimized", "res://tools/benchmark_graphics.tscn", "--", f"--out={target}", *extra]
    if preset:
        arguments.append(f"--preset={preset}")
    if shots is not None:
        arguments.append(f"--shots={shots}")
    failed = 0
    try:
        while True:
            target.write_text("")  # an empty run can never be read as an earlier one
            text, outside = launch(engine, project, arguments, 240.0)
            try:
                result: dict[str, Any] = json.loads(target.read_text())
                break
            except json.JSONDecodeError as error:
                failed += 1
                kept = failures / f"failed_{int(time.time())}.log"
                kept.write_text(f"exit code {outside['exit_code']}, {error}\n{text}")
                told = [line for line in text.splitlines() if ("ERROR" in line or "GS_" in line) and "did not unpair" not in line]
                print(f"    No result (exit code {outside['exit_code']}), attempt {failed}. Kept as {kept}. {told[-4:]}", flush=True)
                if failed == 3:
                    raise SystemExit("Three attempts in a row gave no result.") from error
    finally:
        target.unlink(missing_ok=True)
    if result.get("marks_ordered", 0) != result.get("marks_at_the_end", 0):
        raise SystemExit(f"Only {result['marks_at_the_end']} of {result['marks_ordered']} marks were shown, so this run measures something else.")
    if result.get("marks_ordered") and not all(row["names_drawn"] for row in result["stations"]):
        print("  no marked part in the picture at:", ", ".join(sorted({row["station"] for row in result["stations"] if not row["names_drawn"]})))
    result["failed_attempts"] = failed
    result["outside"] = outside
    return result


def physics(engine: Path, project: Path) -> dict[str, Any]:
    text, _outside = launch(engine, project, ["--headless", "--fixed-fps", "120", "res://tools/trace_simulation.tscn", "--", "--timing"], 240.0)
    found = re.search(r"^GS_TRACE (\{.*\})", text, re.MULTILINE)
    if found is None:
        raise SystemExit(f"The physics run wrote no result:\n{text[-2000:]}")
    result: dict[str, Any] = json.loads(found.group(1))
    if result["problems"]:
        raise SystemExit(f"The scenario went wrong: {result['problems']}")
    timing: dict[str, Any] = result["timing"]
    return timing


def compare_work(options: argparse.Namespace, projects: list[tuple[str, str, str, list[str]]]) -> int:
    """Every project in turn, and how much more each one works than the first."""
    counted: dict[str, list[dict[str, Any]]] = {name: [] for name, *_ in projects}
    stations = [f"--only={options.stations}"] * bool(options.stations)
    for _ in range(options.repeat):
        for name, folder, preset, interface in projects:
            counted[name].append(work(options.engine, Path(folder).resolve(), preset, stations + interface))
            (options.out / "work.json").write_text(json.dumps(counted, indent=1))
    print("Millions of instructions for one frame, middle value of the runs")
    first = {state: statistics.median(run[state] for run in counted[projects[0][0]]) for state in ("idle", "busy")}
    for name, runs in counted.items():
        values = {state: statistics.median(run[state] for run in runs) for state in first}
        print(f"  {name:16s}" + "".join(f"  {state} {value:7.2f} ({value / first[state] - 1.0:+.1%})" for state, value in values.items()))
    return 0


def compare_share(options: argparse.Namespace, projects: list[tuple[str, str, str, list[str]]]) -> int:
    """For each project the change of the frame rate between a sample without the assistant and its neighbour with it."""
    if not all(any(flag.startswith("--assistant=") for flag in interface) for *_, interface in projects):
        raise SystemExit('Every project needs the word "ask": answering=godot@medium@ask')
    found: dict[str, Any] = {}
    for name, folder, preset, interface in projects:
        with tempfile.TemporaryDirectory(prefix="bowlingsim-share-") as place:
            target = Path(place) / "result.json"
            arguments = ["--resolution", "480x270", "--minimized", "res://tools/benchmark_graphics.tscn", "--", f"--out={target}", f"--alternate={options.pairs}",
                         *([f"--preset={preset}"] if preset else []), *([f"--only={options.stations}"] if options.stations else []), *(["--cycles"] if options.cycles else []),
                         f"--settle={options.settle}", *([f"--seconds={options.seconds}"] if options.seconds else []), *interface]
            before = other_work()
            _, outside = launch(options.engine, Path(folder).resolve(), arguments, 900.0)
            result = json.loads(target.read_text())
        changes: list[float] = []
        for pair in range(options.pairs):
            for station in {row["station"] for row in result["stations"]}:
                sides = {row["state"]: row for row in result["stations"] if row["pair"] == pair and row["station"] == station}
                changes.append(sides["with"]["fps"] / sides["without"]["fps"] - 1.0)
        lower, middle, upper = statistics.quantiles(changes, n=4)
        found[name] = {"changes": changes, "summary": result["summary"], "stations": result["stations"], "outside": outside, "other_work": {"before": before, "after": other_work()}}
        (options.out / "share.json").write_text(json.dumps(found, indent=1))
        sides = result["summary"]
        print(f"  {name:12s} frame rate {middle:+.1%} (middle half of {len(changes)} pairs {lower:+.1%} to {upper:+.1%}); all frames together {sides['without']['fps']:.1f} without, "
              f"{sides['with']['fps']:.1f} with; slowest 1% {sides['without']['low_1_percent_fps']:.1f} and {sides['with']['low_1_percent_fps']:.1f}", flush=True)
    return 0


def spread(values: list[float]) -> dict[str, float]:
    return {"mean": statistics.fmean(values), "min": min(values), "max": max(values)}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", action="append", required=True, help="name=folder; repeat to compare")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--engine", type=Path, default=ENGINE)
    parser.add_argument("--repeat", type=int, default=2)
    parser.add_argument("--preset", default="")
    parser.add_argument("--only", choices=("graphics", "physics", "work", "share"), help="work and share are measured only when they are asked for")
    parser.add_argument("--shots", action="store_true", help="save a picture of every station")
    parser.add_argument("--stations", default="", help="only these camera stations, comma separated")
    parser.add_argument("--cycles", action="store_true", help="sample whole cycles of one machine and of four instead")
    parser.add_argument("--pairs", type=int, default=16, help="how often --only share shows the assistant and puts it away")
    parser.add_argument("--settle", type=float, default=0.0, help="--only share: seconds to wait after each change. 4 for a language model on this computer, which ends a broken-off answer a little later")
    parser.add_argument("--seconds", type=float, default=0.0, help="--only share: length of a sample, 2 seconds if left out")
    parser.add_argument("--backend", default="", help="address of a real backend for the assistant's answers")
    parser.add_argument("--other-cpu", type=float, default=450.0, help="percent of one core other programs may use")
    parser.add_argument("--patience", type=float, default=120.0, help="seconds to wait for that before each run")
    options = parser.parse_args()
    options.out.mkdir(parents=True, exist_ok=True)
    extra = [f"--only={options.stations}"] * bool(options.stations) + ["--cycles"] * options.cycles
    projects: list[tuple[str, str, str, list[str]]] = []
    for item in options.project:
        name, _, folder = item.partition("=")
        folder, _, wish = folder.partition("@")
        preset, drawn, instruments = wish.partition("@")
        opened = [part for part in instruments.split(",") if part and part not in ("ask", "marks")]
        flags = [f"--interface={','.join(opened)}"] * bool(drawn) + ["--marks"] * ("marks" in instruments.split(","))
        if "ask" in instruments.split(","):
            flags.append(f"--assistant={options.backend or replayed_answers()}")
        projects.append((name, folder, preset or options.preset, flags))
    if options.only == "work":
        return compare_work(options, projects)
    if options.only == "share":
        return compare_share(options, projects)
    runs: dict[str, dict[str, list[Any]]] = {name: {"graphics": [], "physics": []} for name, *_ in projects}
    print(f"Other work before starting: {other_work()}", flush=True)
    for turn in range(options.repeat):
        for name, folder, preset, interface in projects:
            project = Path(folder).resolve()
            for kind in ("physics", "graphics"):
                if options.only not in (None, kind):
                    continue
                before = wait_for_calm(options.other_cpu, options.patience)
                shots = (options.out / f"shots_{name}").resolve() if options.shots and turn == 0 else None
                measured = physics(options.engine, project) if kind == "physics" else graphics(options.engine, project, preset, shots, options.out, extra + interface)
                after = other_work()
                measured["other_work"] = {"before": before, "after": after}
                measured["disturbed"] = max(before["cpu_percent"], after["cpu_percent"]) > options.other_cpu
                runs[name][kind].append(measured)
                (options.out / "runs.json").write_text(json.dumps(runs))
                note = "disturbed" if measured["disturbed"] else "calm"
                print(f"  {name} {kind} run {turn + 1} of {options.repeat}: {note}, other work {before['cpu_percent']:.0f}% then {after['cpu_percent']:.0f}% CPU", flush=True)
    for name, _, preset, _ in projects:
        result: dict[str, Any] = {"name": name, "preset": preset, "runs": runs[name], "summary": {}}
        for kind in ("graphics", "physics"):
            calm = [run for run in runs[name][kind] if not run["disturbed"]]
            result["summary"][f"calm_{kind}_runs"] = spread([float(len(calm))])
            # With no calm run at all the disturbed ones are shown, and the count above says so.
            runs[name][kind] = calm or runs[name][kind]
        for state in ("idle", "busy", "one", "four"):
            for key in ("fps", "low_1_percent_fps", "p50_us", "p95_us"):
                values = [run["summary"][state][key] for run in runs[name]["graphics"] if state in run["summary"]]
                if values:
                    result["summary"][f"{state}_{key}"] = spread(values)
        for key in ("gpu_percent", "cpu_percent", "resident_mb"):
            values = [run["outside"][key] for run in runs[name]["graphics"] if run["outside"][key] is not None]
            if values:
                result["summary"][key] = spread(values)
        for key in ("mean_us", "p50_us", "p95_us", "p99_us"):
            values = [float(run[key]) for run in runs[name]["physics"] if key in run]
            if values:
                result["summary"][f"tick_{key}"] = spread(values)
        (options.out / f"{name}.json").write_text(json.dumps(result, indent=1))
        print(name)
        for key, value in result["summary"].items():
            print(f"  {key:24s} {value['mean']:10.1f}   ({value['min']:.1f} to {value['max']:.1f})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
