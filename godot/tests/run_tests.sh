#!/usr/bin/env bash
# Track 3: run the game GUT tests (godot/tests/game) headless in the real project.
#
# The logic-core tests (godot/tests/core) have their own runner, which builds a throwaway
# project: godot/tests/core/run_tests.sh. This one runs in godot/ itself after tools/setup.sh.
#
# Physics runs with --fixed-fps 120: one physics tick per frame at the project's 120 Hz, as fast
# as the machine allows, so the bowling tests are deterministic and quick.
#
# The assistant backend: unless BOWLINGSIM_NO_BACKEND=1, the runner starts the FastAPI backend
# from the repo venv on a free localhost port with the offline provider forced (no key, no
# network) and passes its URL in BOWLINGSIM_TEST_BACKEND_URL. Tests then exercise both the
# backend-on path (provider "offline_fallback" from the backend) and the backend-off path (a
# dead port: Godot's own offline assistant answers). Without the venv the backend-on tests fail
# unless BOWLINGSIM_NO_BACKEND=1 is set, which skips them explicitly.
#
# Usage: godot/tests/run_tests.sh [extra GUT args, e.g. -gselect=test_registry]
# Exit 0 only when every test script loaded and every test passed.
set -euo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$PROJECT/.." && pwd)"
GODOT="$("$PROJECT/tools/setup.sh" | tail -n1)"

# A local player's saved probabilities must not leak into clean-session tests.
export BOWLINGSIM_FAULT_SETTINGS="user://gut_fault_settings_$$.json"
backend_pid=""
cleanup() {
  if [[ -n "$backend_pid" ]]; then
    kill "$backend_pid" 2>/dev/null || true
    wait "$backend_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT

if [[ "${BOWLINGSIM_NO_BACKEND:-0}" != "1" ]]; then
  if [[ ! -x "$REPO/.venv/bin/python" ]]; then
    echo "The repo venv is missing (.venv). Create it (docs/DEPLOYMENT.md, step 2) or set BOWLINGSIM_NO_BACKEND=1." >&2
    exit 2
  fi
  port="$("$REPO/.venv/bin/python" -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
  backend_log="$(mktemp "${TMPDIR:-/tmp}/bowlingsim-backend.XXXXXX")"
  # exec: the subshell becomes uvicorn, so $! (and cleanup's kill) is the backend itself. bash 3.2
  # forks the last command of a subshell's && list instead of exec'ing it, which orphaned uvicorn.
  (cd "$REPO" && exec env ANTHROPIC_API_KEY="" GEMINI_API_KEY="" BOWLINGSIM_PROVIDER=offline BOWLINGSIM_DATABASE_URL="" BOWLINGSIM_CHATS_PER_MINUTE=6000 \
    "$REPO/.venv/bin/python" -m uvicorn backend.api.app:app --host 127.0.0.1 --port "$port" \
    >"$backend_log" 2>&1) &
  backend_pid=$!
  for _ in $(seq 1 100); do
    if curl -fs "http://127.0.0.1:$port/health" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done
  if ! curl -fs "http://127.0.0.1:$port/health" >/dev/null 2>&1; then
    cat "$backend_log" >&2
    echo "The assistant backend did not start." >&2
    exit 1
  fi
  export BOWLINGSIM_TEST_BACKEND_URL="http://127.0.0.1:$port"
fi

expected_scripts="$(find "$PROJECT/tests/game" -type f -name 'test_*.gd' | wc -l | tr -d ' ')"
gut_log="$(mktemp "${TMPDIR:-/tmp}/bowlingsim-gut.XXXXXX")"
set +e
"$GODOT" --headless --fixed-fps 120 --path "$PROJECT" -s addons/gut/gut_cmdln.gd \
  -gdir=res://tests/game -ginclude_subdirs -gprefix=test_ -gsuffix=.gd \
  -gpre_run_script=res://tests/keep_models.gd -gexit -glog=1 -gdisable_colors "$@" 2>&1 | tee "$gut_log"
status=${PIPESTATUS[0]}
set -e
if [[ "$status" -ne 0 ]]; then
  exit "$status"
fi
if grep -E "SCRIPT ERROR|Parse Error|Failed to load script|Ignoring script|Nothing was run" "$gut_log" >&2; then
  echo "Test scripts failed to load or nothing ran (see above)." >&2
  exit 1
fi
selective=0
for arg in "$@"; do
  case "$arg" in
    -gselect*|-gtest*|-gunit_test_name*|-ginner_class*) selective=1 ;;
  esac
done
if [[ "$selective" -eq 0 ]]; then
  ran_scripts="$(grep -E '^Scripts[[:space:]]+[0-9]+' "$gut_log" | tail -n1 | awk '{print $2}')"
  if [[ "$ran_scripts" != "$expected_scripts" ]]; then
    echo "GUT ran ${ran_scripts:-0} test scripts, expected $expected_scripts." >&2
    exit 1
  fi
fi
rm -f "$gut_log"
