"""Blender -> GLB -> Godot round trip (ASSET_CONTRACT section 3, the TODO(UNVERIFIED) item).

Imports the proof GLB, and every exported asset in assets/models/, into a throwaway Godot 4.7.2
project outside the repo (Track 3's godot/project.godot is never touched), then checks against
each GLB's sidecar that:
  * every node exists at the sidecar's ``godot_path`` (dots become underscores, collision hints
    are dropped);
  * every node's ``extras`` metadata carries its component_id / prop_id;
  * ``-convcolonly`` helpers become a StaticBody3D with a ConvexPolygonShape3D, ``-colonly``
    helpers a StaticBody3D with a ConcavePolygonShape3D;
  * every animation arrives under the sidecar's ``godot_name``.

Run: .venv/bin/python -m unittest discover -s tools/blender/tests -v
Skipped when Blender or Godot 4.7.2 is missing (see docs/ENVIRONMENT.md).
"""

from __future__ import annotations

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from typing import Any

import helpers as h

from bslib import registry as reg  # noqa: E402
from bslib import sidecar as sc  # noqa: E402

INSPECT = Path(__file__).resolve().parent / "godot_roundtrip" / "inspect_import.gd"


def import_and_dump(glbs: dict[str, Path], workdir: Path) -> dict[str, tuple[dict[str, dict[str, Any]], set[str]]]:
    """Import every GLB into one throwaway project; return per asset: nodes by path, animation names."""
    godot = h.godot_bin()
    assert godot is not None
    project = workdir / "project"
    project.mkdir()
    (project / "project.godot").write_text('config_version=5\n\n[application]\n\nconfig/name="track2_roundtrip"\n')
    shutil.copy(INSPECT, project / "inspect_import.gd")
    for name, glb in glbs.items():
        shutil.copy(glb, project / f"{name}.glb")
    imported = subprocess.run([godot, "--headless", "--path", str(project), "--import"],
                              capture_output=True, text=True, timeout=900)
    if imported.returncode != 0:
        raise RuntimeError(f"Godot import failed:\n{imported.stdout[-4000:]}\n{imported.stderr[-4000:]}")
    out: dict[str, tuple[dict[str, dict[str, Any]], set[str]]] = {}
    for name in glbs:
        run = subprocess.run([godot, "--headless", "--path", str(project), "--script", "res://inspect_import.gd",
                              "--", f"res://{name}.glb"], capture_output=True, text=True, timeout=600)
        nodes: dict[str, dict[str, Any]] = {}
        anims: set[str] = set()
        for line in run.stdout.splitlines():
            if line.startswith("ROUNDTRIP_NODE "):
                info = json.loads(line[len("ROUNDTRIP_NODE "):])
                nodes[info["path"]] = info
            elif line.startswith("ROUNDTRIP_ANIM "):
                anims.add(json.loads(line[len("ROUNDTRIP_ANIM "):])["name"])
        if not nodes:
            raise RuntimeError(f"no nodes dumped for {name}:\n{run.stdout[-4000:]}\n{run.stderr[-4000:]}")
        out[name] = (nodes, anims)
    return out


@unittest.skipIf(h.blender_bin() is None or h.godot_bin() is None, "Blender or Godot 4.7.2 not installed")
class GodotRoundTripTest(unittest.TestCase):
    tmp: Path
    glbs: dict[str, Path]
    dumps: dict[str, tuple[dict[str, dict[str, Any]], set[str]]]

    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp = Path(tempfile.mkdtemp(prefix="bowlingsim-roundtrip-"))
        proof_dir = cls.tmp / "proof"
        proof_dir.mkdir()
        cls.glbs = {"proof": h.build_proof(proof_dir)}
        manifest = reg.load_manifest()
        for asset, spec in manifest["assets"].items():
            glb = reg.REPO_ROOT / spec["glb"]
            if glb.exists():
                cls.glbs[asset] = glb
        cls.dumps = import_and_dump(cls.glbs, cls.tmp)

    @classmethod
    def tearDownClass(cls) -> None:
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_every_asset_round_trips(self) -> None:
        for asset, glb in self.glbs.items():
            with self.subTest(asset=asset):
                side = reg.load_json(sc.sidecar_path_for(glb))
                nodes, anims = self.dumps[asset]
                for entry in side["nodes"]:
                    got = nodes.get(entry["godot_path"])
                    self.assertIsNotNone(got, f"{asset}: {entry['path']} not found at {entry['godot_path']}")
                    assert got is not None
                    extras = got["meta"].get("extras", {})
                    key = "component_id" if entry["component_id"] else "prop_id"
                    self.assertEqual(extras.get(key), entry[key], f"{asset}: {entry['godot_path']} metadata")
                    if entry["role"] == "collision":
                        self.assertEqual(got["class"], "StaticBody3D", entry["path"])
                        shape = nodes.get(entry["godot_path"] + "/CollisionShape3D", {}).get("shape")
                        want = "ConcavePolygonShape3D" if entry["name"].endswith("-colonly") and not entry["name"].endswith("-convcolonly") else "ConvexPolygonShape3D"
                        self.assertEqual(shape, want, entry["path"])
                for anim in side["animations"]:
                    self.assertIn(anim["godot_name"], anims, f"{asset}: animation {anim['name']}")

    def test_metadata_key_is_extras(self) -> None:
        """Godot 4.7.2 keeps glTF extras as one Dictionary under the metadata key 'extras'."""
        nodes, _ = self.dumps["proof"]
        node = nodes["table_switch_a"]
        self.assertEqual(node["meta"], {"extras": {"component_id": "table.switch_a"}})


if __name__ == "__main__":
    unittest.main()
