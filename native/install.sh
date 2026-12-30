#!/usr/bin/env bash
# Install one host library in a Godot project. Never edit tracked assets.
set -euo pipefail
cd "$(dirname "$0")"
project="${1:?absolute path to Godot project}"
dest="$project/native"
if [[ "${BOWLINGSIM_NATIVE:-1}" == 0 ]]; then
    rm -f "$dest/gs_physics.gdextension"
    # The class may already be registered in an open editor. The runtime
    # selector also checks this flag, so its next session uses GDScript.
    if [[ -f "$dest/gs_controller.gdextension" ]]; then
        rm "$dest/gs_controller.gdextension"
    fi
    exit 0
fi
case "$(uname -s)" in
    Darwin) lib=libgs_controller.dylib; platform=macos ;;
    Linux) lib=libgs_controller.so; platform=linux ;;
    *) echo "Native build unsupported on this host. Use BOWLINGSIM_NATIVE=0." >&2; exit 2 ;;
esac
mkdir -p "$dest"
target="${CARGO_TARGET_DIR:-target}"
if [[ "${BOWLINGSIM_UNIVERSAL:-0}" == 1 && "$platform" == macos ]]; then
    for cpu in aarch64 x86_64; do
        cargo build --locked --release --features extension --target "$cpu-apple-darwin"
    done
    lipo -create "$target/aarch64-apple-darwin/release/$lib" "$target/x86_64-apple-darwin/release/$lib" -output "$dest/$lib.tmp"
else
    cargo build --locked --release --features extension
    cp "$target/release/$lib" "$dest/$lib.tmp"
fi
if [[ "$platform" == macos ]]; then
    # rustc uses the local target directory for the Mach-O install name.
    # Keep both extensions relocatable inside the exported app bundle.
    install_name_tool -id "@rpath/$lib" "$dest/$lib.tmp" >&2
    codesign -s - --force "$dest/$lib.tmp" >&2
fi
mv "$dest/$lib.tmp" "$dest/$lib"
cat > "$dest/gs_controller.gdextension" <<MANIFEST
[configuration]
entry_symbol = "gdext_rust_init"
compatibility_minimum = "4.7"
reloadable = false

[libraries]
$platform = "res://native/$lib"
MANIFEST
"./physics/install.sh" "$dest" "$platform"
