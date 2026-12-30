#!/usr/bin/env bash
# Cold processes, alternating order. An optional budget checks the median
# native p95. Run in isolation, separately from the regression suite.
set -euo pipefail
cd "$(dirname "$0")/.."
engine="$(BOWLINGSIM_NATIVE=1 BOWLINGSIM_CPP=1 godot/tools/setup.sh | tail -n1)"
export BOWLINGSIM_FAULT_SETTINGS="user://frame_bench_$$.json"
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for mode in 1 0 0 1 1 0; do
    rust="$mode"
    if [[ "${1:-}" == --mechanics ]]; then rust=1; fi
    BOWLINGSIM_NATIVE="$rust" BOWLINGSIM_CPP="$mode" "$engine" --headless --fixed-fps 120 --path godot \
        res://tools/benchmark_controller.tscn 2>&1 | tee -a "$log"
done
python3 - "$log" <<'PY'
import json, os, statistics, sys
from pathlib import Path

log = Path(sys.argv[1]).read_text()
rows = [json.loads(line[len("GS_FRAME "):]) for line in log.splitlines() if line.startswith("GS_FRAME ")]
if len(rows) != 6 or "SCRIPT ERROR" in log or any(row["strokes"] != 20 or row["frames"] != 1440 for row in rows):
    sys.exit("Incomplete four-lane benchmark")
for backend in ("C++", "GDScript"):
    group = [row for row in rows if row["mechanics"] == backend]
    if len(group) != 3:
        sys.exit("Unexpected physics selection")
    stats = {key: round(statistics.median(row[key] for row in group), 1)
             for key in ("mean_us", "p50_us", "p95_us", "p99_us")}
    print("GS_MEDIAN", group[0]["engine"], backend, json.dumps(stats))
    if backend == "C++" and stats["p95_us"] > float(os.environ.get("GS_P95_BUDGET_US", "inf")):
        sys.exit("Native p95 exceeded requested wall-time budget")
PY
