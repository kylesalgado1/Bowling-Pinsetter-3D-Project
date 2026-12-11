"""Shared helpers for the Track 2 tests: find Blender and Godot, build the proof fixture, repack GLBs."""

from __future__ import annotations

import json
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

TOOLS = Path(__file__).resolve().parents[1]
REPO = TOOLS.parents[1]
sys.path.insert(0, str(TOOLS))

from bslib import gltf as g  # noqa: E402

GODOT_VERSION = "4.7.2"


def blender_bin() -> str | None:
    """Blender from $BLENDER, PATH, or the macOS app bundle."""
    env = os.environ.get("BLENDER")
    if env:
        return env
    found = shutil.which("blender")
    if found:
        return found
    mac = Path("/Applications/Blender.app/Contents/MacOS/Blender")
    return str(mac) if mac.exists() else None


def godot_bin() -> str | None:
    env = os.environ.get("GODOT")
    if env:
        return env
    cache = Path(os.environ.get("BOWLINGSIM_CACHE", Path.home() / ".cache" / "bowlingsim2027"))
    mac = cache / f"godot-{GODOT_VERSION}" / "Godot.app" / "Contents" / "MacOS" / "Godot"
    linux = cache / f"godot-{GODOT_VERSION}" / f"Godot_v{GODOT_VERSION}-stable_linux.x86_64"
    for candidate in (mac, linux):
        if candidate.exists():
            return str(candidate)
    return None


def run_blender(script: Path, *args: str, timeout: int = 600) -> subprocess.CompletedProcess[str]:
    blender = blender_bin()
    if blender is None:
        raise RuntimeError("Blender not found; set BLENDER=/path/to/blender")
    return subprocess.run(
        [blender, "--background", "--factory-startup", "--python", str(script), "--", *args],
        capture_output=True, text=True, timeout=timeout, cwd=REPO,
    )


def build_proof(out_dir: Path) -> Path:
    """Build and export the proof fixture into out_dir; return the GLB path."""
    built = run_blender(TOOLS / "tests" / "fixtures" / "build_proof.py", str(out_dir))
    if built.returncode != 0:
        raise RuntimeError(f"proof build failed:\n{built.stdout}\n{built.stderr}")
    glb = out_dir / "proof.glb"
    exported = run_blender(TOOLS / "export_glb.py", "--asset", "proof", "--blend", str(out_dir / "proof.blend"),
                           "--collection", "proof", "--out", str(glb))
    if exported.returncode != 0:
        raise RuntimeError(f"proof export failed:\n{exported.stdout}\n{exported.stderr}")
    return glb


def read_chunks(path: Path) -> tuple[dict[str, Any], bytes]:
    data = path.read_bytes()
    json_len = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))
    rest = data[20 + json_len :]
    return gltf, rest


def write_glb(path: Path, gltf: dict[str, Any], rest: bytes) -> None:
    """Re-pack a GLB with a modified JSON chunk and the original BIN chunk."""
    raw = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    raw += b" " * ((4 - len(raw) % 4) % 4)
    total = 12 + 8 + len(raw) + len(rest)
    path.write_bytes(struct.pack("<III", g.GLB_MAGIC, 2, total) + struct.pack("<II", len(raw), g.CHUNK_JSON) + raw + rest)
