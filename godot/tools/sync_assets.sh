#!/usr/bin/env bash
# Track 3: copy Track 2's exported assets into the Godot project (res://assets/).
#
# Godot can only import files inside its project folder and writes a .import file next to each
# source file. Copying keeps those files out of the repository's assets/ folder (Track 2 owns it).
# godot/assets/ is gitignored and rebuilt from assets/ by this script.
#
# Copied: assets/models/*.glb and *.components.json, assets/build_records/*.json,
# assets/asset_manifest.json. Each GLB's sha256 must match the glb_sha256 in its sidecar, so a
# stale or hand-edited GLB is refused.
#
# Usage: godot/tools/sync_assets.sh
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$REPO/assets"
DST="$REPO/godot/assets"

mkdir -p "$DST/models" "$DST/build_records"
status=0
for glb in "$SRC"/models/*.glb; do
  name="$(basename "$glb" .glb)"
  sidecar="$SRC/models/$name.components.json"
  if [[ ! -f "$sidecar" ]]; then
    echo "sync_assets: $name.glb has no sidecar $sidecar" >&2
    status=1
    continue
  fi
  expected="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["glb_sha256"])' "$sidecar")"
  actual="$(shasum -a 256 "$glb" | awk '{print $1}')"
  if [[ "$expected" != "$actual" ]]; then
    echo "sync_assets: $name.glb sha256 $actual does not match its sidecar ($expected)" >&2
    status=1
    continue
  fi
  # cmp -s: copy only when changed, so Godot does not re-import unchanged models.
  cmp -s "$glb" "$DST/models/$name.glb" || cp "$glb" "$DST/models/$name.glb"
  cmp -s "$sidecar" "$DST/models/$name.components.json" || cp "$sidecar" "$DST/models/$name.components.json"
done
for record in "$SRC"/build_records/*.json; do
  cmp -s "$record" "$DST/build_records/$(basename "$record")" || cp "$record" "$DST/build_records/"
done
cmp -s "$SRC/asset_manifest.json" "$DST/asset_manifest.json" || cp "$SRC/asset_manifest.json" "$DST/asset_manifest.json"
exit "$status"
