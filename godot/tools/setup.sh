#!/usr/bin/env bash
# Track 3: prepare the Godot project for the editor or a test run.
#   1. copy Track 2's assets into res://assets (tools/sync_assets.sh);
#   2. install the pinned GUT into res://addons/gut (gitignored), downloading it once into the
#      shared cache with a sha256 check (the same pin as godot/tests/core/run_tests.sh);
#   3. import the project headless so class_name scripts and GLBs are ready.
# Usage: godot/tools/setup.sh        Env: GODOT=/path/to/godot, BOWLINGSIM_CACHE=...
set -euo pipefail

GODOT_VERSION="4.7.2"
GUT_VERSION="9.7.1"
GUT_SHA256="14969aa46adc84aa08cdd21b9f6d1a64addd92ae60b36f02d0521ed305aa4086"
CACHE="${BOWLINGSIM_CACHE:-$HOME/.cache/bowlingsim2027}"
PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -z "${GODOT:-}" ]]; then
  if [[ "$(uname)" == "Darwin" ]]; then
    GODOT="$CACHE/godot-$GODOT_VERSION/Godot.app/Contents/MacOS/Godot"
  else
    GODOT="$CACHE/godot-$GODOT_VERSION/Godot_v$GODOT_VERSION-stable_linux.x86_64"
  fi
fi
if [[ ! -x "$GODOT" ]]; then
  echo "Godot $GODOT_VERSION not found at $GODOT. Install it (docs/ENVIRONMENT.md) or set GODOT=..." >&2
  exit 2
fi
actual_version="$("$GODOT" --version | head -n1)"
if [[ "$actual_version" != "$GODOT_VERSION.stable"* ]]; then
  echo "Expected Godot $GODOT_VERSION, found $actual_version" >&2
  exit 2
fi

"$PROJECT/tools/sync_assets.sh"
"$PROJECT/../native/install.sh" "$PROJECT"

GUT_DIR="$CACHE/gut-$GUT_VERSION/Gut-$GUT_VERSION/addons/gut"
if [[ ! -d "$GUT_DIR" ]]; then
  mkdir -p "$CACHE/dl" "$CACHE/gut-$GUT_VERSION"
  zip="$CACHE/dl/gut-$GUT_VERSION.zip"
  curl -fsSL -o "$zip" "https://github.com/bitwes/Gut/archive/refs/tags/v$GUT_VERSION.zip"
  echo "$GUT_SHA256  $zip" | shasum -a 256 -c - >/dev/null
  unzip -q -o "$zip" -d "$CACHE/gut-$GUT_VERSION"
fi
if ! diff -rq "$GUT_DIR" "$PROJECT/addons/gut" >/dev/null 2>&1; then
  rm -rf "$PROJECT/addons/gut"
  mkdir -p "$PROJECT/addons"
  cp -R "$GUT_DIR" "$PROJECT/addons/gut"
fi

log="$(mktemp "${TMPDIR:-/tmp}/bowlingsim-import.XXXXXX")"
if ! "$GODOT" --headless --path "$PROJECT" --import >"$log" 2>&1; then
  cat "$log" >&2
  exit 1
fi
if grep -E "SCRIPT ERROR|Parse Error|Failed to load script" "$log" >&2; then
  echo "Script errors during import (see above)." >&2
  exit 1
fi
rm -f "$log"
echo "$GODOT"
