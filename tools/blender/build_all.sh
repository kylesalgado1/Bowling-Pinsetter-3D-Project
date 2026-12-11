#!/usr/bin/env bash
# Rebuild every Track 2 asset from its builder, export the GLBs, validate them and regenerate
# assets/DIMENSIONS.md. Run from anywhere; needs Blender on PATH (or BLENDER=/path/to/blender)
# and the repo venv (.venv).
#
#     tools/blender/build_all.sh            # everything
#     tools/blender/build_all.sh lane pin   # only these manifest assets (balls: ball_12lb etc.)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BLENDER="${BLENDER:-blender}"
PY="$ROOT/.venv/bin/python"
cd "$ROOT"

LOG="$(mktemp -t bowlingsim_blender.XXXXXX)"
trap 'rm -f "$LOG"' EXIT

# bslib/cli.run makes Blender exit non-zero when a script fails; show its log only then.
blender_run() {
  if ! "$BLENDER" --background --factory-startup --python "$@" >"$LOG" 2>&1; then
    tail -40 "$LOG"
    echo "FAILED: $*" >&2
    return 1
  fi
  grep -E '^(pinsetter:|exported|wrote)' "$LOG" || true
}

if [ "$#" -gt 0 ]; then
  ASSETS=("$@")
else
  ASSETS=()
  while IFS= read -r a; do ASSETS+=("$a"); done < <("$PY" -c 'import json; print("\n".join(json.load(open("assets/asset_manifest.json"))["assets"]))')
fi

# A builder can produce several assets (build_ball.py writes every ball_*lb collection), so run
# each distinct builder once.
BUILT=""
for asset in "${ASSETS[@]}"; do
  builder="$("$PY" -c "import json,sys; print(json.load(open('assets/asset_manifest.json'))['assets'][sys.argv[1]]['builder'])" "$asset")"
  case " $BUILT " in
    *" $builder "*) ;;
    *) echo "== build $builder"; blender_run "$builder"; BUILT="$BUILT $builder" ;;
  esac
done

for asset in "${ASSETS[@]}"; do
  echo "== export $asset"
  blender_run tools/blender/export_glb.py -- --asset "$asset"
done

VALIDATE_ARGS=()
for asset in "${ASSETS[@]}"; do VALIDATE_ARGS+=(--asset "$asset"); done
"$PY" tools/blender/validate_assets.py "${VALIDATE_ARGS[@]}"
"$PY" tools/blender/gen_dimensions_md.py
