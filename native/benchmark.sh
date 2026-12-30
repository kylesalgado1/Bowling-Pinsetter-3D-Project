#!/usr/bin/env bash
# Usage: native/benchmark.sh [blocks of 1000 ticks, default 300]
set -euo pipefail
cd "$(dirname "$0")"
export LC_ALL=C
blocks="${1:-300}"
target="${CARGO_TARGET_DIR:-target}"
program="$target/release/examples/benchmark"
cargo build --locked --release --example benchmark --target-dir "$target"
rustc --version
uname -sm
"$program" compare "$blocks"

# Measure each strategy in its own process, including warmup, verification,
# sample storage and sorting. Repeat the fast serial run for the 10 ms CPU
# clock resolution of /usr/bin/time. Report CPU time per run for comparison.
case "$(uname -s)" in
    Darwin) options=(-lp) ;;
    Linux)  options=(-f $'real %e\nuser %U\nsys %S\n%M KiB') ;;
    *) echo "Resource reporting requires macOS or Linux." >&2; exit 2 ;;
esac

measure_resources() {
    local mode="$1" runs="$2"
    /usr/bin/time "${options[@]}" "$program" "$mode" "$blocks" "$runs" 2>&1 >/dev/null |
        awk -v mode="$mode" -v runs="$runs" '
            $1 == "real" {real=$2}
            $1 == "user" {user=$2}
            $1 == "sys" {sys=$2}
            /maximum resident set size/ {rss=$1/1024}
            $2 == "KiB" {rss=$1}
            END {
                if (!rss) exit 1
                cpu = real > 0 ? sprintf("%.1f%%", 100*(user+sys)/real) : "below resolution"
                printf "%s (%dx)  CPU %s  CPU ms/run %.2f  peak RSS %.0f KiB\n", mode, runs, cpu, 1000*(user+sys)/runs, rss
            }'
}

echo "Whole-process resources including the benchmark harness"
measure_resources serial 30
measure_resources workers 1
