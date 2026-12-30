#!/usr/bin/env bash
# Track 1: run the logic-core GUT tests headless.
#
# The real Godot project (godot/project.godot) belongs to Track 3, so this script builds a
# throwaway project outside the repo that mirrors the godot/ layout:
#   res://scripts/core/  <- godot/scripts/core/
#   res://tests/core/    <- godot/tests/core/
#   res://data/          <- data/ (JSON only; official PDFs are never copied)
#   res://addons/gut/    <- GUT, pinned below
#   res://docs/EVENTS.md <- docs/EVENTS.md (the event contract, checked by tests)
#   res://fixtures/      <- backend/tests/fixtures/godot_context_snapshots.json (shared context fixture)
# Core classes take a data root, so res://data here and ../data in the real project both work.
#
# Usage: godot/tests/core/run_tests.sh [extra GUT args, e.g. -gselect=test_scoring]
# Env:   GODOT=/path/to/godot (default: the pinned build in ~/.cache/bowlingsim2027)
#        CORE_TEST_FILTER=scoring  run only the test_*.gd files whose name contains it (every core
#                                  script and test helper is always copied)
# Exit 0 only when every copied test script loaded and every test passed: a test file that fails
# to parse (GUT would skip it as "not a GutTest") or a run where nothing ran is a failure.
set -euo pipefail

GODOT_VERSION="4.7.2"
GUT_VERSION="9.7.1"
GUT_SHA256="14969aa46adc84aa08cdd21b9f6d1a64addd92ae60b36f02d0521ed305aa4086"
CACHE="${BOWLINGSIM_CACHE:-$HOME/.cache/bowlingsim2027}"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

if [[ -z "${GODOT:-}" ]]; then
  if [[ "$(uname)" == "Darwin" ]]; then
    GODOT="$CACHE/godot-$GODOT_VERSION/Godot.app/Contents/MacOS/Godot"
  else
    GODOT="$CACHE/godot-$GODOT_VERSION/Godot_v$GODOT_VERSION-stable_linux.x86_64"
  fi
fi
if [[ ! -x "$GODOT" ]]; then
  echo "Godot $GODOT_VERSION not found at $GODOT. Install it (see docs/ENVIRONMENT.md) or set GODOT=..." >&2
  exit 2
fi
actual_version="$("$GODOT" --version | head -n1)"
if [[ "$actual_version" != "$GODOT_VERSION.stable"* ]]; then
  echo "Expected Godot $GODOT_VERSION, found $actual_version" >&2
  exit 2
fi

GUT_DIR="$CACHE/gut-$GUT_VERSION/Gut-$GUT_VERSION/addons/gut"
if [[ ! -d "$GUT_DIR" ]]; then
  mkdir -p "$CACHE/dl" "$CACHE/gut-$GUT_VERSION"
  zip="$CACHE/dl/gut-$GUT_VERSION.zip"
  curl -fsSL -o "$zip" "https://github.com/bitwes/Gut/archive/refs/tags/v$GUT_VERSION.zip"
  echo "$GUT_SHA256  $zip" | shasum -a 256 -c - >/dev/null
  unzip -q -o "$zip" -d "$CACHE/gut-$GUT_VERSION"
fi

PROJECT="$(mktemp -d "${TMPDIR:-/tmp}/bowlingsim-core-tests.XXXXXX")"
trap 'rm -rf "$PROJECT"' EXIT
mkdir -p "$PROJECT/scripts/core" "$PROJECT/tests/core" "$PROJECT/addons" "$PROJECT/data" "$PROJECT/docs"
"$REPO/native/install.sh" "$PROJECT"
filter="${CORE_TEST_FILTER:-}"
find "$REPO/godot/scripts/core" -maxdepth 1 -type f -name '*.gd' -exec cp {} "$PROJECT/scripts/core/" \;
# Helpers (no test_ prefix) are always needed; the filter applies to test files only.
find "$REPO/godot/tests/core" -maxdepth 1 -type f -name '*.gd' ! -name 'test_*' -exec cp {} "$PROJECT/tests/core/" \;
find "$REPO/godot/tests/core" -maxdepth 1 -type f -name "test_*$filter*.gd" -exec cp {} "$PROJECT/tests/core/" \;
expected_scripts="$(find "$PROJECT/tests/core" -maxdepth 1 -type f -name 'test_*.gd' | wc -l | tr -d ' ')"
if [[ "$expected_scripts" -eq 0 ]]; then
  echo "CORE_TEST_FILTER='$filter' matches no test file in godot/tests/core." >&2
  exit 1
fi
cp "$REPO/docs/EVENTS.md" "$PROJECT/docs/EVENTS.md"
# The assistant-context fixture shared with the backend (test_context_fixture.gd).
mkdir -p "$PROJECT/fixtures"
if [[ -f "$REPO/backend/tests/fixtures/godot_context_snapshots.json" ]]; then
  cp "$REPO/backend/tests/fixtures/godot_context_snapshots.json" "$PROJECT/fixtures/"
fi
cp -R "$GUT_DIR" "$PROJECT/addons/gut"
(cd "$REPO/data" && find . -name '*.json' -not -path './documentation/*' -print0 | xargs -0 -I{} rsync -R {} "$PROJECT/data/")
cat > "$PROJECT/project.godot" <<'EOF'
config_version=5

[application]
config/name="BowlingSim2027 core tests"

[debug]
gdscript/warnings/untyped_declaration=2
gdscript/warnings/inferred_declaration=0
gdscript/warnings/unsafe_property_access=1
gdscript/warnings/unsafe_method_access=1
gdscript/warnings/unsafe_call_argument=1
EOF

# Build the global class cache (class_name) before running tests.
if ! "$GODOT" --headless --path "$PROJECT" --import >"$PROJECT/import.log" 2>&1; then
  cat "$PROJECT/import.log" >&2
  exit 1
fi
if grep -E "SCRIPT ERROR|Parse Error|Failed to load script" "$PROJECT/import.log" >&2; then
  echo "Script errors during import (see above)." >&2
  exit 1
fi

set +e
"$GODOT" --headless --path "$PROJECT" -s addons/gut/gut_cmdln.gd \
  -gdir=res://tests/core -ginclude_subdirs -gprefix=test_ -gsuffix=.gd \
  -gexit -glog=1 -gdisable_colors "$@" 2>&1 | tee "$PROJECT/gut.log"
status=${PIPESTATUS[0]}
set -e
if [[ "$status" -ne 0 ]]; then
  exit "$status"
fi
# GUT exits 0 when it skips a test script that failed to load; treat that as a failure.
if grep -E "SCRIPT ERROR|Parse Error|Failed to load script|Ignoring script|Nothing was run" "$PROJECT/gut.log" >&2; then
  echo "Test scripts failed to load or nothing ran (see above)." >&2
  exit 1
fi
# Every copied test script must have run, unless the caller selected a subset with GUT args.
selective=0
for arg in "$@"; do
  case "$arg" in
    -gselect*|-gtest*|-gunit_test_name*|-ginner_class*) selective=1 ;;
  esac
done
if [[ "$selective" -eq 0 ]]; then
  ran_scripts="$(grep -E '^Scripts[[:space:]]+[0-9]+' "$PROJECT/gut.log" | tail -n1 | awk '{print $2}')"
  if [[ "$ran_scripts" != "$expected_scripts" ]]; then
    echo "GUT ran ${ran_scripts:-0} test scripts, expected $expected_scripts." >&2
    exit 1
  fi
fi
