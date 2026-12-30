#!/usr/bin/env bash
# Track 3: build the macOS app, godot/build/BowlingSim2027.app (gitignored).
#
# Needs the Godot 4.7.2 export templates (docs/ENVIRONMENT.md). The game reads the shared data/
# folder (CoreData.default_root): for the export, its JSON files are copied into res://data, packed
# with the game (export_presets.cfg include_filter), and the copy is removed again, so the editor
# and the tests keep reading ../data. data/documentation is never packed: the official manual and
# its text index stay out of the app (the backend, which needs them, is not part of it).
# Usage: godot/tools/build_app.sh [folder]
# Give another folder than godot/build while the app is open: a running game still reads its own files.
set -euo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$PROJECT/.." && pwd)"
GODOT="$(BOWLINGSIM_UNIVERSAL=1 "$PROJECT/tools/setup.sh" | tail -n1)"
OUT="${1:-$PROJECT/build}"
TEMPLATES="$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable/macos.zip"
if [[ "$(uname)" == "Darwin" && ! -f "$TEMPLATES" ]]; then
  echo "The Godot 4.7.2 macOS export template is missing ($TEMPLATES); see docs/ENVIRONMENT.md." >&2
  exit 2
fi

cleanup() { rm -rf "$PROJECT/data"; }
trap cleanup EXIT
rm -rf "$PROJECT/data"
rsync -a --prune-empty-dirs --exclude 'documentation/' --include '*/' --include '*.json' --exclude '*' \
  "$REPO/data/" "$PROJECT/data/"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
rm -rf "$OUT/BowlingSim2027.app"
log="$(mktemp "${TMPDIR:-/tmp}/bowlingsim-export.XXXXXX")"
if ! "$GODOT" --headless --path "$PROJECT" --export-release "macOS" "$OUT/BowlingSim2027.app" >"$log" 2>&1; then
  cat "$log" >&2
  exit 1
fi
if grep -E "SCRIPT ERROR|Parse Error|ERROR" "$log" >&2; then
  echo "Errors during the export (see above)." >&2
  exit 1
fi
rm -f "$log"
test -d "$OUT/BowlingSim2027.app"
echo "$OUT/BowlingSim2027.app"
