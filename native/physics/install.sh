#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:?absolute path to native install directory}"
platform="${2:?Godot platform}"
if [[ "${BOWLINGSIM_CPP:-1}" == 0 ]]; then
    rm -f "$dest/gs_physics.gdextension"
    exit 0
fi
cache="${BOWLINGSIM_CACHE:-$HOME/.cache/bowlingsim2027}"
rev=7d69bf214ce5f4bd2a75ce9047f606bdd536e679
digest=a342b531be78c49af85cbec33103c908821fb12bfff940e80bb4ea1cd57579a0
src="$cache/godot-cpp-$rev"
if [[ ! -f "$src/CMakeLists.txt" ]]; then
    mkdir -p "$cache/dl"
    archive="$cache/dl/godot-cpp-$rev.tar.gz"
    curl -fsSL "https://codeload.github.com/godotengine/godot-cpp/tar.gz/$rev" -o "$archive"
    echo "$digest  $archive" | shasum -a 256 -c - >&2
    tar -xzf "$archive" -C "$cache"
fi
arch="$(uname -m)"
lib=libgs_physics.so
if [[ "$platform" == macos ]]; then
    lib=libgs_physics.dylib
    if [[ "${BOWLINGSIM_UNIVERSAL:-0}" == 1 ]]; then arch="arm64;x86_64"; fi
fi
build="../target/cpp-${arch//;/-}"
if [[ ! -f "$build/CMakeCache.txt" || profile.json -nt "$build/CMakeCache.txt" || install.sh -nt "$build/CMakeCache.txt" ]]; then
    cmake -S . -B "$build" -DBINDINGS="$src" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 >&2
    touch "$build/CMakeCache.txt"
fi
cmake --build "$build" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-8}" >&2
cp "$src/LICENSE.md" "$dest/godot-cpp-LICENSE.txt"
cp "$build/$lib" "$dest/$lib.tmp"
if [[ "$platform" == macos ]]; then codesign -s - --force "$dest/$lib.tmp" >&2; fi
mv "$dest/$lib.tmp" "$dest/$lib"
cat > "$dest/gs_physics.gdextension" <<MANIFEST
[configuration]
entry_symbol = "gs_physics_init"
compatibility_minimum = "4.7"
reloadable = false

[libraries]
$platform = "res://native/$lib"
MANIFEST
